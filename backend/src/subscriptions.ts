import { ConflictException, ForbiddenException, Inject, Injectable } from '@nestjs/common';
import { Pool, PoolClient } from 'pg';
import { z } from 'zod';
import { AppleRenewal, AppleTransaction, appleBundleId, appleEnvironments, appleNotificationSchema, appleRenewal, appleRootCertificates,
  appleTransaction, isFreeTrial, verifyAppleJws } from './app-store';
import { Database } from './database';

/**
 * Jazu Premium. A master is on Free unless the `subscriptions` row says a store subscription is
 * running: Apple or Google bill it, and the server learns of it only from data the store signed. The app
 * sends the App Store transaction after a purchase or restore (`POST /v1/subscriptions/apple`), and App Store
 * Server Notifications report renewals, cancellations, refunds and expiry. Google lands in a later change.
 * The free month is the store's introductory offer, reported as `trial`.
 *
 * Premium unlocks: automatic WhatsApp reminders, the full monthly report, promotions, personal
 * discounts, client group thresholds, more than one workplace, and a booking page without the
 * Jazu branding. Everything else is free. A master who drops back to Free keeps all their data;
 * only the Premium features stop.
 *
 * The server decides alone: the apps show what `plan` says and lock what the API refuses.
 */

/** `expired`: the master had a subscription that ran out or was refunded; it is Free otherwise. */
export type PlanTier = 'free' | 'trial' | 'premium' | 'expired';
export interface Plan {
  tier: PlanTier;
  /** When the master first subscribed; null on Free. */
  startedAt: Date | null;
  /** When the paid or free period ends (or ended); null on Free. */
  expiresAt: Date | null;
  /** Whether the store will charge again at `expiresAt`. */
  autoRenew: boolean;
  store: 'apple' | 'google' | null;
  productId: string | null;
}

/** Localization key the apps show (localization/strings.json); they open the paywall on it. */
export const premiumRequiredKey = 'premium.required';
export const premiumRequired = () => new ForbiddenException({ message: 'Эта функция доступна в Jazu Premium.', key: premiumRequiredKey });

/** Localization key: the store purchase belongs to another Jazu account. */
export const otherAccountKey = 'subscription.otherAccount';
const otherAccount = () => new ConflictException({ message: 'Эта покупка привязана к другому аккаунту Jazu.', key: otherAccountKey });

/** The certificates App Store signatures must lead to; tests provide their own. */
export const APPLE_ROOTS = Symbol('APPLE_ROOTS');
export const appleRootsProvider = { provide: APPLE_ROOTS, useValue: appleRootCertificates };

const signed = z.string().min(1).max(16_384);
const applePurchaseSchema = z.object({ signedTransaction: signed, signedRenewalInfo: signed.optional() }).strict();
const appleNotificationBodySchema = z.object({ signedPayload: z.string().min(1).max(65_536) }).strict();

const freePlan: Plan = { tier: 'free', startedAt: null, expiresAt: null, autoRenew: false, store: null, productId: null };

@Injectable()
export class SubscriptionsService {
  constructor(private readonly db: Database, @Inject(APPLE_ROOTS) private readonly appleRoots: Buffer[]) {}

  async plan(masterId: string, query: Pool | PoolClient = this.db.pool): Promise<Plan> {
    const row = (await query.query(
      `SELECT store,product_id AS "productId",in_trial AS "inTrial",started_at AS "startedAt",expires_at AS "expiresAt",
         auto_renew AS "autoRenew",(revoked_at IS NULL AND expires_at>now()) AS active
       FROM subscriptions WHERE master_id=$1`, [masterId])).rows[0];
    if (!row) return freePlan;
    const tier: PlanTier = !row.active ? 'expired' : row.inTrial ? 'trial' : 'premium';
    return { tier, startedAt: row.startedAt, expiresAt: row.expiresAt, autoRenew: row.active && row.autoRenew, store: row.store, productId: row.productId };
  }

