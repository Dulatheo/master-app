import 'dotenv/config';
import assert from 'node:assert/strict';
import { generateKeyPairSync, randomUUID } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { test } from 'node:test';
import { INestApplication } from '@nestjs/common';
import { DateTime } from 'luxon';
import { Pool } from 'pg';
import { createApp } from '../src/app';
import { configuration } from '../src/config';
import { Database } from '../src/database';
import { pushMessage, PushService } from '../src/push';
import { DeliveryResult, FcmTransport, PushDevice, PushMessage, pushConfiguration, PushTransport } from '../src/push-delivery';
import { testGoTrue } from './gotrue';

const b64 = (text: string) => Buffer.from(text).toString('base64');
const ecKey = () => generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey.export({ type: 'pkcs8', format: 'pem' }).toString();
const rsaKey = () => generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey.export({ type: 'pkcs8', format: 'pem' }).toString();
const serviceAccount = () => b64(JSON.stringify({ type: 'service_account', project_id: 'jazu-test', client_email: 'push@jazu-test.iam.gserviceaccount.com', private_key: rsaKey() }));

test('push configuration: optional, complete pairs only, base64 only', () => {
  assert.deepEqual(pushConfiguration({}), { apns: null, fcm: null });
  const apnsEnv = { APNS_TEAM_ID: 'J99F52W3Q9', APNS_BUNDLE_ID: 'me.jazu.app', APNS_KEY_ID_SANDBOX: 'ABC123DEFG', APNS_PRIVATE_KEY_BASE64_SANDBOX: b64(ecKey()) };
  const { apns, fcm } = pushConfiguration({ ...apnsEnv, FCM_SERVICE_ACCOUNT_BASE64: serviceAccount() });
  assert.equal(apns?.teamId, 'J99F52W3Q9'); assert.ok(apns?.keys.sandbox); assert.equal(apns?.keys.production, undefined);
  assert.equal(fcm?.projectId, 'jazu-test'); assert.equal(fcm?.tokenUri, 'https://oauth2.googleapis.com/token');
  assert.throws(() => pushConfiguration({ ...apnsEnv, APNS_PRIVATE_KEY_BASE64_SANDBOX: '' }), /APNS_KEY_ID_SANDBOX and APNS_PRIVATE_KEY_BASE64_SANDBOX/);
  // The raw PEM pasted instead of its base64.
  assert.throws(() => pushConfiguration({ ...apnsEnv, APNS_PRIVATE_KEY_BASE64_SANDBOX: ecKey().replaceAll('\n', '') }), /base64/);
  assert.throws(() => pushConfiguration({ ...apnsEnv, APNS_PRIVATE_KEY_BASE64_SANDBOX: b64('not a key') }), /private key/);
  assert.throws(() => pushConfiguration({ ...apnsEnv, APNS_TEAM_ID: '' }), /APNS_TEAM_ID/);
  assert.throws(() => pushConfiguration({ FCM_SERVICE_ACCOUNT_BASE64: b64('{"project_id":"x"}') }), /client_email/);
  assert.throws(() => pushConfiguration({ FCM_SERVICE_ACCOUNT_BASE64: '{"project_id":"x"}' }), /base64/);
});

