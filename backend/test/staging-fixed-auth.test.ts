import 'dotenv/config';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { test } from 'node:test';
import { Pool } from 'pg';
import { createApp } from '../src/app';
import { AuthService, digest } from '../src/auth';
import { configuration } from '../src/config';
import { Database } from '../src/database';
import { AuthGateway } from '../src/supabase-auth';

test('fixed staging code: HTTP login, isolation, limits, persistence and disabling', async t => {
  const saved = { ...process.env };
  const localURL = configuration().databaseUrl;
  const schema = `test_fixed_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: localURL });
  const noProvider = async (): Promise<never> => { throw new Error('Fixed mode must not contact Supabase Auth'); };
  const provider: AuthGateway = { health: noProvider, requestCode: noProvider, verify: noProvider, refresh: noProvider, user: noProvider, logout: noProvider };
  Object.assign(process.env, {
    APP_ENV: 'staging', NODE_ENV: 'production', HOST: '0.0.0.0', ENABLE_TEST_AUTH: 'false', DEV_ALLOW_LAN: 'false',
    STAGING_AUTH_MODE: 'fixed-code', STAGING_PHONE_ALLOWLIST: '', PUBLIC_ORIGIN: 'https://masterapp-staging.example.com',
    SUPABASE_AUTH_URL: 'https://wofsssommirmgsywnawc.supabase.co/auth/v1', SUPABASE_PUBLISHABLE_KEY: 'test-key',
    DATABASE_URL: 'postgresql://postgres.wofsssommirmgsywnawc:fake@aws-0-eu-central-1.pooler.supabase.com:5432/postgres',
  });
  const db = new Database({ connectionString: localURL, ssl: false, options: `-c search_path=${schema},public` });
  let app: Awaited<ReturnType<typeof createApp>> | undefined;
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await db.pool.connect();
    try {
      for (const name of (await readdir('migrations')).filter(n => n.endsWith('.sql')).sort()) await setup.query(await readFile(`migrations/${name}`, 'utf8'));
    } finally { setup.release(); }
    app = await createApp({ database: db, auth: provider, quiet: true });
    await app.listen(0, '127.0.0.1');
    const base = await app.getUrl();
    const call = async (path: string, body?: unknown, token?: string, method = body ? 'POST' : 'GET', cookie?: string) => {
      const response = await fetch(base + '/v1' + path, { method,
        headers: { 'Content-Type': 'application/json', Origin: process.env.PUBLIC_ORIGIN!,
          ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(cookie ? { Cookie: cookie } : {}) },
        body: body ? JSON.stringify(body) : undefined });
      return { status: response.status, body: await response.json() as any, cookie: response.headers.get('set-cookie')?.split(';')[0] };
    };
    const request = async (phone: string, customer = false) => {
      const result = await call(`${customer ? '/customer' : ''}/auth/request-code`, { phone });
      assert.equal(result.status, 200); assert.equal(result.body.code, undefined);
      return { challengeId: result.body.challengeId, code: '000000' };
    };
    let masterToken = ''; let customerCookie = '';
    const existingId = randomUUID(); const authId = randomUUID();
    await db.pool.query('INSERT INTO masters(id,phone,auth_user_id,profile) VALUES($1,$2,$3,$4)', [existingId, '+15551234567', authId, { firstName: 'Existing' }]);
    await db.pool.query("INSERT INTO booking_pages(master_id,slug) VALUES($1,'existing-fixed-test-link')", [existingId]);
    await t.test('unlisted master keeps profile, Auth binding and booking link; only 000000 works', async () => {
      assert.equal((await call('/health')).body.authDelivery, 'staging-fixed-code');
      assert.equal((await call('/auth/request-code', { phone: 'invalid' })).status, 400);
      const input = await request('+15551234567');
      assert.equal((await call('/auth/verify', { ...input, code: '123456' })).status, 401);
      assert.equal((await call('/customer/auth/verify', input)).status, 401);
      // Fixed-code mode accepts a test country, but only a new master gets it.
      const login = await call('/auth/verify', { ...input, country: 'CA' });
      assert.equal(login.status, 200); masterToken = login.body.token;
      assert.equal(login.body.master.id, existingId); assert.equal(login.body.master.country, 'KZ'); assert.equal(login.body.master.profile.firstName, 'Existing');
      assert.equal((await db.pool.query('SELECT auth_user_id FROM masters WHERE id=$1', [existingId])).rows[0].auth_user_id, authId);
      assert.equal((await call('/workspace', undefined, masterToken)).body.bookingPage.slug, 'existing-fixed-test-link');
      assert.equal((await call('/auth/verify', input)).status, 401);
      assert.equal((await call('/auth/request-code', { phone: '+15551234567' })).status, 429);
    });
    await t.test('new master and customer from arbitrary valid international numbers', async () => {
      const login = await call('/auth/verify', { ...await request('+447700900123'), country: 'US' });
      assert.equal(login.status, 200); assert.equal(login.body.master.phone, '+447700900123'); assert.equal(login.body.master.country, 'US');
      assert.equal((await call('/workspace', undefined, login.body.token)).status, 200);
      const input = await request('+77009998877', true);
      assert.equal((await call('/auth/verify', input)).status, 401);
      const customer = await call('/customer/auth/verify', input);
      assert.equal(customer.status, 200); customerCookie = customer.cookie!;
      assert.equal((await call('/customer/session', undefined, undefined, 'GET', customerCookie)).body.phone, '+77009998877');
      assert.equal((await call('/customer/session', undefined, undefined, 'GET', `masterapp_customer=${masterToken}`)).status, 401);
    });
    await t.test('attempt count, expiry and replacement are still enforced', async () => {
      const exhausted = await request('+77009998878');
      for (let i = 0; i < 5; i++) assert.equal((await call('/auth/verify', { ...exhausted, code: '111111' })).status, 401);
      assert.equal((await call('/auth/verify', exhausted)).status, 401);
      const expired = await request('+77009998879');
      await db.pool.query("UPDATE auth_challenges SET expires_at=now()-interval '1 second' WHERE id=$1", [expired.challengeId]);
      assert.equal((await call('/auth/verify', expired)).status, 401);
      const old = await request('+77009998880');
      await db.pool.query("UPDATE auth_challenges SET created_at=now()-interval '61 seconds' WHERE id=$1", [old.challengeId]);
      const next = await request('+77009998880');
      assert.equal((await call('/auth/verify', old)).status, 401);
      assert.equal((await call('/auth/verify', next)).status, 200);
    });
    await t.test('sessions survive service recreation, but cannot bypass normal Supabase mode', async () => {
      const restarted = new AuthService(db, provider);
      assert.equal((await restarted.authenticate(digest(masterToken))).accountId, existingId);
      const pending = await request('+77009998881');
      process.env.STAGING_AUTH_MODE = 'supabase';
      process.env.STAGING_PHONE_ALLOWLIST = '+15551234567,+77009998877,+77009998881';
      const normal = new AuthService(db, provider);
      await assert.rejects(normal.authenticate(digest(masterToken)), /Сессия/);
      await assert.rejects(normal.authenticate(digest(customerCookie.split('=')[1]! ), 'customer'), /Сессия/);
      await assert.rejects(normal.verify(pending), /Код/);
      process.env.STAGING_AUTH_MODE = 'fixed-code';
      assert.equal((await call('/auth/session', undefined, masterToken, 'DELETE')).status, 200);
      assert.equal((await call('/workspace', undefined, masterToken)).status, 401);
    });
  } finally {
    if (app) await app.close(); else await db.pool.end();
    await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`); await admin.end();
    for (const key of Object.keys(process.env)) if (!(key in saved)) delete process.env[key];
    Object.assign(process.env, saved);
  }
});
