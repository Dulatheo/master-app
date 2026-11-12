import 'dotenv/config';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { test } from 'node:test';
import { HttpException, ServiceUnavailableException } from '@nestjs/common';
import { Pool } from 'pg';
import { createApp } from '../src/app';
import { configuration } from '../src/config';
import { Database } from '../src/database';
import { SupabaseAuth } from '../src/supabase-auth';
import { testGoTrue } from './gotrue';

// The deletion code goes through the same GoTrue phone OTP as sign-in (WhatsApp in production).
test('account deletion through GoTrue: the code, a wrong code, outages and the verify session', async t => {
  const runtime = await testGoTrue();
  const schema = `test_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: configuration().databaseUrl });
  const db = new Database({ options: `-c search_path=${schema},public` });
  const provider = new SupabaseAuth();
  const original = { requestCode: provider.requestCode, verify: provider.verify, logout: provider.logout };
  let app: Awaited<ReturnType<typeof createApp>> | undefined;
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await admin.connect();
    try {
      await setup.query(`SET search_path=${schema},public`);
      for (const name of (await readdir('migrations')).filter(n => n.endsWith('.sql')).sort()) await setup.query(await readFile(`migrations/${name}`, 'utf8'));
    } finally { setup.release(); }
    app = await createApp({ database: db, auth: provider, quiet: true });
    await app.listen(0, '127.0.0.1');
    const base = await app.getUrl();
    const call = async (path: string, method = 'GET', body?: unknown, token?: string) => {
      const r = await fetch(base + '/v1' + path, { method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: body ? JSON.stringify(body) : undefined });
      return { status: r.status, body: await r.json() as any };
    };
    const login = async (phone: string) => {
      const challenge = await call('/auth/request-code', 'POST', { phone });
      assert.equal(challenge.status, 200);
      const result = await call('/auth/verify', 'POST', { challengeId: challenge.body.challengeId, code: runtime.codes.get(phone) });
      assert.equal(result.status, 200);
      return { token: result.body.token as string, id: result.body.master.id as string };
    };
    const requestDeletion = (token: string) => call('/account/deletion-code', 'POST', undefined, token);
    const row = async (id: string) => (await db.pool.query('SELECT * FROM account_deletion_challenges WHERE id=$1', [id])).rows[0];
    const clearCooldown = (masterId: string) => db.pool.query("UPDATE account_deletion_challenges SET created_at=created_at-interval '2 minutes' WHERE master_id=$1", [masterId]);

    await t.test('the code the provider sent deletes the account; a wrong one is 400 and costs an attempt', async () => {
      const phone = '+77000000002';
      const m = await login(phone);
      let sent = 0; let logouts = 0;
      provider.requestCode = async (value: string) => { sent++; return original.requestCode.call(provider, value); };
      provider.logout = async (token: string) => { logouts++; return original.logout.call(provider, token); };
      const requested = await requestDeletion(m.token);
      assert.equal(requested.status, 200);
      assert.equal(sent, 1);
      const challengeId = requested.body.challengeId as string;
      assert.equal((await row(challengeId)).ready, true);
      const code = runtime.codes.get(phone)!;
      const wrong = code === '111111' ? '222222' : '111111';
      const failed = await call('/account/delete', 'POST', { challengeId, code: wrong }, m.token);
      assert.equal(failed.status, 400);
      assert.equal(failed.body.key, 'account.deleteCodeInvalid');
      assert.equal((await row(challengeId)).attempts, 1);
      assert.equal((await call('/workspace', 'GET', undefined, m.token)).status, 200); // still signed in
      assert.equal((await call('/account/delete', 'POST', { challengeId, code }, m.token)).status, 200);
      // One for the session the check opened, one for the master's own session revoked with the account.
      assert.equal(logouts, 2, 'the provider session opened by the check is closed');
      assert.equal((await call('/workspace', 'GET', undefined, m.token)).status, 401);
      assert.equal(+(await db.pool.query('SELECT count(*) AS n FROM masters WHERE id=$1', [m.id])).rows[0].n, 0);
    });
    provider.requestCode = original.requestCode; provider.logout = original.logout;

    await t.test('outages: a failed send ends the code, a failed check keeps the attempt, a provider 429 is localized', async () => {
      const m = await login('+77000000003');
      provider.requestCode = async () => { throw new ServiceUnavailableException('Unavailable'); };
      assert.equal((await requestDeletion(m.token)).status, 503);
      const failedSend = (await db.pool.query('SELECT * FROM account_deletion_challenges WHERE master_id=$1', [m.id])).rows[0];
      assert.equal(failedSend.ready, false); assert.ok(failedSend.consumed_at);

      provider.requestCode = async () => { throw new HttpException('Too many', 429); };
      await clearCooldown(m.id);
      const limited = await requestDeletion(m.token);
      assert.equal(limited.status, 429);
      assert.equal(limited.body.key, 'account.deleteCodeRateLimited');

      provider.requestCode = original.requestCode;
      await clearCooldown(m.id);
      const challengeId = (await requestDeletion(m.token)).body.challengeId as string;
      provider.verify = async () => { throw new ServiceUnavailableException('Unavailable'); };
      assert.equal((await call('/account/delete', 'POST', { challengeId, code: '123456' }, m.token)).status, 503);
      assert.equal((await row(challengeId)).attempts, 0);
      assert.equal((await call('/workspace', 'GET', undefined, m.token)).status, 200);
    });
  } finally {
    Object.assign(provider, original);
    if (app) await app.close(); else await db.pool.end();
    await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`); await admin.end(); await runtime.close();
  }
});
