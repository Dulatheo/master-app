import 'dotenv/config';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { test } from 'node:test';
import { INestApplication } from '@nestjs/common';
import { Pool } from 'pg';
import { createApp } from '../src/app';
import { appleRootCertificates, verifyAppleJws } from '../src/app-store';
import { configuration } from '../src/config';
import { Database } from '../src/database';
import { testAppleSigner } from './app-store-signer';
import { testGoTrue } from './gotrue';

const signer = testAppleSigner();
const day = 86_400_000;
/** Before anything the tests sign, after the test certificates start: what Apple signed earlier. */
const earlier = Date.now();

/** A StoreKit 2 transaction for the monthly plan, bought now; [fields] override. */
function transaction(fields: Record<string, unknown> = {}) {
  const now = Date.now();
  return { bundleId: 'me.jazu.app', environment: 'Sandbox', productId: 'me.jazu.app.premium.monthly', type: 'Auto-Renewable Subscription',
    transactionId: randomUUID(), originalTransactionId: 'original-1', purchaseDate: now, originalPurchaseDate: now, expiresDate: now + 30 * day,
    signedDate: now, ...fields };
}

test('App Store signatures: only a chain to the trusted root with Apple\'s markers counts', () => {
  const payload = { hello: 'world', signedDate: Date.now() };
  assert.deepEqual(verifyAppleJws(signer.sign(payload), [signer.root]), payload);
  // Apple's real root does not trust the test chain.
  assert.throws(() => verifyAppleJws(signer.sign(payload), appleRootCertificates));
  // A chain that ends at its own root, or misses the markers, or a payload changed after signing.
  const other = testAppleSigner();
  assert.throws(() => verifyAppleJws(other.sign(payload), [signer.root]));
  const unmarked = testAppleSigner(false);
  assert.throws(() => verifyAppleJws(unmarked.sign(payload), [unmarked.root]));
  const [head, , signature] = signer.sign(payload).split('.');
  assert.throws(() => verifyAppleJws(`${head}.${Buffer.from(JSON.stringify({ ...payload, hello: 'there' })).toString('base64url')}.${signature}`, [signer.root]));
  // Another key signing under the trusted chain's certificates.
  assert.throws(() => verifyAppleJws(other.sign(payload, signer.x5c), [signer.root]));
  assert.throws(() => verifyAppleJws('not.a.jws', [signer.root]));
  // After the certificates expire.
  assert.throws(() => verifyAppleJws(signer.sign(payload), [signer.root], new Date(Date.now() + 10 * day)));
  // By default the certificates are checked when Apple signed: then, not now, and the date must be there.
  assert.throws(() => verifyAppleJws(signer.sign({ ...payload, signedDate: Date.now() + 10 * day }), [signer.root]));
  assert.throws(() => verifyAppleJws(signer.sign({ hello: 'world' }), [signer.root]));
});

