import { Database } from '../src/database';

/**
 * Gives every master in the test schema a running Premium subscription, as a store purchase would.
 * Tests of Premium features call it after signing the masters in; test/subscriptions.test.ts covers Free.
 */
export async function grantPremium(db: Database, phones?: string[]) {
  await db.pool.query(`INSERT INTO subscriptions(master_id,store,product_id,store_subscription_id,expires_at)
    SELECT id,'apple','me.jazu.app.premium.monthly','test-'||id,now()+interval '1 year' FROM masters
    WHERE $1::text[] IS NULL OR phone=ANY($1)
    ON CONFLICT (master_id) DO UPDATE SET expires_at=EXCLUDED.expires_at,revoked_at=NULL,updated_at=now()`, [phones ?? null]);
}