test('push message: localization keys, tap target and both platform payloads', () => {
  const base = { id: randomUUID(), eventId: randomUUID(), clientName: 'Айгерим', serviceName: 'Женская стрижка', timezone: 'Asia/Almaty', startsAt: new Date('2026-11-14T10:00:00Z') };
  const request = pushMessage({ ...base, kind: 'booking_request', status: 'pending' }, 3);
  const aps = request.apns.aps as Record<string, any>;
  assert.deepEqual(aps.alert, { 'title-loc-key': 'push.bookingRequest.title', 'loc-key': 'push.body', 'loc-args': ['Женская стрижка', 'Айгерим', '14.11 15:00'] });
  assert.equal(request.apns.serviceName, 'Женская стрижка'); assert.equal(request.apns.clientName, 'Айгерим'); assert.equal(request.apns.eventDateTime, '14.11 15:00');
  assert.equal(aps.badge, 3);
  assert.equal(request.apns.type, 'booking_request'); assert.equal(request.apns.eventId, base.eventId);
  assert.deepEqual(request.data, { type: 'booking_request', notificationId: base.id, eventId: base.eventId, start: '2026-11-14T15:00:00.000+05:00', timezone: 'Asia/Almaty',
    serviceName: 'Женская стрижка', clientName: 'Айгерим', eventDateTime: '14.11 15:00', titleKey: 'push.bookingRequest.title', bodyKey: 'push.body', unreadCount: '3' });
  assert.ok(Object.values(request.data).every(value => typeof value === 'string'));
  assert.equal(request.collapseId, base.id);
  assert.equal(pushMessage({ ...base, kind: 'booking_request', status: 'scheduled' }, 0).data.titleKey, 'push.newBooking.title');
  // 20 services of 200 Cyrillic characters: the texts are cut so both payloads stay under 4 KB.
  const long = pushMessage({ ...base, kind: 'booking_request', status: 'pending', serviceName: Array(20).fill('Ж'.repeat(200)).join(' + '), clientName: 'Я'.repeat(200) }, 999);
  assert.equal([...long.data.serviceName!].length, 100); assert.ok(long.data.serviceName!.endsWith('…'));
  assert.equal([...long.data.clientName!].length, 100);
  assert.ok(Buffer.byteLength(JSON.stringify(long.apns)) < 4096); assert.ok(Buffer.byteLength(JSON.stringify(long.data)) < 4096);
  // The cut counts characters, not UTF-16 units: an emoji is never split. 100 characters stay as they are.
  const named = (clientName: string) => pushMessage({ ...base, kind: 'booking_request', status: 'pending', clientName }, 0).data.clientName!;
  assert.equal(named('я'.repeat(99)), 'я'.repeat(99));
  assert.equal(named('я'.repeat(100)), 'я'.repeat(100));
  assert.equal(named('я'.repeat(101)), 'я'.repeat(99) + '…');
  assert.equal(named('💅'.repeat(150)), '💅'.repeat(99) + '…');
  assert.equal(named('Имя "в кавычках" \\ '), 'Имя "в кавычках" \\');
  assert.equal(pushMessage({ ...base, kind: 'booking_cancelled', status: 'cancelled' }, 0).data.titleKey, 'push.bookingCancelled.title');
  assert.equal(pushMessage({ ...base, kind: 'request_cancelled', status: 'cancelled' }, 0).data.titleKey, 'push.requestCancelled.title');
});

test('FCM transport: OAuth token once, then send; UNREGISTERED means invalid', async () => {
  const config = pushConfiguration({ FCM_SERVICE_ACCOUNT_BASE64: serviceAccount() }).fcm!;
  const calls: Array<{ url: string; body: string; auth?: string }> = [];
  let answer: { status: number; body: unknown } = { status: 200, body: { name: 'projects/jazu-test/messages/1' } };
  const fake = (async (url: string, init: RequestInit) => {
    calls.push({ url, body: String(init.body), auth: (init.headers as Record<string, string>).Authorization });
    if (url === config.tokenUri) return new Response(JSON.stringify({ access_token: 'access', expires_in: 3600 }), { status: 200 });
    return new Response(JSON.stringify(answer.body), { status: answer.status });
  }) as typeof fetch;
  const transport = new FcmTransport(config, fake);
  const device: PushDevice = { platform: 'android', token: 'a'.repeat(40), apnsEnvironment: null };
  const message: PushMessage = { apns: {}, data: { type: 'booking_request' }, collapseId: 'id-1' };
  assert.deepEqual(await transport.send(device, message), { outcome: 'sent' });
  assert.match(calls[0]!.body, /grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=/);
  assert.equal(calls[1]!.url, 'https://fcm.googleapis.com/v1/projects/jazu-test/messages:send');
  assert.equal(calls[1]!.auth, 'Bearer access');
  assert.deepEqual(JSON.parse(calls[1]!.body), { message: { token: device.token, data: message.data, android: { priority: 'HIGH', ttl: '86400s' } } });
  answer = { status: 404, body: { error: { status: 'NOT_FOUND', details: [{ errorCode: 'UNREGISTERED' }] } } };
  assert.deepEqual(await transport.send(device, message), { outcome: 'invalid' });
  answer = { status: 503, body: { error: { status: 'UNAVAILABLE' } } };
  assert.deepEqual(await transport.send(device, message), { outcome: 'failed' });
  assert.equal(calls.filter(call => call.url === config.tokenUri).length, 1);
});

