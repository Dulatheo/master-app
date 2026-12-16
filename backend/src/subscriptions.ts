import { ConflictException, ForbiddenException, Inject, Injectable, ServiceUnavailableException, UnauthorizedException } from '@nestjs/common';
import { Pool, PoolClient } from 'pg';
import { z } from 'zod';
import { AppleRenewal, AppleTransaction, appleBundleId, appleEnvironments, appleNotificationSchema, appleRenewal, appleRootCertificates,
  appleTransaction, isFreeTrial, verifyAppleJws } from './app-store';
import { limitMonthStartSql, monthlyMasterLimit } from './client-reminders';
import { masterTimezoneSql } from './countries';
import { Database } from './database';
import { GooglePlay, googlePackageName, googlePlayFromEnv, googleProductId, GoogleSubscription } from './google-play';

/**
 * Jazu Premium. A master is on Free unless the `subscriptions` row says a store subscription is
 * running: Apple or Google bill it, and the server learns of it only from data the store signed. The app
 * sends the App Store transaction after a purchase or restore (`POST /v1/subscriptions/apple`), and App Store
 * Server Notifications report renewals, cancellations, refunds and expiry. On Android it sends the Google Play
 * purchase token (`POST /v1/subscriptions/google`); the server reads the purchase from Google, acknowledges it
 * there, and Google's real-time developer notifications (Pub/Sub push) report every later change.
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
  /** Automatic WhatsApp reminders this calendar month (the master's time zone) against the monthly limit. */
  reminders: { used: number; limit: number };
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
/** The Google Play Developer API, or null when it is not configured; tests provide a fake. */
export const GOOGLE_PLAY = Symbol('GOOGLE_PLAY');
export const googlePlayProvider = { provide: GOOGLE_PLAY, useFactory: googlePlayFromEnv };

const signed = z.string().min(1).max(16_384);
const applePurchaseSchema = z.object({ signedTransaction: signed, signedRenewalInfo: signed.optional() }).strict();
const appleNotificationBodySchema = z.object({ signedPayload: z.string().min(1).max(65_536) }).strict();
const purchaseToken = z.string().min(1).max(4096);
const googlePurchaseSchema = z.object({ purchaseToken }).strict();
/** A Pub/Sub push request; `data` is the base64 DeveloperNotification. */
const pubSubPushSchema = z.object({ message: z.object({ data: z.string().max(16_384) }).passthrough(), subscription: z.string().max(512).optional() }).passthrough();
const developerNotificationSchema = z.object({
  packageName: z.string().max(200),
  eventTimeMillis: z.union([z.string().regex(/^\d{1,16}$/), z.number().int().nonnegative()]).transform(value => new Date(Number(value))),
  subscriptionNotification: z.object({ purchaseToken }).passthrough().optional(),
  /** productType 1 is a subscription; orderId is the refunded order, one period of it. */
  voidedPurchaseNotification: z.object({ purchaseToken, orderId: z.string().min(1).max(200), productType: z.number().int() }).passthrough().optional(),
}).passthrough();
/** States in which Google bills or bills again: the purchase is the master's and must be acknowledged. */
const googleOwnedStates = ['ACTIVE', 'CANCELED', 'IN_GRACE_PERIOD', 'ON_HOLD', 'PAUSED'];

/** The start of the master's calendar month, as the reminder job counts it (SQL over `m` masters). */
const reminderMonthStart = limitMonthStartSql(masterTimezoneSql('m'));

const freePlan = { tier: 'free', startedAt: null, expiresAt: null, autoRenew: false, store: null, productId: null } as const;

@Injectable()
export class SubscriptionsService {
  constructor(private readonly db: Database, @Inject(APPLE_ROOTS) private readonly appleRoots: Buffer[],
    @Inject(GOOGLE_PLAY) private readonly googlePlay: GooglePlay | null) {}