test('App Store purchases and notifications grant Premium, against an isolated PostgreSQL schema', async t => {
  process.env.NODE_ENV = 'test';
  const schema = `test_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: configuration().databaseUrl });
  let app: INestApplication | undefined;
  let db: Database;
  let base: string;
  const gotrue = await testGoTrue();
  async function call(path: string, method = 'GET', body?: unknown, token?: string) {
    const response = await fetch(base + path, { method, headers: { ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}),
      ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: body !== undefined ? JSON.stringify(body) : undefined });
    return { status: response.status, body: await response.json() as any };
  }
  async function login(phone: string) {
    const request = await call('/auth/request-code', 'POST', { phone });
    const verified = await call('/auth/verify', 'POST', { challengeId: request.body.challengeId, code: gotrue.codes.get(phone) });
    assert.equal(verified.status, 200);
    return verified.body.token as string;
  }
  const notify = (fields: Record<string, unknown>, renewal?: Record<string, unknown>, type = 'DID_RENEW') => call('/app-store/notifications', 'POST', {
    signedPayload: signer.sign({ notificationType: type, notificationUUID: randomUUID(), signedDate: Date.now(),
      data: { bundleId: 'me.jazu.app', environment: 'Sandbox', signedTransactionInfo: signer.sign(transaction(fields)),
        ...(renewal ? { signedRenewalInfo: signer.sign({ originalTransactionId: fields.originalTransactionId ?? 'original-1', autoRenewStatus: 1, signedDate: Date.now(), ...renewal }) } : {}) } }) });
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await admin.connect();
    try {
      await setup.query(`SET search_path=${schema},public`);
      for (const file of (await readdir('migrations')).filter(f => f.endsWith('.sql')).sort()) await setup.query(await readFile(`migrations/${file}`, 'utf8'));
    } finally { setup.release(); }
    db = new Database({ options: `-c search_path=${schema},public` });
    app = await createApp({ database: db, quiet: true, pushTransports: [], reminderSender: null, appleRoots: [signer.root] });
    await app.listen(0, '127.0.0.1'); base = `${await app.getUrl()}/v1`;

    const token = await login('+77000000001');
    const other = await login('+77000000002');
    const masterId = (await db.pool.query("SELECT id FROM masters WHERE phone='+77000000001'")).rows[0].id as string;
    const otherId = (await db.pool.query("SELECT id FROM masters WHERE phone='+77000000002'")).rows[0].id as string;
    const purchase = (fields: Record<string, unknown> = {}, as = token, renewal?: Record<string, unknown>) => call('/subscriptions/apple', 'POST', {
      signedTransaction: signer.sign(transaction({ appAccountToken: masterId, ...fields })),
      ...(renewal ? { signedRenewalInfo: signer.sign({ originalTransactionId: fields.originalTransactionId ?? 'original-1', autoRenewStatus: 1, signedDate: Date.now(), ...renewal }) } : {}) }, as);

    await t.test('a forged or foreign transaction grants nothing', async () => {
      assert.equal((await call('/subscriptions/apple', 'POST', { signedTransaction: testAppleSigner().sign(transaction({ appAccountToken: masterId })) }, token)).status, 400);
      assert.equal((await purchase({ bundleId: 'com.example.other' })).status, 400);
      assert.equal((await purchase({ productId: 'me.jazu.app.premium.lifetime' })).status, 400);
      assert.equal((await purchase({ environment: 'Xcode' })).status, 400);
      assert.equal((await call('/subscriptions/apple', 'POST', { signedTransaction: 'x' })).status, 401);
      assert.equal((await call('/subscription', 'GET', undefined, token)).body.tier, 'free');
    });

    await t.test('the free month starts the trial and unlocks Premium', async () => {
      const started = Date.now() - day;
      const response = await purchase({ offerType: 1, offerDiscountType: 'FREE_TRIAL', originalPurchaseDate: started });
      assert.equal(response.status, 200, JSON.stringify(response.body));
      assert.equal(response.body.tier, 'trial');
      assert.equal(response.body.store, 'apple');
      assert.equal(response.body.autoRenew, true);
      assert.equal(new Date(response.body.startedAt).getTime(), started);
    });

    await t.test('another master cannot take the same purchase', async () => {
      const taken = await purchase({}, other);
      assert.equal(taken.status, 409);
      assert.equal(taken.body.key, 'subscription.otherAccount');
      // Even on their own token: the subscription already belongs to the first master.
      const sameId = await call('/subscriptions/apple', 'POST', { signedTransaction: signer.sign(transaction({ appAccountToken: otherId })) }, other);
      assert.equal(sameId.status, 409);
      assert.equal((await call('/subscription', 'GET', undefined, other)).body.tier, 'free');
    });

    await t.test('a renewal moves forward, an earlier period does not move it back', async () => {
      const later = Date.now() + 60 * day;
      assert.equal((await notify({ appAccountToken: masterId, expiresDate: later })).status, 200);
      let plan = (await call('/subscription', 'GET', undefined, token)).body;
      assert.equal(plan.tier, 'premium');
      assert.equal(new Date(plan.expiresAt).getTime(), later);
      // Turning renewal off arrives with an older transaction: only the renewal changes.
      assert.equal((await purchase({ expiresDate: Date.now() + 5 * day }, token, { autoRenewStatus: 0 })).status, 200);
      plan = (await call('/subscription', 'GET', undefined, token)).body;
      assert.equal(new Date(plan.expiresAt).getTime(), later);
      assert.equal(plan.autoRenew, false);
      // Renewal info signed before that, arriving late, does not turn renewal back on.
      assert.equal((await purchase({ expiresDate: Date.now() + 5 * day }, token, { autoRenewStatus: 1, signedDate: earlier })).status, 200);
      assert.equal((await call('/subscription', 'GET', undefined, token)).body.autoRenew, false);
    });

    await t.test('a refund ends Premium, and a purchase signed before it does not bring Premium back', async () => {
      const period = Date.now() + 60 * day;
      assert.equal((await notify({ expiresDate: period, revocationDate: Date.now() }, undefined, 'REFUND')).status, 200);
      assert.equal((await call('/subscription', 'GET', undefined, token)).body.tier, 'expired');
      // The same period as the app saved it before the refund.
      assert.equal((await purchase({ expiresDate: period, signedDate: earlier })).status, 200);
      assert.equal((await call('/subscription', 'GET', undefined, token)).body.tier, 'expired');
      // Another subscription bought before the refund.
      assert.equal((await purchase({ originalTransactionId: 'original-5', purchaseDate: Date.now() - 2 * day, expiresDate: Date.now() + 30 * day })).status, 200);
      assert.equal((await call('/subscription', 'GET', undefined, token)).body.tier, 'expired');
      // Apple reversing the refund signs the period again, later.
      assert.equal((await notify({ expiresDate: period, signedDate: Date.now() + 1000 }, undefined, 'REFUND_REVERSED')).status, 200);
      assert.equal((await call('/subscription', 'GET', undefined, token)).body.tier, 'premium');
    });

    await t.test('the subscription\'s history outlives the account', async () => {
      // Account deletion removes the master's subscription row; what Apple last signed stays.
      const period = new Date((await call('/subscription', 'GET', undefined, token)).body.expiresAt).getTime();
      await db.pool.query('DELETE FROM subscriptions WHERE master_id=$1', [masterId]);
      assert.equal((await purchase({ expiresDate: period, signedDate: earlier })).body.tier, 'free');
      // The transaction as Apple signs it today still counts.
      assert.equal((await purchase({ expiresDate: period, signedDate: Date.now() + 2000 })).body.tier, 'premium');
    });

    await t.test('a notification for an unreported purchase finds the master by the account token', async () => {
      assert.equal((await notify({ originalTransactionId: 'original-2', appAccountToken: otherId }, {}, 'SUBSCRIBED')).status, 200);
      assert.equal((await call('/subscription', 'GET', undefined, other)).body.tier, 'premium');
      // Nobody's purchase is ignored, and forged notifications are refused.
      assert.equal((await notify({ originalTransactionId: 'original-3', appAccountToken: randomUUID() })).status, 200);
      assert.equal((await db.pool.query("SELECT 1 FROM subscriptions WHERE store_subscription_id='original-3'")).rowCount, 0);
      assert.equal((await call('/app-store/notifications', 'POST', { signedPayload: testAppleSigner().sign({ notificationType: 'TEST' }) })).status, 400);
      assert.equal((await call('/app-store/notifications', 'POST', { signedPayload: signer.sign({ notificationType: 'TEST', notificationUUID: randomUUID(), signedDate: Date.now() }) })).status, 200);
    });

    await t.test('an old purchase restored late does not cut a running one short', async () => {
      const running = (await call('/subscription', 'GET', undefined, other)).body;
      const old = await call('/subscriptions/apple', 'POST', { signedTransaction: signer.sign(transaction({ originalTransactionId: 'original-4', appAccountToken: otherId, expiresDate: Date.now() - day })) }, other);
      assert.equal(old.status, 200);
      assert.deepEqual(old.body, running);
    });

    await t.test('a purchase and its notification arriving together keep the later period', async () => {
      const third = await login('+77000000003');
      const thirdId = (await db.pool.query("SELECT id FROM masters WHERE phone='+77000000003'")).rows[0].id as string;
      const renewed = Date.now() + 60 * day;
      await Promise.all([
        purchase({ originalTransactionId: 'original-6', appAccountToken: thirdId }, third),
        notify({ originalTransactionId: 'original-6', appAccountToken: thirdId, expiresDate: renewed }, undefined, 'SUBSCRIBED'),
      ]);
      assert.equal(new Date((await call('/subscription', 'GET', undefined, third)).body.expiresAt).getTime(), renewed);
    });

    await t.test('a refund after the account was deleted still counts', async () => {
      // Bought on an account since deleted: the refund finds nobody, yet the saved purchase no longer counts.
      const gone = randomUUID();
      const period = Date.now() + 300 * day;
      assert.equal((await notify({ originalTransactionId: 'original-7', appAccountToken: gone, expiresDate: period, revocationDate: Date.now() }, undefined, 'REFUND')).status, 200);
      // It would outlast the second master's running subscription, had it not been refunded.
      const running = (await call('/subscription', 'GET', undefined, other)).body;
      const saved = await call('/subscriptions/apple', 'POST', { signedTransaction: signer.sign(transaction({ originalTransactionId: 'original-7', appAccountToken: gone,
        expiresDate: period, signedDate: earlier })) }, other);
      assert.equal(saved.status, 200);
      assert.deepEqual(saved.body, running);
    });

    await t.test('a refund and a restore of the same purchase arriving together grant nothing', async () => {
      const gone = randomUUID();
      const period = Date.now() + 300 * day;
      await Promise.all([
        notify({ originalTransactionId: 'original-8', appAccountToken: gone, expiresDate: period, revocationDate: Date.now() }, undefined, 'REFUND'),
        call('/subscriptions/apple', 'POST', { signedTransaction: signer.sign(transaction({ originalTransactionId: 'original-8', appAccountToken: gone,
          expiresDate: period, signedDate: earlier })) }, other),
      ]);
      // Whichever comes first, the refunded purchase never stands as Premium.
      assert.equal((await db.pool.query("SELECT 1 FROM subscriptions WHERE store_subscription_id='original-8' AND revoked_at IS NULL")).rowCount, 0);
    });

    await t.test('a refund and a restore waiting on the same purchase are written one after the other', async () => {
      // The purchase is known; a transaction holds its record while a restore and then the refund arrive.
      const gone = randomUUID();
      const period = Date.now() + 300 * day;
      await db.pool.query("INSERT INTO store_purchases VALUES ('apple','original-9',$1,$2)", [new Date(period), new Date(earlier - 1000)]);
      const holder = await db.pool.connect();
      try {
        await holder.query('BEGIN');
        await holder.query("SELECT 1 FROM store_purchases WHERE store_subscription_id='original-9' FOR UPDATE");
        // The restore queues first, so it is written first; the refund, which found no owner yet, comes after it.
        const pause = () => new Promise(resolve => setTimeout(resolve, 150));
        const restore = call('/subscriptions/apple', 'POST', { signedTransaction: signer.sign(transaction({ originalTransactionId: 'original-9', appAccountToken: gone,
          expiresDate: period, signedDate: earlier })) }, other);
        await pause();
        const refund = notify({ originalTransactionId: 'original-9', appAccountToken: gone, expiresDate: period, revocationDate: Date.now() }, undefined, 'REFUND');
        await pause();
        await holder.query('COMMIT');
        await Promise.all([restore, refund]);
      } finally { holder.release(); }
      assert.equal((await db.pool.query("SELECT 1 FROM subscriptions WHERE store_subscription_id='original-9' AND revoked_at IS NULL")).rowCount, 0);
    });
  } finally {
    await app?.close();
    await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`);
    await admin.end();
    await gotrue.close();
  }
});