class FakeTransport implements PushTransport {
  readonly sent: Array<{ device: PushDevice; message: PushMessage }> = [];
  constructor(readonly platforms: PushDevice['platform'][], private readonly result: (device: PushDevice) => DeliveryResult = () => ({ outcome: 'sent' })) {}
  async send(device: PushDevice, message: PushMessage) { this.sent.push({ device: { ...device }, message }); return this.result(device); }
}

test('Push devices, settings and delivery against an isolated PostgreSQL schema', async t => {
  process.env.NODE_ENV = 'test';
  const schema = `test_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: configuration().databaseUrl });
  let app: INestApplication | undefined;
  let db: Database;
  let base: string;
  const gotrue = await testGoTrue();
  const iosToken = 'AB'.repeat(32);
  const sandboxToken = 'cd'.repeat(32);
  const ios = new FakeTransport(['ios'], device => device.token === sandboxToken && device.apnsEnvironment === 'production'
    ? { outcome: 'sent', environment: 'sandbox' } : { outcome: 'sent' });
  const android = new FakeTransport(['android'], device => ({ outcome: device.token.startsWith('dead') ? 'invalid' : 'sent' }));
  type Identity = { cookie?: string; token?: string; csrf?: string };
  async function call(path: string, method = 'GET', body?: unknown, identity: Identity = {}) {
    const response = await fetch(base + path, { method, headers: { ...(body ? { 'Content-Type': 'application/json' } : {}),
      ...(identity.token ? { Authorization: `Bearer ${identity.token}` } : {}), ...(identity.cookie ? { Cookie: identity.cookie } : {}),
      ...(identity.csrf ? { 'X-CSRF-Token': identity.csrf } : {}) }, body: body ? JSON.stringify(body) : undefined });
    return { status: response.status, body: await response.json() as any, cookie: response.headers.get('set-cookie') };
  }
  async function login(phone: string, customer = false): Promise<Identity> {
    const prefix = customer ? '/customer' : '';
    const request = await call(`${prefix}/auth/request-code`, 'POST', { phone });
    assert.equal(request.status, 200);
    const result = await call(`${prefix}/auth/verify`, 'POST', { challengeId: request.body.challengeId, code: gotrue.codes.get(phone) });
    assert.equal(result.status, 200);
    return { token: result.body.token, cookie: result.cookie?.split(';')[0], csrf: result.body.csrfToken };
  }
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await admin.connect();
    try {
      await setup.query(`SET search_path=${schema},public`);
      for (const file of (await readdir('migrations')).filter(f => f.endsWith('.sql')).sort()) await setup.query(await readFile(`migrations/${file}`, 'utf8'));
    } finally { setup.release(); }
    db = new Database({ options: `-c search_path=${schema},public` });
    app = await createApp({ database: db, quiet: true, pushTransports: [ios, android] });
    await app.listen(0, '127.0.0.1'); base = `${await app.getUrl()}/v1`;
    const push = app.get(PushService);
    const master = await login('+77000000001');
    const otherMaster = await login('+77000000003');
    const service = { id: randomUUID(), name: 'Маникюр', minutes: 60, priceMinor: 700000 };
    const profile = { firstName: 'Мастер', lastName: 'Тест', email: 'private@example.com', dateOfBirth: '1990-01-01', specialization: 'Маникюр', experienceIndex: 1,
      city: 'Алматы', region: '', address: 'Адрес', apartment: '', floor: '', entrance: '', additionalInfo: '', timezone: 'Asia/Almaty', currency: 'KZT', services: [service],
      hours: { weekdays: [0,1,2,3,4,5,6], start: 600, end: 1200, breakStart: 840, breakEnd: 900 } };
    assert.equal((await call('/profile', 'PUT', profile, master)).status, 200);
    const slug = (await call('/workspace', 'GET', undefined, master)).body.bookingPage.slug;

    await t.test('device registration is validated, one per session, and moves with the token', async () => {
      assert.equal((await call('/push-devices/current', 'PUT', { platform: 'ios', token: 'xyz', apnsEnvironment: 'production' }, master)).status, 400);
      assert.equal((await call('/push-devices/current', 'PUT', { platform: 'ios', token: iosToken }, master)).status, 400);
      assert.equal((await call('/push-devices/current', 'PUT', { platform: 'android', token: 'a'.repeat(40), apnsEnvironment: 'production' }, master)).status, 400);
      assert.equal((await call('/push-devices/current', 'PUT', { platform: 'ios', token: iosToken, apnsEnvironment: 'production' })).status, 401);
      // The other master's phone first, then the token is signed in by this master: it moves.
      assert.equal((await call('/push-devices/current', 'PUT', { platform: 'ios', token: iosToken, apnsEnvironment: 'production' }, otherMaster)).status, 200);
      assert.equal((await call('/push-devices/current', 'PUT', { platform: 'ios', token: iosToken, apnsEnvironment: 'production' }, master)).status, 200);
      const rows = (await db.pool.query('SELECT token, master_id FROM push_devices')).rows;
      assert.equal(rows.length, 1); assert.equal(rows[0].token, iosToken.toLowerCase());
      // A refreshed token replaces the session's old one.
      await db.pool.query("UPDATE auth_challenges SET created_at=now()-interval '61 seconds'"); // The per-number resend limit.
      const phone = await login('+77000000001');
      assert.equal((await call('/push-devices/current', 'PUT', { platform: 'android', token: 'old-' + 'a'.repeat(40) }, phone)).status, 200);
      assert.equal((await call('/push-devices/current', 'PUT', { platform: 'android', token: 'dead-' + 'b'.repeat(40) }, phone)).status, 200);
      assert.deepEqual((await db.pool.query('SELECT token FROM push_devices ORDER BY platform')).rows.map(r => r.token), ['dead-' + 'b'.repeat(40), iosToken.toLowerCase()]);
      // A launch and a token refresh at the same time still leave one device for the session.
      const racing = await Promise.all(['race-a-', 'race-b-'].map(prefix => call('/push-devices/current', 'PUT', { platform: 'android', token: prefix + 'c'.repeat(40) }, phone)));
      assert.deepEqual(racing.map(r => r.status), [200, 200]);
      assert.equal((await db.pool.query("SELECT count(*) FROM push_devices WHERE token LIKE 'race-%'")).rows[0].count, '1');
      assert.equal((await call('/push-devices/current', 'PUT', { platform: 'android', token: 'dead-' + 'b'.repeat(40) }, phone)).status, 200);
      // The other master removes only their own (now empty) device.
      assert.equal((await call('/push-devices/current', 'DELETE', undefined, otherMaster)).status, 200);
      assert.equal(Number((await db.pool.query('SELECT count(*) FROM push_devices')).rows[0].count), 2);
    });

    await t.test('settings default on and are per master', async () => {
      assert.deepEqual((await call('/push-settings', 'GET', undefined, master)).body, { bookingRequests: true, cancellations: true, confirmations: true });
      assert.equal((await call('/push-settings', 'PUT', { bookingRequests: true }, master)).status, 400);
      assert.equal((await call('/push-settings', 'PUT', { bookingRequests: true, cancellations: 'no' }, master)).status, 400);
      assert.equal((await call('/push-settings', 'PUT', { bookingRequests: false, cancellations: false }, otherMaster)).status, 200);
      assert.deepEqual((await call('/push-settings', 'GET', undefined, master)).body, { bookingRequests: true, cancellations: true, confirmations: true });
    });

    await db.pool.query("UPDATE auth_challenges SET created_at=now()-interval '61 seconds'");
    const customer = await login('+77000000002', true);
    const day = DateTime.now().setZone('Asia/Almaty').plus({ days: 2 }).startOf('day');
    const book = async (hour: number, requestId = randomUUID()) => {
      const created = await call(`/customer/masters/${slug}/bookings`, 'POST', { requestId, serviceIds: [service.id], start: day.plus({ hours: hour }).toISO(),
        name: 'Айгерим', note: '', expectedTotalMinor: 700000, expectedMinutes: 60 }, customer);
      assert.equal(created.status, 201, JSON.stringify(created.body));
      await push.settled();
      return created.body.id as string;
    };

    await t.test('a booking request pushes once to every device; an invalid token is removed', async () => {
      const requestId = randomUUID();
      const id = await book(10, requestId);
      assert.equal(ios.sent.length, 1); assert.equal(android.sent.length, 1);
      assert.equal(ios.sent[0]!.message.apns.type, 'booking_request'); assert.equal(ios.sent[0]!.message.apns.eventId, id);
      assert.equal(android.sent[0]!.message.data.titleKey, 'push.bookingRequest.title');
      assert.equal(android.sent[0]!.message.data.clientName, 'Айгерим');
      assert.equal(android.sent[0]!.message.data.serviceName, 'Маникюр');
      assert.deepEqual((await db.pool.query("SELECT token FROM push_devices")).rows.map(r => r.token), [iosToken.toLowerCase()]);
      // A replayed request creates nothing and pushes nothing.
      const replay = await call(`/customer/masters/${slug}/bookings`, 'POST', { requestId, serviceIds: [service.id], start: day.plus({ hours: 10 }).toISO(),
        name: 'Айгерим', note: '', expectedTotalMinor: 700000, expectedMinutes: 60 }, customer);
      assert.equal(replay.status, 201); await push.settled();
      assert.equal(ios.sent.length, 1);
    });

    await t.test('a cancellation pushes the visit id; settings turn a kind off', async () => {
      const id = await book(12);
      ios.sent.length = 0;
      assert.equal((await call(`/customer/bookings/${id}/cancel`, 'PUT', {}, customer)).status, 200);
      await push.settled();
      assert.equal(ios.sent.length, 1);
      assert.equal(ios.sent[0]!.message.apns.type, 'request_cancelled'); assert.equal(ios.sent[0]!.message.apns.eventId, id);
      // The tap opens the visit sheet: the cancelled visit is readable by id, only by its master.
      const visit = await call(`/bookings/${id}`, 'GET', undefined, master);
      assert.equal(visit.status, 200); assert.equal(visit.body.id, id); assert.equal(visit.body.status, 'cancelled');
      assert.equal(visit.body.clientName, 'Айгерим'); assert.equal(visit.body.services[0].name, 'Маникюр');
      assert.equal((await call(`/bookings/${id}`, 'GET', undefined, otherMaster)).status, 404);
      assert.equal((await call(`/bookings/${randomUUID()}`, 'GET', undefined, master)).status, 404);
      assert.equal((await call('/bookings/not-a-uuid', 'GET', undefined, master)).status, 400);
      assert.equal((await call(`/bookings/${id}`, 'GET')).status, 401);
      // The tap also marks that notification read; the answer is the badge count left.
      const notificationId = ios.sent[0]!.message.apns.notificationId as string;
      const unread = Number((await db.pool.query('SELECT count(*) FROM notifications WHERE read_at IS NULL')).rows[0].count);
      assert.equal((await call(`/notifications/${notificationId}/read`, 'PUT', undefined, otherMaster)).status, 404);
      assert.deepEqual((await call(`/notifications/${notificationId}/read`, 'PUT', undefined, master)).body, { unreadCount: unread - 1 });
      assert.deepEqual((await call(`/notifications/${notificationId}/read`, 'PUT', undefined, master)).body, { unreadCount: unread - 1 });
      assert.equal((await call(`/notifications/${randomUUID()}/read`, 'PUT', undefined, master)).status, 404);
      assert.equal((await call('/notifications/nope/read', 'PUT', undefined, master)).status, 400);
      const feed = (await call('/notifications', 'GET', undefined, master)).body;
      assert.ok(feed.items.find((item: any) => item.id === notificationId).readAt);
      assert.equal((await call('/push-settings', 'PUT', { bookingRequests: false, cancellations: true }, master)).status, 200);
      ios.sent.length = 0;
      await book(16);
      assert.equal(ios.sent.length, 0);
      assert.equal(Number((await db.pool.query('SELECT count(*) FROM notifications WHERE push_claimed_at IS NULL')).rows[0].count), 0);
      assert.equal((await call('/push-settings', 'PUT', { bookingRequests: true, cancellations: true }, master)).status, 200);
    });

    await t.test('a stale notification is not pushed; the APNs host is corrected', async () => {
      const id = await book(17);
      await db.pool.query('UPDATE notifications SET push_claimed_at=NULL, created_at=now()-interval \'11 minutes\' WHERE event_id=$1', [id]);
      ios.sent.length = 0;
      push.dispatch((await db.pool.query('SELECT master_id FROM calendar_events WHERE id=$1', [id])).rows[0].master_id); await push.settled();
      assert.equal(ios.sent.length, 0);
      await db.pool.query('UPDATE push_devices SET token=$1', [sandboxToken]);
      await book(18);
      assert.equal(ios.sent.length, 1);
      assert.equal((await db.pool.query('SELECT apns_environment FROM push_devices')).rows[0].apns_environment, 'sandbox');
    });

    await t.test('the app reports its phone, OS and version on its own session', async () => {
      const device = { deviceModel: 'iPhone15,2', osVersion: 'iOS 18.1', appVersion: '1.4.0 (52)' };
      assert.equal((await call('/auth/session/device', 'PUT', device)).status, 401);
      assert.equal((await call('/auth/session/device', 'PUT', { ...device, deviceModel: '' }, master)).status, 400);
      assert.equal((await call('/auth/session/device', 'PUT', { ...device, osVersion: '<script>' }, master)).status, 400);
      assert.equal((await call('/auth/session/device', 'PUT', { ...device, extra: 1 }, master)).status, 400);
      assert.equal((await call('/auth/session/device', 'PUT', device, master)).status, 200);
      assert.equal((await call('/auth/session/device', 'PUT', { deviceModel: 'Xiaomi 23021RAA2Y', osVersion: 'Android 14', appVersion: '1.4.0 (52)' }, otherMaster)).status, 200);
      const rows = (await db.pool.query('SELECT device_model, os_version, app_version, device_reported_at FROM sessions WHERE device_model IS NOT NULL ORDER BY device_model COLLATE "C"')).rows;
      assert.deepEqual(rows.map(r => [r.device_model, r.os_version, r.app_version]), [['Xiaomi 23021RAA2Y', 'Android 14', '1.4.0 (52)'], ['iPhone15,2', 'iOS 18.1', '1.4.0 (52)']]);
      assert.ok(rows.every(r => r.device_reported_at));
    });

    await t.test('signing out removes the device', async () => {
      assert.equal((await call('/auth/session', 'DELETE', undefined, master)).status, 200);
      assert.equal(Number((await db.pool.query('SELECT count(*) FROM push_devices')).rows[0].count), 0);
    });
  } finally { if (app) await app.close(); await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`); await admin.end(); await gotrue.close(); }
});
