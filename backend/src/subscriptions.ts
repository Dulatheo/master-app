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

export type PlanTier = 'free' | 'trial' | 'premium';
export interface Plan {
  tier: PlanTier;
  /** When the paid or free period ends; null on Free. */
  expiresAt: Date | null;
  /** Whether the store will charge again at `expiresAt`. */
  autoRenew: boolean;
  store: 'apple' | 'google' | null;
  productId: string | null;
}

/**
 * SQL: whether the master in `masterColumn` has Premium now. Shared by the reminder job and checks. The
 * column must not belong to an alias `s`: the subquery's own `s` would shadow it.
 */
export const premiumCondition = (masterColumn: string) =>
  `EXISTS (SELECT 1 FROM subscriptions s WHERE s.master_id=${masterColumn} AND s.revoked_at IS NULL AND s.expires_at>now())`;

/** Localization key the apps show (localization/strings.json); they open the paywall on it. */
export const premiumRequiredKey = 'premium.required';
export const premiumRequired = () => new ForbiddenException({ message: 'Эта функция доступна в Jazu Premium.', key: premiumRequiredKey });

const freePlan: Plan = { tier: 'free', expiresAt: null, autoRenew: false, store: null, productId: null };

@Injectable()
export class SubscriptionsService {
  constructor(private readonly db: Database) {}

  async plan(masterId: string, query: Pool | PoolClient = this.db.pool): Promise<Plan> {
    const row = (await query.query(
      `SELECT store,product_id AS "productId",in_trial AS "inTrial",expires_at AS "expiresAt",auto_renew AS "autoRenew"
       FROM subscriptions WHERE master_id=$1 AND revoked_at IS NULL AND expires_at>now()`, [masterId])).rows[0];
    if (!row) return freePlan;
    return { tier: row.inTrial ? 'trial' : 'premium', expiresAt: row.expiresAt, autoRenew: row.autoRenew, store: row.store, productId: row.productId };
  }

  async isPremium(masterId: string, query: Pool | PoolClient = this.db.pool) {
    return (await query.query(`SELECT ${premiumCondition('$1::uuid')} AS premium`, [masterId])).rows[0].premium as boolean;
  }

  /** Refuses with `premium.required` unless the master has Premium. */
  async requirePremium(masterId: string, query: Pool | PoolClient = this.db.pool) {
    if (!await this.isPremium(masterId, query)) throw premiumRequired();
  }
}
