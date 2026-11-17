import 'dotenv/config';
import assert from 'node:assert/strict';
import { generateKeyPairSync, randomUUID, sign, verify } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { test } from 'node:test';
import { BadRequestException, INestApplication, ServiceUnavailableException } from '@nestjs/common';
import { Pool } from 'pg';
import { createApp } from '../src/app';
import { configuration } from '../src/config';
import { Database } from '../src/database';
import { GooglePlay, GooglePlayApi, googlePlayConfiguration, googleSubscription, GoogleSubscription } from '../src/google-play';
import { testGoTrue } from './gotrue';

const day = 86_400_000;

/** Google's answer for a Premium purchase on the yearly plan; [fields] and [item] override. */
function answer(fields: Record<string, unknown> = {}, item: Record<string, unknown> = {}) {
  return {
    kind: 'androidpublisher#subscriptionPurchaseV2', subscriptionState: 'SUBSCRIPTION_STATE_ACTIVE', acknowledgementState: 'ACKNOWLEDGEMENT_STATE_PENDING',
    startTime: new Date(Date.now() - day).toISOString(),
    lineItems: [{ productId: 'premium', expiryTime: new Date(Date.now() + 30 * day).toISOString(), latestSuccessfulOrderId: 'GPA.1', autoRenewingPlan: { autoRenewEnabled: true },
      offerDetails: { basePlanId: 'yearly', offerId: 'free-month' }, offerPhase: { freeTrial: {} }, ...item }],
    ...fields,
  };
}

test('Google\'s answer: the plan, the free month, the account; another product is refused', () => {
  const account = randomUUID();
  const purchase = googleSubscription(answer({ externalAccountIdentifiers: { obfuscatedExternalAccountId: account.toUpperCase() }, linkedPurchaseToken: 'old' }));
  assert.equal(purchase.state, 'ACTIVE');
  assert.equal(purchase.basePlanId, 'yearly');
  assert.equal(purchase.inTrial, true);
  assert.equal(purchase.autoRenew, true);
  assert.equal(purchase.acknowledged, false);
  assert.equal(purchase.accountId, account);
  assert.equal(purchase.linkedPurchaseToken, 'old');
  assert.equal(purchase.orderId, 'GPA.1');
  const paid = googleSubscription(answer({ acknowledgementState: 'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED' }, { offerPhase: { basePrice: {} }, autoRenewingPlan: { autoRenewEnabled: false } }));
  assert.equal(paid.inTrial, false);
  assert.equal(paid.autoRenew, false);
  assert.equal(paid.acknowledged, true);
  assert.equal(googleSubscription(answer({ externalAccountIdentifiers: { obfuscatedExternalAccountId: 'not-a-uuid' } })).accountId, null);
  assert.throws(() => googleSubscription(answer({}, { productId: 'other' })), BadRequestException);
  assert.throws(() => googleSubscription(answer({}, { offerDetails: { basePlanId: 'weekly' } })), BadRequestException);
  assert.throws(() => googleSubscription({ lineItems: 'x' }), BadRequestException);
});

