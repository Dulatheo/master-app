import { ForbiddenException, Injectable } from '@nestjs/common';
import { Pool, PoolClient } from 'pg';
import { Database } from './database';

/**
 * Jazu Premium. A master is on Free unless the `subscriptions` row says a store subscription is
 * running: Apple or Google bill it, and the server learns of it from them (purchases and webhooks
 * land in later changes). The free month is the store's introductory offer, reported as `trial`.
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

const freePlan: Plan = { tier: 'free', startedAt: null, expiresAt: null, autoRenew: false, store: null, productId: null };

@Injectable()
export class SubscriptionsService {
  constructor(private readonly db: Database) {}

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

  /** Refuses with `premium.required` unless the master has Premium. */
  async requirePremium(masterId: string, query: Pool | PoolClient = this.db.pool) {
    if (!await this.isPremium(masterId, query)) throw premiumRequired();
  }
}
