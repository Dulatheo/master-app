import 'dotenv/config';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import { INestApplication } from '@nestjs/common';
import { DateTime } from 'luxon';
import { Pool } from 'pg';
import { createApp } from '../src/app';
import { CodeDelivery } from '../src/auth';
import { configuration } from '../src/config';
import { Database } from '../src/database';

test('HTTP API against an isolated PostgreSQL schema', async t => {
  process.env.NODE_ENV = 'test';
  const schema = `test_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: configuration().databaseUrl });
  let app: INestApplication | undefined;
  let database: Database;
  let base: string;
  const codes = new Map<string, string>();
  const delivery: CodeDelivery = { async send(phone, code) { codes.set(phone, code); } };
  async function startServer() {
    database = new Database({ options: `-c search_path=${schema},public` });
    app = await createApp({ database, delivery, quiet: true });
    await app.listen(0, '127.0.0.1');
    base = `${await app.getUrl()}/v1`;
  }
  async function call(path: string, method = 'GET', body?: unknown, token?: string) {
    const response = await fetch(base + path, { method, headers: { ...(body ? { 'Content-Type': 'application/json' } : {}), ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: body ? JSON.stringify(body) : undefined });
    return { status: response.status, body: await response.json() as any };
  }
  async function login(phone: string) {
    const challenge = await call('/auth/request-code', 'POST', { phone });
    assert.equal(challenge.status, 200);
    assert.equal(challenge.body.code, undefined);
    const verified = await call('/auth/verify', 'POST', { challengeId: challenge.body.challengeId.toUpperCase(), code: codes.get(phone) });
    assert.equal(verified.status, 200);
    return { ...verified.body, challengeId: challenge.body.challengeId };
  }
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await admin.connect();
    try {
      await setup.query(`SET search_path=${schema},public`);
      await setup.query(await readFile('migrations/001_initial.sql', 'utf8'));
    } finally { setup.release(); }
    await startServer();
    await t.test('health and authentication boundary', async () => {
      assert.equal((await call('/health')).body.database, 'connected');
      assert.equal((await call('/workspace')).status, 401);
      assert.equal((await call('/workspace', 'GET', undefined, 'malformed')).status, 401);
      assert.equal((await call('/auth/request-code', 'POST', { phone: '+77012345678' })).status, 400);
    });
    const first = await login('+77000000001');
    const second = await login('+77000000002');
    await t.test('codes cannot be reused; resend cooldown is persisted', async () => {
      assert.equal((await call('/auth/verify', 'POST', { challengeId: first.challengeId, code: codes.get('+77000000001') })).status, 401);
      assert.equal((await call('/auth/request-code', 'POST', { phone: '+77000000001' })).status, 429);
    });
    const service = { id: randomUUID(), name: 'Маникюр', minutes: 60, priceMinor: 700_000 };
    const profile = { firstName: 'Тест', lastName: 'Мастер', email: '', dateOfBirth: null, specialization: 'Маникюр', experienceIndex: null,
      city: 'Алматы', region: '', address: '', apartment: '', floor: '', entrance: '', additionalInfo: '', timezone: 'Asia/Almaty', currency: 'KZT', services: [service],
      hours: { weekdays: [0, 1, 2, 3, 4, 5, 6], start: 600, end: 1200, breakStart: 840, breakEnd: 900 } };
    assert.equal((await call('/profile', 'PUT', profile, first.token)).status, 200);
    assert.equal((await call('/profile', 'PUT', profile, second.token)).status, 200);
    const contact = { id: randomUUID(), name: 'Тестовый клиент', phone: '+77000000003', note: 'Пожелание' };
    const clientRequest = { requestId: randomUUID(), client: contact };
    await t.test('client persistence, ownership and idempotency', async () => {
      assert.equal((await call('/clients', 'POST', clientRequest, first.token)).status, 201);
      assert.equal((await call('/clients', 'POST', clientRequest, first.token)).status, 201);
      assert.equal((await call('/workspace', 'GET', undefined, first.token)).body.clients.length, 1);
      assert.equal((await call('/workspace', 'GET', undefined, second.token)).body.clients.length, 0);
      assert.equal((await call('/clients', 'POST', { ...clientRequest, client: { ...contact, name: 'Changed' } }, first.token)).status, 409);
      assert.equal((await call('/clients', 'POST', { requestId: randomUUID(), client: { ...contact, id: randomUUID() } }, first.token)).status, 409);
      assert.equal((await call('/clients', 'POST', clientRequest, second.token)).status, 201); // Same phone may belong to both masters.
    });
    const day = DateTime.now().setZone('Asia/Almaty').plus({ days: 2 }).startOf('day');
    const start = day.set({ hour: 10 }).toISO()!;
    const booking = { requestId: randomUUID(), client: contact, services: [service], starts: [start], note: 'Заметка визита', remindClient: false };
    let bookingId: string;
    await t.test('two simultaneous bookings cannot occupy the same slot', async () => {
      const attempts = await Promise.all([call('/bookings', 'POST', booking, first.token), call('/bookings', 'POST', { ...booking, requestId: randomUUID() }, first.token)]);
      assert.deepEqual(attempts.map(a => a.status).sort(), [201, 409]);
      bookingId = attempts.find(a => a.status === 201)!.body.ids[0];
      assert.equal((await call('/bookings', 'POST', booking, second.token)).status, 201); // Independent calendars.
    });
    await t.test('booking retries return the same result without duplication', async () => {
      const retry = { ...booking, requestId: randomUUID(), starts: [day.set({ hour: 11 }).toISO()] };
      const a = await call('/bookings', 'POST', retry, first.token);
      const b = await call('/bookings', 'POST', retry, first.token);
      assert.equal(a.status, 201); assert.deepEqual(a.body, b.body);
    });
    await t.test('server validates work hours, regular breaks and timestamps', async () => {
      for (const hour of [9, 14, 20]) {
        assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [day.set({ hour }).toISO()] }, first.token)).status, 409);
      }
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: ['not-a-date'] }, first.token)).status, 400);
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [day.set({ hour: 12, minute: 7 }).toISO()] }, first.token)).status, 409);
    });
    await t.test('a conflicting series rolls back its earlier occurrences and new client', async () => {
      const request = { ...booking, requestId: randomUUID(), client: { ...contact, id: randomUUID(), phone: '+77000000004' }, starts: [day.set({ hour: 12 }).toISO(), start] };
      assert.equal((await call('/bookings', 'POST', request, first.token)).status, 409);
      const state = (await call('/workspace', 'GET', undefined, first.token)).body;
      assert.equal(state.events.length, 2); assert.equal(state.clients.length, 1);
    });
    await t.test('breaks share overlap protection with appointments', async () => {
      assert.equal((await call('/breaks', 'POST', { requestId: randomUUID(), start, minutes: 30 }, first.token)).status, 409);
      const breakStart = day.set({ hour: 12 }).toISO();
      assert.equal((await call('/breaks', 'POST', { requestId: randomUUID(), start: breakStart, minutes: 30 }, first.token)).status, 201);
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [breakStart] }, first.token)).status, 409);
    });
    await t.test('cancellation is scoped to the master and frees the slot', async () => {
      assert.equal((await call(`/bookings/${bookingId}/cancel`, 'PUT', {}, second.token)).status, 404);
      assert.equal((await call(`/bookings/${bookingId}/cancel`, 'PUT', {}, first.token)).status, 200);
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID() }, first.token)).status, 201);
    });
    await t.test('closed days block new visits without deleting existing visits', async () => {
      assert.equal((await call(`/closed-days/${day.toISODate()}`, 'PUT', { closed: true }, first.token)).status, 200);
      assert.equal((await call(`/availability?day=${day.toISODate()}&minutes=60`, 'GET', undefined, first.token)).body.starts.length, 0);
      const state = (await call('/workspace', 'GET', undefined, first.token)).body;
      assert.equal(state.events.filter((e: any) => e.status === 'scheduled').length, 3);
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [day.set({ hour: 16 }).toISO()] }, first.token)).status, 409);
      await call(`/closed-days/${day.toISODate()}`, 'PUT', { closed: false }, first.token);
      const availability = (await call(`/availability?day=${day.toISODate()}&minutes=60`, 'GET', undefined, first.token)).body.starts;
      assert.ok(availability.includes(day.set({ hour: 16 }).toISO()));
    });
    await t.test('saved data and session survive an API restart; logout revokes access', async () => {
      await app!.close(); await startServer();
      const state = (await call('/workspace', 'GET', undefined, first.token)).body;
      assert.equal(state.master.profile.firstName, 'Тест'); assert.equal(state.clients.length, 1); assert.equal(state.events.length, 4);
      assert.equal(state.events[0].services[0].priceMinor, 700_000);
      assert.equal((await call('/auth/request-code', 'POST', { phone: '+77000000001' })).status, 429);
      assert.equal((await call('/auth/session', 'DELETE', undefined, first.token)).status, 200);
      assert.equal((await call('/workspace', 'GET', undefined, first.token)).status, 401);
    });
    await t.test('incorrect attempts are committed; five failures invalidate a code', async () => {
      await database!.pool.query("UPDATE auth_challenges SET created_at=now()-interval '31 seconds' WHERE phone=$1", ['+77000000001']);
      const challenge = (await call('/auth/request-code', 'POST', { phone: '+77000000001' })).body;
      const correct = codes.get('+77000000001')!;
      const wrong = correct === '000000' ? '111111' : '000000';
      for (let i = 0; i < 5; i++) assert.equal((await call('/auth/verify', 'POST', { challengeId: challenge.challengeId, code: wrong })).status, 401);
      assert.equal((await call('/auth/verify', 'POST', { challengeId: challenge.challengeId, code: correct })).status, 401);
      assert.equal((await database!.pool.query('SELECT attempts FROM auth_challenges WHERE id=$1', [challenge.challengeId])).rows[0].attempts, 5);
    });
    await t.test('production rejects the console authentication configuration', () => {
      process.env.NODE_ENV = 'production';
      assert.throws(configuration, /local-only/);
      process.env.NODE_ENV = 'test';
    });
    await t.test('expired codes and sessions cannot authenticate', async () => {
      await database!.pool.query("UPDATE auth_challenges SET attempts=0,expires_at=now()-interval '1 second' WHERE phone=$1 AND consumed_at IS NULL", ['+77000000001']);
      const challenge = (await database!.pool.query('SELECT id FROM auth_challenges WHERE phone=$1 ORDER BY created_at DESC LIMIT 1', ['+77000000001'])).rows[0];
      assert.equal((await call('/auth/verify', 'POST', { challengeId: challenge.id, code: codes.get('+77000000001') })).status, 401);
      await database!.pool.query("UPDATE sessions SET expires_at=now()-interval '1 second' WHERE master_id=$1", [second.master.id]);
      assert.equal((await call('/workspace', 'GET', undefined, second.token)).status, 401);
    });
  } finally {
    if (app) await app.close();
    // Only the random schema created by this test is removed; user tables are never cleared.
    await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`);
    await admin.end();
  }
});