test('Google Play API: a service-account token, one retry, and Pub/Sub tokens checked against Google\'s keys', async () => {
  const service = generateKeyPairSync('rsa', { modulusLength: 2048 });
  const pem = service.privateKey.export({ type: 'pkcs8', format: 'pem' }).toString();
  const json = { client_email: 'play@test.iam.gserviceaccount.com', private_key: pem, token_uri: 'https://oauth2.example/token' };
  const env = (extra: Record<string, string> = {}) => ({ GOOGLE_PLAY_SERVICE_ACCOUNT_BASE64: Buffer.from(JSON.stringify(json)).toString('base64'), ...extra });
  assert.equal(googlePlayConfiguration({}), null);
  assert.throws(() => googlePlayConfiguration(env({ GOOGLE_PLAY_PUSH_AUDIENCE: 'x' })));
  assert.throws(() => googlePlayConfiguration({ GOOGLE_PLAY_PUSH_EMAIL: 'x' }));
  assert.throws(() => googlePlayConfiguration({ GOOGLE_PLAY_SERVICE_ACCOUNT_BASE64: 'bm90IGpzb24=' }));
  const config = googlePlayConfiguration(env({ GOOGLE_PLAY_PUSH_AUDIENCE: 'https://api.test/v1/google-play/notifications', GOOGLE_PLAY_PUSH_EMAIL: 'pubsub@test.iam.gserviceaccount.com' }))!;

  // Google's OIDC signing key, served as JWKS.
  const google = generateKeyPairSync('rsa', { modulusLength: 2048 });
  const jwk = { ...google.publicKey.export({ format: 'jwk' }), kid: 'key-1', alg: 'RS256', use: 'sig' };
  const calls: Array<{ url: string; method: string; auth?: string; body?: string }> = [];
  let tokens = 0;
  let expireNext = false;
  let subscriptionStatus = 200;
  const http = (async (input: string | URL | Request, init: RequestInit = {}) => {
    const url = String(input);
    const headers = (init.headers ?? {}) as Record<string, string>;
    calls.push({ url, method: init.method ?? 'GET', auth: headers.Authorization, body: init.body as string | undefined });
    if (url === json.token_uri) {
      const assertion = new URLSearchParams(init.body as string).get('assertion')!;
      const [head, claims, signature] = assertion.split('.') as [string, string, string];
      assert.ok(verify('sha256', Buffer.from(`${head}.${claims}`), service.publicKey, Buffer.from(signature, 'base64url')), 'the assertion is signed with the service account key');
      const parsed = JSON.parse(Buffer.from(claims, 'base64url').toString());
      assert.equal(parsed.scope, 'https://www.googleapis.com/auth/androidpublisher');
      assert.equal(parsed.iss, json.client_email);
      return Response.json({ access_token: `access-${++tokens}`, expires_in: 3600 });
    }
    if (url === 'https://www.googleapis.com/oauth2/v3/certs') return Response.json({ keys: [jwk] }, { headers: { 'Cache-Control': 'public, max-age=600' } });
    if (expireNext) { expireNext = false; return new Response('{}', { status: 401 }); }
    if (url.includes('/subscriptionsv2/')) return subscriptionStatus === 200 ? Response.json(answer()) : new Response('{"error":{}}', { status: subscriptionStatus });
    if (url.endsWith(':acknowledge')) return new Response('', { status: 200 });
    return new Response('', { status: 500 });
  }) as typeof fetch;
  let clock = Date.now();
  const play = new GooglePlayApi(config, http, () => clock);

  const purchase = await play.subscription('to/ken');
  assert.equal(purchase.basePlanId, 'yearly');
  const get = calls.find(call => call.url.includes('/subscriptionsv2/'))!;
  assert.equal(get.url, 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications/me.jazu.app/purchases/subscriptionsv2/tokens/to%2Fken');
  assert.equal(get.auth, 'Bearer access-1');
  // An access token Google stops accepting is replaced once.
  expireNext = true;
  await play.acknowledge('to/ken');
  const acknowledge = calls.filter(call => call.url.endsWith(':acknowledge')).at(-1)!;
  assert.equal(acknowledge.url, 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications/me.jazu.app/purchases/subscriptions/premium/tokens/to%2Fken:acknowledge');
  assert.equal(acknowledge.method, 'POST');
  assert.equal(acknowledge.auth, 'Bearer access-2');
  subscriptionStatus = 410;
  await assert.rejects(play.subscription('gone'), BadRequestException);
  subscriptionStatus = 503;
  await assert.rejects(play.subscription('later'), ServiceUnavailableException);

  // Pub/Sub's push token.
  const now = Math.floor(Date.now() / 1000);
  const good = { iss: 'https://accounts.google.com', aud: config.push!.audience, email: config.push!.email, email_verified: true, iat: now, exp: now + 3600, sub: '1' };
  const bearer = (claims: Record<string, unknown>, key = google.privateKey, header: Record<string, unknown> = { alg: 'RS256', kid: 'key-1', typ: 'JWT' }) => {
    const input = `${Buffer.from(JSON.stringify(header)).toString('base64url')}.${Buffer.from(JSON.stringify(claims)).toString('base64url')}`;
    return `Bearer ${input}.${sign('sha256', Buffer.from(input), key).toString('base64url')}`;
  };
  assert.equal(await play.verifyPush(bearer(good)), true);
  assert.equal(await play.verifyPush(bearer({ ...good, iss: 'accounts.google.com' })), true);
  assert.equal(await play.verifyPush(undefined), false);
  assert.equal(await play.verifyPush(bearer({ ...good, aud: 'https://elsewhere' })), false);
  assert.equal(await play.verifyPush(bearer({ ...good, email: 'someone@test.iam.gserviceaccount.com' })), false);
  assert.equal(await play.verifyPush(bearer({ ...good, email_verified: false })), false);
  assert.equal(await play.verifyPush(bearer({ ...good, exp: now - 10 })), false);
  assert.equal(await play.verifyPush(bearer({ ...good, iss: 'https://evil.example' })), false);
  assert.equal(await play.verifyPush(bearer(good, service.privateKey)), false);
  assert.equal(await play.verifyPush(bearer(good, google.privateKey, { alg: 'none', kid: 'key-1' })), false);
  assert.equal(await play.verifyPush(bearer(good, google.privateKey, { alg: 'RS256', kid: 'unknown' })), false);
  // Keys are fetched once; an unknown kid fetches them again only a minute later (Google rotating its keys).
  const certs = () => calls.filter(call => call.url.endsWith('/certs')).length;
  assert.equal(certs(), 1);
  clock += 61_000;
  assert.equal(await play.verifyPush(bearer(good, google.privateKey, { alg: 'RS256', kid: 'unknown' })), false);
  assert.equal(certs(), 2);
  // Without push settings nothing passes.
  assert.equal(await new GooglePlayApi({ ...config, push: null }, http).verifyPush(bearer(good)), false);
});

/** A fake Google: purchases by token, the acknowledgements it got, and push requests with "Bearer google". */
class FakeGooglePlay implements GooglePlay {
  purchases = new Map<string, Record<string, unknown>>();
  acknowledged: string[] = [];
  failAcknowledge = false;
  async subscription(token: string): Promise<GoogleSubscription> {
    const found = this.purchases.get(token);
    if (!found) throw new BadRequestException('unknown');
    return googleSubscription(found);
  }
  async acknowledge(token: string) {
    if (this.failAcknowledge) throw new ServiceUnavailableException('down');
    this.acknowledged.push(token);
    this.purchases.set(token, { ...this.purchases.get(token), acknowledgementState: 'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED' });
  }
  async verifyPush(authorization: string | undefined) { return authorization === 'Bearer google'; }
}

test('Google Play purchases and notifications grant Premium, against an isolated PostgreSQL schema', async t => {
  process.env.NODE_ENV = 'test';
  const schema = `test_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: configuration().databaseUrl });
  const google = new FakeGooglePlay();
  let app: INestApplication | undefined;
  let db: Database;
  let base: string;
  const gotrue = await testGoTrue();
  async function call(path: string, method = 'GET', body?: unknown, token?: string, headers: Record<string, string> = {}) {
    const response = await fetch(base + path, { method, headers: { ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}),
      ...(token ? { Authorization: `Bearer ${token}` } : {}), ...headers }, body: body !== undefined ? JSON.stringify(body) : undefined });
    return { status: response.status, body: await response.json().catch(() => null) as any };
  }
  async function login(phone: string) {
    const request = await call('/auth/request-code', 'POST', { phone });
    const verified = await call('/auth/verify', 'POST', { challengeId: request.body.challengeId, code: gotrue.codes.get(phone) });
    assert.equal(verified.status, 200);
    return verified.body.token as string;
  }
  const notify = (notification: Record<string, unknown>, authorization = 'Bearer google') => call('/google-play/notifications', 'POST', {
    message: { data: Buffer.from(JSON.stringify({ version: '1.0', packageName: 'me.jazu.app', eventTimeMillis: String(Date.now()), ...notification })).toString('base64'),
      messageId: randomUUID() }, subscription: 'projects/jazu/subscriptions/play' }, undefined, { Authorization: authorization });
  const changed = (purchaseToken: string, notificationType = 2) => notify({ subscriptionNotification: { version: '1.0', notificationType, purchaseToken } });
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await admin.connect();
    try {
      await setup.query(`SET search_path=${schema},public`);
      for (const file of (await readdir('migrations')).filter(f => f.endsWith('.sql')).sort()) await setup.query(await readFile(`migrations/${file}`, 'utf8'));
    } finally { setup.release(); }
    db = new Database({ options: `-c search_path=${schema},public` });
    app = await createApp({ database: db, quiet: true, pushTransports: [], reminderSender: null, googlePlay: google });
    await app.listen(0, '127.0.0.1'); base = `${await app.getUrl()}/v1`;

    const token = await login('+77000000001');
    const other = await login('+77000000002');
    const masterId = (await db.pool.query("SELECT id FROM masters WHERE phone='+77000000001'")).rows[0].id as string;
    const otherId = (await db.pool.query("SELECT id FROM masters WHERE phone='+77000000002'")).rows[0].id as string;
    const own = (account: string) => ({ externalAccountIdentifiers: { obfuscatedExternalAccountId: account } });
    const report = (purchaseToken: string, as = token) => call('/subscriptions/google', 'POST', { purchaseToken }, as);

    await t.test('an unknown token or a purchase still waiting for payment grants nothing', async () => {
      assert.equal((await report('nobody-knows')).status, 400);
      assert.equal((await call('/subscriptions/google', 'POST', { purchaseToken: 'x' })).status, 401);
      assert.equal((await call('/subscriptions/google', 'POST', { purchaseToken: '' }, token)).status, 400);
      google.purchases.set('pending', answer({ ...own(masterId), subscriptionState: 'SUBSCRIPTION_STATE_PENDING', startTime: undefined }, { expiryTime: undefined }));
      const pending = await report('pending');
      assert.equal(pending.status, 200);
      assert.equal(pending.body.tier, 'free');
      assert.deepEqual(google.acknowledged, []);
    });

    await t.test('the free month starts the trial, and the purchase is acknowledged once', async () => {
      google.purchases.set('first', answer(own(masterId)));
      const response = await report('first');
      assert.equal(response.status, 200, JSON.stringify(response.body));
      assert.equal(response.body.tier, 'trial');
      assert.equal(response.body.store, 'google');
      assert.equal(response.body.productId, 'premium.yearly');
      assert.equal(response.body.autoRenew, true);
      assert.deepEqual(google.acknowledged, ['first']);
      assert.equal((await report('first')).status, 200);
      assert.deepEqual(google.acknowledged, ['first']);
    });

    await t.test('another master cannot take the purchase', async () => {
      const taken = await report('first', other);
      assert.equal(taken.status, 409);
      assert.equal(taken.body.key, 'subscription.otherAccount');
      // Not tied to an account: it still belongs to the master who has it.
      google.purchases.set('first', { ...google.purchases.get('first'), externalAccountIdentifiers: undefined });
      assert.equal((await report('first', other)).status, 409);
      assert.equal((await call('/subscription', 'GET', undefined, other)).body.tier, 'free');
    });

    await t.test('notifications need Google\'s token, and a renewal moves forward', async () => {
      const later = Date.now() + 60 * day;
      google.purchases.set('first', answer({ ...own(masterId), acknowledgementState: 'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED' },
        { expiryTime: new Date(later).toISOString(), offerPhase: { basePrice: {} } }));
      assert.equal((await changed('first', 2)).status === 200, true);
      assert.equal((await notify({ subscriptionNotification: { purchaseToken: 'first', notificationType: 2 } }, 'Bearer forged')).status, 401);
      const plan = (await call('/subscription', 'GET', undefined, token)).body;
      assert.equal(plan.tier, 'premium');
      assert.equal(new Date(plan.expiresAt).getTime(), later);
      // A test notification, another app and nonsense are answered and ignored.
      assert.equal((await notify({ testNotification: { version: '1.0' } })).status, 200);
      assert.equal((await notify({ packageName: 'com.other', subscriptionNotification: { purchaseToken: 'first', notificationType: 2 } })).status, 200);
      assert.equal((await call('/google-play/notifications', 'POST', { message: { data: '!!' } }, undefined, { Authorization: 'Bearer google' })).status, 200);
    });

    await t.test('a plan change moves to the new token, and the old one expiring later changes nothing', async () => {
      const until = Date.now() + 365 * day;
      google.purchases.set('second', answer({ ...own(masterId), linkedPurchaseToken: 'first' }, { expiryTime: new Date(until).toISOString(), offerPhase: { basePrice: {} },
        offerDetails: { basePlanId: 'monthly' }, latestSuccessfulOrderId: 'GPA.2' }));
      assert.equal((await changed('second', 4)).status, 200);
      assert.deepEqual(google.acknowledged, ['first', 'second']);
      google.purchases.set('first', answer({ ...own(masterId), subscriptionState: 'SUBSCRIPTION_STATE_EXPIRED', acknowledgementState: 'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED' },
        { expiryTime: new Date(Date.now() - 1000).toISOString() }));
      assert.equal((await changed('first', 13)).status, 200);
      const plan = (await call('/subscription', 'GET', undefined, token)).body;
      assert.equal(plan.productId, 'premium.monthly');
      assert.equal(new Date(plan.expiresAt).getTime(), until);
    });

    await t.test('a plan change bought over another master\'s subscription stays theirs', async () => {
      // A shared Google account: the second master replaces the first master's subscription.
      google.purchases.set('swapped', answer({ ...own(otherId), linkedPurchaseToken: 'second' }, { offerPhase: { basePrice: {} } }));
      const taken = await report('swapped', other);
      assert.equal(taken.status, 409);
      assert.equal(taken.body.key, 'subscription.otherAccount');
      assert.equal((await call('/subscription', 'GET', undefined, other)).body.tier, 'free');
      assert.ok(!google.acknowledged.includes('swapped'));
      assert.equal((await call('/subscription', 'GET', undefined, token)).body.productId, 'premium.monthly');
    });

    await t.test('a refund ends the period it paid for, even reported again from another account', async () => {
      // A refund of an earlier order leaves the current period alone.
      assert.equal((await notify({ voidedPurchaseNotification: { purchaseToken: 'second', orderId: 'GPA.0', productType: 1, refundType: 1 } })).status, 200);
      assert.equal((await call('/subscription', 'GET', undefined, token)).body.tier, 'premium');
      assert.equal((await notify({ voidedPurchaseNotification: { purchaseToken: 'second', orderId: 'GPA.2', productType: 1, refundType: 1 } })).status, 200);
      assert.equal((await call('/subscription', 'GET', undefined, token)).body.tier, 'expired');
      // The account is deleted (its subscription row with it); Google still calls the purchase active.
      await db.pool.query('DELETE FROM subscriptions WHERE master_id=$1', [masterId]);
      google.purchases.set('second', { ...google.purchases.get('second'), externalAccountIdentifiers: undefined });
      const again = await report('second', other);
      assert.equal(again.status, 200);
      assert.equal(again.body.tier, 'expired');
      // The next renewal is a new, paid order: Premium is back.
      const renewed = Date.now() + 400 * day;
      google.purchases.set('second', answer({ acknowledgementState: 'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED' },
        { expiryTime: new Date(renewed).toISOString(), offerPhase: { basePrice: {} }, offerDetails: { basePlanId: 'monthly' }, latestSuccessfulOrderId: 'GPA.2..1' }));
      assert.equal((await changed('second', 2)).status, 200);
      assert.equal((await call('/subscription', 'GET', undefined, other)).body.tier, 'premium');
    });

    await t.test('a purchase nobody owns is neither saved nor acknowledged', async () => {
      google.purchases.set('stray', answer(own(randomUUID())));
      assert.equal((await changed('stray', 4)).status, 200);
      assert.equal((await db.pool.query("SELECT 1 FROM subscriptions WHERE store_subscription_id='stray'")).rowCount, 0);
      assert.ok(!google.acknowledged.includes('stray'));
    });

    await t.test('a failed acknowledgement fails the request, and the next report acknowledges it', async () => {
      google.purchases.set('third', answer(own(otherId), { offerPhase: { basePrice: {} } }));
      google.failAcknowledge = true;
      assert.equal((await report('third', other)).status, 503);
      assert.equal((await changed('third', 4)).status, 503);
      google.failAcknowledge = false;
      const retried = await report('third', other);
      assert.equal(retried.body.tier, 'premium');
      assert.deepEqual(google.acknowledged.filter(id => id === 'third'), ['third']);
    });
  } finally {
    await app?.close();
    await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`);
    await admin.end();
    await gotrue.close();
  }
});

test('without Google Play settings its endpoints answer 503', async () => {
  process.env.NODE_ENV = 'test';
  const app = await createApp({ quiet: true, pushTransports: [], reminderSender: null, googlePlay: null });
  try {
    await app.listen(0, '127.0.0.1');
    const response = await fetch(`${await app.getUrl()}/v1/google-play/notifications`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' });
    assert.equal(response.status, 503);
  } finally { await app.close(); }
});