  async isPremium(masterId: string, query: Pool | PoolClient = this.db.pool) {
    return (await query.query('SELECT 1 FROM subscriptions WHERE master_id=$1 AND revoked_at IS NULL AND expires_at>now()', [masterId])).rowCount === 1;
  }

  /**
   * The app reports an App Store purchase or restore with the transaction Apple signed (and the renewal info,
   * when it has it). Only a transaction for this master counts: one bought on their account token, or on a
   * token no longer anyone's (a deleted account). Returns the plan.
   */
  async apple(masterId: string, body: unknown): Promise<Plan> {
    const input = applePurchaseSchema.parse(body);
    const transaction = appleTransaction(input.signedTransaction, this.appleRoots);
    const renewal = input.signedRenewalInfo ? appleRenewal(input.signedRenewalInfo, this.appleRoots) : undefined;
    const token = transaction.appAccountToken;
    if (token && token !== masterId && (await this.db.pool.query('SELECT 1 FROM masters WHERE id=$1', [token])).rowCount) throw otherAccount();
    if (!await this.saveApple(transaction, renewal, masterId)) throw otherAccount();
    return this.plan(masterId);
  }

  /**
   * App Store Server Notifications V2: whatever happened (renewal, renewal turned off, expiry, refund), the
   * signed transaction and renewal info say how the subscription stands now. A notification for a purchase the
   * app has not reported yet is matched by its account token.
   */
  async appleNotification(body: unknown): Promise<void> {
    const { signedPayload } = appleNotificationBodySchema.parse(body);
    const notification = appleNotificationSchema.safeParse(verifyAppleJws(signedPayload, this.appleRoots));
    if (!notification.success) throw new ConflictException('Unexpected notification.');
    const data = notification.data.data;
    if (!data?.signedTransactionInfo || data.bundleId !== appleBundleId || !appleEnvironments.includes(data.environment)) return;
    const transaction = appleTransaction(data.signedTransactionInfo, this.appleRoots);
    const renewal = data.signedRenewalInfo ? appleRenewal(data.signedRenewalInfo, this.appleRoots) : undefined;
    await this.saveApple(transaction, renewal);
  }

