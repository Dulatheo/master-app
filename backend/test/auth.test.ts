import 'dotenv/config';
import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { test } from 'node:test';
import { ServiceUnavailableException } from '@nestjs/common';
import { Pool } from 'pg';
import { createApp } from '../src/app';
import { digest } from '../src/auth';
import { configuration } from '../src/config';
import { Database } from '../src/database';
import { SessionVault } from '../src/session-vault';
import { SupabaseAuth } from '../src/supabase-auth';
import { testGoTrue } from './gotrue';

test('GoTrue account migration, token rotation, outages and revocation', async t => {
  const runtime = await testGoTrue();
  const schema = `test_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: configuration().databaseUrl });
  const db = new Database({ options: `-c search_path=${schema},public` });
  const provider = new SupabaseAuth();
  const vault = new SessionVault(configuration().secret);
  let app: Awaited<ReturnType<typeof createApp>> | undefined;
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await admin.connect();
    try {
      await setup.query(`SET search_path=${schema},public`);
      for (const name of (await readdir('migrations')).filter(n => n.endsWith('.sql')).sort()) await setup.query(await readFile(`migrations/${name}`, 'utf8'));
    } finally { setup.release(); }
    const existingID = randomUUID();
    const legacyToken = randomBytes(32).toString('base64url');
    await db.pool.query('INSERT INTO masters(id,phone,profile) VALUES($1,$2,$3)', [existingID, '+77000000001', { firstName: 'Existing master' }]);
    await db.pool.query("INSERT INTO booking_pages(master_id,slug) VALUES($1,'existing-link')", [existingID]);
    await db.pool.query("INSERT INTO sessions(token_hash,master_id,expires_at) VALUES($1,$2,now()+interval '30 days')", [digest(legacyToken), existingID]);
    app = await createApp({ database: db, auth: provider, quiet: true });
    await app.listen(0, '127.0.0.1');
    const base = await app.getUrl();
    async function call(path: string, method = 'GET', body?: unknown, token?: string) {
      const r = await fetch(base + '/v1' + path, { method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: body ? JSON.stringify(body) : undefined });
      return { status: r.status, body: await r.json() as any };
    }
    let token: string;
    await t.test('old session cannot bypass GoTrue; verified login preserves profile and link', async () => {
      assert.equal((await call('/workspace', 'GET', undefined, legacyToken)).status, 401);
      const challenge = await call('/auth/request-code', 'POST', { phone: '+77000000001' });
      assert.equal(challenge.status, 200);
      assert.equal(challenge.body.code, undefined);
      const input = { challengeId: challenge.body.challengeId, code: runtime.codes.get('+77000000001') };
      assert.equal((await call('/customer/auth/verify', 'POST', input)).status, 401);
      const login = await call('/auth/verify', 'POST', input);
      assert.equal(login.status, 200); token = login.body.token;
      assert.equal(login.body.master.id, existingID);
      assert.equal(login.body.master.profile.firstName, 'Existing master');
      assert.equal(login.body.access_token, undefined); assert.equal(login.body.refresh_token, undefined);
      const workspace = await call('/workspace', 'GET', undefined, token);
      assert.equal(workspace.body.bookingPage.slug, 'existing-link');
      assert.equal((await call('/auth/verify', 'POST', input)).status, 401);
    });
    async function readSession() {
      const row = (await db.pool.query('SELECT provider_session FROM sessions WHERE token_hash=$1', [digest(token!)])).rows[0];
      return { encrypted: row.provider_session, session: vault.open(row.provider_session, `master:${digest(token!)}`) };
    }
    async function expireAccess() {
      const { session } = await readSession(); session.expiresAt = 0;
      await db.pool.query('UPDATE sessions SET provider_session=$2 WHERE token_hash=$1', [digest(token!), vault.seal(session, `master:${digest(token!)}`)]);
      return session;
    }
    await t.test('provider secrets are encrypted and bound to their session and audience', async () => {
      const { encrypted, session } = await readSession();
      assert.equal(encrypted.includes(session.accessToken), false);
      assert.equal(encrypted.includes(session.refreshToken), false);
      assert.throws(() => vault.open(encrypted, `customer:${digest(token!)}`));
      assert.throws(() => vault.open(encrypted, `master:${digest(legacyToken)}`));
      assert.throws(() => new SessionVault('another secret').open(encrypted, `master:${digest(token!)}`));
      assert.equal((await db.pool.query('SELECT auth_user_id FROM masters WHERE id=$1', [existingID])).rows[0].auth_user_id, session.user.id);
    });
    await t.test('concurrent requests rotate one expired GoTrue session once', async () => {
      const old = await expireAccess();
      const refresh = provider.refresh.bind(provider); let count = 0;
      provider.refresh = async token => { count++; return refresh(token); };
      const results = await Promise.all(Array.from({ length: 6 }, () => call('/workspace', 'GET', undefined, token)));
      assert.ok(results.every(r => r.status === 200)); assert.equal(count, 1);
      const { session } = await readSession();
      assert.notEqual(session.refreshToken, old.refreshToken);
      assert.ok(session.expiresAt > Date.now());
      provider.refresh = refresh;
    });
    await t.test('outage after refresh retains the rotated session and recovers without SMS', async () => {
      const old = await expireAccess(); const user = provider.user.bind(provider);
      provider.user = async () => { throw new ServiceUnavailableException('Temporarily unavailable'); };
      assert.equal((await call('/workspace', 'GET', undefined, token)).status, 503);
      assert.notEqual((await readSession()).session.refreshToken, old.refreshToken);
      provider.user = user;
      assert.equal((await call('/workspace', 'GET', undefined, token)).status, 200);
    });
    await t.test('provider revocation cannot be bypassed with an opaque app token', async () => {
      const { session } = await readSession(); await provider.logout(session.accessToken);
      await expireAccess();
      assert.equal((await call('/workspace', 'GET', undefined, token)).status, 401);
      assert.equal((await db.pool.query('SELECT 1 FROM sessions WHERE token_hash=$1', [digest(token!)])).rowCount, 0);
    });
    await t.test('logout still revokes local access when GoTrue is unavailable', async () => {
      const challenge = await call('/auth/request-code', 'POST', { phone: '+77000000003' });
      assert.equal(challenge.status, 200);
      const login = await call('/auth/verify', 'POST', { challengeId: challenge.body.challengeId, code: runtime.codes.get('+77000000003') });
      assert.equal(login.status, 200);
      const user = provider.user.bind(provider); const logout = provider.logout.bind(provider);
      provider.user = provider.logout = async () => { throw new ServiceUnavailableException('Unavailable'); };
      assert.equal((await call('/workspace', 'GET', undefined, login.body.token)).status, 503);
      assert.equal((await call('/auth/session', 'DELETE', undefined, login.body.token)).status, 200);
      provider.user = user; provider.logout = logout;
      assert.equal((await call('/workspace', 'GET', undefined, login.body.token)).status, 401);
    });
    await t.test('delivery outage leaves a challenge unusable', async () => {
      provider.requestCode = async () => { throw new ServiceUnavailableException('Unavailable'); };
      assert.equal((await call('/auth/request-code', 'POST', { phone: '+77000000002' })).status, 503);
      const row = (await db.pool.query('SELECT * FROM auth_challenges WHERE phone=$1', ['+77000000002'])).rows[0];
      assert.equal(row.ready, false); assert.ok(row.consumed_at); assert.equal(row.code_hash, null);
      assert.equal((await call('/auth/verify', 'POST', { challengeId: row.id, code: runtime.codes.get('+77000000002') })).status, 401);
    });
  } finally {
    if (app) await app.close(); else await db.pool.end();
    await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`); await admin.end(); await runtime.close();
  }
});