  async plan(masterId: string, query: Pool | PoolClient = this.db.pool): Promise<Plan> {
    const row = (await query.query(
      `SELECT store,product_id AS "productId",in_trial AS "inTrial",started_at AS "startedAt",expires_at AS "expiresAt",
         auto_renew AS "autoRenew",(revoked_at IS NULL AND expires_at>now()) AS active
       FROM subscriptions WHERE master_id=$1`, [masterId])).rows[0];
    // Counted as the reminder job counts them against the limit: every claimed reminder but the skipped and covered ones (a chain of visits is one reminder).
    const used = Number((await query.query(
      // nosemgrep: masterapp-sql-interpolated-identifier -- reminderMonthStart is a fixed SQL fragment from countries.ts and client-reminders.ts, no request data
      `SELECT count(*) AS used FROM client_reminders r WHERE r.master_id=$1 AND r.status NOT IN ('skipped', 'covered')
         AND r.claimed_at >= (SELECT ${reminderMonthStart} FROM masters m WHERE m.id=$1)`, [masterId])).rows[0].used);
    const reminders = { used, limit: monthlyMasterLimit };
    if (!row) return { ...freePlan, reminders };
    const tier: PlanTier = !row.active ? 'expired' : row.inTrial ? 'trial' : 'premium';
    return { tier, startedAt: row.startedAt, expiresAt: row.expiresAt, autoRenew: row.active && row.autoRenew, store: row.store, productId: row.productId, reminders };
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

  private play(): GooglePlay {
    if (!this.googlePlay) throw new ServiceUnavailableException('Google Play is not configured.');
    return this.googlePlay;
  }

  /**
   * The app reports a Google Play purchase or restore with its token. The server reads it from Google: only a
   * purchase made on this master's account id, or on one no longer anyone's, counts. A purchase the master owns
   * is acknowledged with Google after it is saved; if that fails the request fails, and the app reports it again.
   */
  async google(masterId: string, body: unknown): Promise<Plan> {
    const { purchaseToken: token } = googlePurchaseSchema.parse(body);
    const play = this.play();
    const purchase = await play.subscription(token);
    const account = purchase.accountId;
    if (account && account !== masterId && (await this.db.pool.query('SELECT 1 FROM masters WHERE id=$1', [account])).rowCount) throw otherAccount();
    const saved = await this.saveGoogle(token, purchase, masterId);
    if (saved === 'taken') throw otherAccount();
    if (saved === 'saved') await this.acknowledgeGoogle(play, token, purchase);
    return this.plan(masterId);
  }

  /**
   * Google Play real-time developer notifications, pushed by Pub/Sub with Google's token. They only say that
   * something changed: the server reads the purchase from Google again. A voided order (a refund or a
   * chargeback) is recorded first, because Google may still call the subscription active. A failure answers 5xx,
   * and Pub/Sub delivers the notification again.
   */
  async googleNotification(authorization: string | undefined, body: unknown): Promise<void> {
    const play = this.play();
    if (!await play.verifyPush(authorization)) throw new UnauthorizedException();
    const push = pubSubPushSchema.safeParse(body);
    if (!push.success) return;
    let decoded: unknown;
    try { decoded = JSON.parse(Buffer.from(push.data.message.data, 'base64').toString('utf8')); } catch { return; }
    const parsed = developerNotificationSchema.safeParse(decoded);
    if (!parsed.success || parsed.data.packageName !== googlePackageName) return;
    const { subscriptionNotification, voidedPurchaseNotification, eventTimeMillis } = parsed.data;
    const voided = voidedPurchaseNotification?.productType === 1 ? voidedPurchaseNotification : undefined;
    const token = subscriptionNotification?.purchaseToken ?? voided?.purchaseToken;
    if (!token) return;
    if (voided) {
      await this.db.pool.query('INSERT INTO google_voided_orders(order_id,voided_at) VALUES ($1,$2) ON CONFLICT (order_id) DO NOTHING',
        [voided.orderId, eventTimeMillis]);
    }
    let purchase: GoogleSubscription;
    try { purchase = await play.subscription(token); } catch (error) {
      // A token Google no longer knows, or another app's product: nothing to do.
      if ((error as { getStatus?: () => number }).getStatus?.() === 400) return;
      throw error;
    }
    if (await this.saveGoogle(token, purchase) === 'saved') await this.acknowledgeGoogle(play, token, purchase);
  }

  private async acknowledgeGoogle(play: GooglePlay, token: string, purchase: GoogleSubscription) {
    if (!purchase.acknowledged && googleOwnedStates.includes(purchase.state)) await play.acknowledge(token);
  }

  /**
   * Writes the master's subscription from what Google says now. A purchase still waiting for its payment is not
   * saved. The subscription's record in `store_purchases` is locked first (as for Apple). While the order that
   * paid for the current period is voided, the subscription counts as refunded, even after the account is deleted;
   * a later paid renewal is a new order. [masterId] is who reported it; without it (a notification) the master who holds
   * this subscription or the one it replaced, or else the one whose account id it carries. The same subscription
   * (its token, or the one it replaced) takes Google's answer; another one replaces it only when it runs longer
   * or the current one was refunded. 'nobody' when no master is found, 'taken' when another master holds it or the subscription it replaced.
   */
  private async saveGoogle(token: string, purchase: GoogleSubscription, masterId?: string): Promise<'saved' | 'pending' | 'nobody' | 'taken'> {
    const expiresAt = purchase.expiresAt;
    if (!expiresAt || !googleOwnedStates.concat('EXPIRED').includes(purchase.state)) return 'pending';
    try {
      return await this.db.transaction(async client => {
        await client.query(
          `INSERT INTO store_purchases(store,store_subscription_id,expires_at,signed_at) VALUES ('google',$1,$2,now())
           ON CONFLICT (store,store_subscription_id) DO UPDATE SET expires_at=EXCLUDED.expires_at,signed_at=now()`, [token, expiresAt]);
        const voided = purchase.orderId
          ? (await client.query('SELECT voided_at AS "voidedAt" FROM google_voided_orders WHERE order_id=$1', [purchase.orderId])).rows[0] as { voidedAt: Date } | undefined
          : undefined;
        const voidedAt = voided?.voidedAt ?? null;
        // Who holds this token, else who holds the one it replaced, else whose account id it carries.
        const owner: string | undefined = masterId ?? (await client.query(
          `SELECT master_id FROM (
             SELECT master_id, 0 AS rank FROM subscriptions WHERE store='google' AND store_subscription_id=$1
             UNION ALL SELECT master_id, 1 FROM subscriptions WHERE store='google' AND store_subscription_id=$2
             UNION ALL SELECT id, 2 FROM masters WHERE id=$3) owners ORDER BY rank LIMIT 1`,
          [token, purchase.linkedPurchaseToken, purchase.accountId])).rows[0]?.master_id;
        if (!owner) return 'nobody' as const;
        await client.query('SELECT 1 FROM masters WHERE id=$1 FOR NO KEY UPDATE', [owner]);
        // A replacement (a plan change on a shared Google account) of another master's subscription stays theirs.
        if (purchase.linkedPurchaseToken) {
          const holder = (await client.query(`SELECT master_id FROM subscriptions WHERE store='google' AND store_subscription_id=$1 FOR UPDATE`,
            [purchase.linkedPurchaseToken])).rows[0]?.master_id as string | undefined;
          if (holder && holder !== owner) return 'taken' as const;
        }
        const current = (await client.query(
          `SELECT store,store_subscription_id AS "id",expires_at AS "expiresAt",revoked_at AS "revokedAt" FROM subscriptions WHERE master_id=$1 FOR UPDATE`,
          [owner])).rows[0] as { store: string; id: string; expiresAt: Date; revokedAt: Date | null } | undefined;
        const same = current?.store === 'google' && (current.id === token || current.id === purchase.linkedPurchaseToken);
        const fresh = !current || same || (!voidedAt && (current.revokedAt !== null || expiresAt.getTime() > current.expiresAt.getTime()));
        if (fresh) {
          await client.query(
            `INSERT INTO subscriptions(master_id,store,product_id,store_subscription_id,in_trial,expires_at,auto_renew,revoked_at,started_at,renewal_signed_at,updated_at)
             VALUES ($1,'google',$2,$3,$4,$5,$6,$7,$8,NULL,now())
             ON CONFLICT (master_id) DO UPDATE SET store=EXCLUDED.store,product_id=EXCLUDED.product_id,store_subscription_id=EXCLUDED.store_subscription_id,
               in_trial=EXCLUDED.in_trial,expires_at=EXCLUDED.expires_at,auto_renew=EXCLUDED.auto_renew,revoked_at=EXCLUDED.revoked_at,
               started_at=EXCLUDED.started_at,renewal_signed_at=NULL,updated_at=now()`,
            [owner, `${googleProductId}.${purchase.basePlanId}`, token, purchase.inTrial, expiresAt, purchase.autoRenew && purchase.state !== 'EXPIRED',
              voidedAt, purchase.startedAt]);
        }
        return 'saved' as const;
      });
    } catch (error) {
      if ((error as { code?: string }).code === '23505') return 'taken';
      throw error;
    }
  }

  /** Refuses with `premium.required` unless the master has Premium. */
  async requirePremium(masterId: string, query: Pool | PoolClient = this.db.pool) {
    if (!await this.isPremium(masterId, query)) throw premiumRequired();
  }
}