  /**
   * Writes the master's subscription from a verified transaction. First the subscription's own history, whoever
   * holds it: a transaction of an earlier period, or of the same period signed before what Apple last said (a
   * purchase saved before its refund), is stale and grants nothing, even after the account is deleted. Then the
   * master's plan: the same subscription takes what is not stale; another one replaces it only when it runs
   * longer, or the current one was refunded and this one was bought after that, so an old purchase restored late
   * cannot cut a running one short. [renewal] counts only when signed after the one stored.
   * [masterId] is who reported it; without it (a notification) the master who holds the subscription, or else the
   * one whose account token it carries. Nobody's subscription still updates its history, so a refund after the
   * account was deleted is not lost. False when the purchase already belongs to another master.
   */
  private async saveApple(transaction: AppleTransaction, renewal: AppleRenewal | undefined, masterId?: string): Promise<boolean> {
    const renewalInfo = renewal?.originalTransactionId === transaction.originalTransactionId ? renewal : undefined;
    const expiresAt = transaction.expiresDate!;
    const later = (date: Date, than: Date | null | undefined) => !than || date.getTime() > than.getTime();
    try {
      await this.db.transaction(async client => {
        // The subscription's lock first, then the master's, on every path: a purchase, its restore on another
        // account and Apple's notification about it are written one after the other, the owner found under the lock.
        const stale = await this.rememberApple(client, transaction);
        const owner: string | undefined = masterId ?? (await client.query(
          `SELECT master_id FROM subscriptions WHERE store='apple' AND store_subscription_id=$1
           UNION ALL SELECT id FROM masters WHERE id=$2 LIMIT 1`, [transaction.originalTransactionId, transaction.appAccountToken ?? null])).rows[0]?.master_id;
        if (!owner) return;
        await client.query('SELECT 1 FROM masters WHERE id=$1 FOR NO KEY UPDATE', [owner]);
        const current = (await client.query(
          `SELECT store,store_subscription_id AS "id",expires_at AS "expiresAt",revoked_at AS "revokedAt",auto_renew AS "autoRenew",
             renewal_signed_at AS "renewalSignedAt"
           FROM subscriptions WHERE master_id=$1 FOR UPDATE`, [owner])).rows[0] as
          { store: string; id: string; expiresAt: Date; revokedAt: Date | null; autoRenew: boolean; renewalSignedAt: Date | null } | undefined;
        const same = current?.store === 'apple' && current.id === transaction.originalTransactionId ? current : undefined;
        const fresh = !stale && (!current || !!same
          || (!transaction.revocationDate && (current.revokedAt ? later(transaction.purchaseDate, current.revokedAt) : later(expiresAt, current.expiresAt))));
        const renewalNewer = renewalInfo && later(renewalInfo.signedDate, same?.renewalSignedAt);
        const autoRenew = renewalNewer ? renewalInfo.autoRenewStatus === 1 : same ? same.autoRenew : true;
        const renewalSignedAt = renewalNewer ? renewalInfo.signedDate : same?.renewalSignedAt ?? null;
        if (fresh) {
          await client.query(
            `INSERT INTO subscriptions(master_id,store,product_id,store_subscription_id,in_trial,expires_at,auto_renew,revoked_at,started_at,renewal_signed_at,updated_at)
             VALUES ($1,'apple',$2,$3,$4,$5,$6,$7,$8,$9,now())
             ON CONFLICT (master_id) DO UPDATE SET store=EXCLUDED.store,product_id=EXCLUDED.product_id,store_subscription_id=EXCLUDED.store_subscription_id,
               in_trial=EXCLUDED.in_trial,expires_at=EXCLUDED.expires_at,auto_renew=EXCLUDED.auto_renew,revoked_at=EXCLUDED.revoked_at,
               started_at=EXCLUDED.started_at,renewal_signed_at=EXCLUDED.renewal_signed_at,updated_at=now()`,
            [owner, transaction.productId, transaction.originalTransactionId, isFreeTrial(transaction), expiresAt, autoRenew,
              transaction.revocationDate ?? null, transaction.originalPurchaseDate, renewalSignedAt]);
        } else if (same && renewalNewer) {
          // An earlier period still tells whether the subscription renews.
          await client.query('UPDATE subscriptions SET auto_renew=$2,renewal_signed_at=$3,updated_at=now() WHERE master_id=$1', [owner, autoRenew, renewalSignedAt]);
        }
      });
      return true;
    } catch (error) {
      if ((error as { code?: string }).code === '23505') return false;
      throw error;
    }
  }

  /**
   * Records a verified transaction in its subscription's history, whoever holds it. True when it is stale: of an
   * earlier period, or of the same period signed before what Apple last said (a purchase saved before its refund).
   * One upsert decides it and locks the record until the transaction ends: two deliveries of one subscription wait
   * for each other there, and the one that finds a newer record writes nothing.
   */
  private async rememberApple(client: PoolClient, transaction: AppleTransaction): Promise<boolean> {
    const written = await client.query(
      `INSERT INTO store_purchases(store,store_subscription_id,expires_at,signed_at) VALUES ('apple',$1,$2,$3)
       ON CONFLICT (store,store_subscription_id) DO UPDATE SET expires_at=EXCLUDED.expires_at,signed_at=EXCLUDED.signed_at
       WHERE store_purchases.expires_at<EXCLUDED.expires_at
         OR (store_purchases.expires_at=EXCLUDED.expires_at AND store_purchases.signed_at<=EXCLUDED.signed_at)
       RETURNING 1`,
      [transaction.originalTransactionId, transaction.expiresDate!, transaction.signedDate]);
    return written.rowCount === 0;
  }

  /** Refuses with `premium.required` unless the master has Premium. */
  async requirePremium(masterId: string, query: Pool | PoolClient = this.db.pool) {
    if (!await this.isPremium(masterId, query)) throw premiumRequired();
  }
}
