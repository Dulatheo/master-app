import 'dotenv/config';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { test } from 'node:test';
import { HttpException, ServiceUnavailableException } from '@nestjs/common';
import { Pool } from 'pg';
import { AccountDeletionService } from '../src/account-deletion';
import { createApp } from '../src/app';
import { configuration } from '../src/config';
import { Database } from '../src/database';
import { AuthGateway } from '../src/supabase-auth';

test('account deletion: code request limits, isolation, confirmation and data removal', async t => {
  const saved = { ...process.env };
  const localURL = configuration().databaseUrl;
  const schema = `test_delete_${randomUUID().replaceAll('-', '')}`;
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
    const call = async (path: string, method = 'GET', body?: unknown, token?: string) => {
      const response = await fetch(base + '/v1' + path, { method,
        headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
        body: body ? JSON.stringify(body) : undefined });
      return { status: response.status, body: await response.json() as any };
    };
    const login = async (phone: string) => {
      const challenge = await call('/auth/request-code', 'POST', { phone });
      assert.equal(challenge.status, 200);
      const result = await call('/auth/verify', 'POST', { challengeId: challenge.body.challengeId, code: '000000' });
      assert.equal(result.status, 200);
      return { token: result.body.token as string, id: result.body.master.id as string, phone, profileComplete: result.body.master.profileComplete as boolean };
    };
    const requestDeletion = (token: string) => call('/account/deletion-code', 'POST', undefined, token);
    // Moves the deletion codes of a master back in time to clear the 60 s cooldown.
    const clearCooldown = (id: string) => db.pool.query("UPDATE account_deletion_challenges SET created_at=created_at-interval '2 minutes' WHERE master_id=$1", [id]);
    const addLoginRows = (count: number, columns: { phone?: string; ipHash?: string }) => db.pool.query(
      `INSERT INTO auth_challenges(id,phone,ip_hash,expires_at,created_at)
       SELECT gen_random_uuid(), COALESCE($1, 'filler-' || g), COALESCE($2, 'filler-' || g), now()+interval '5 minutes', now()-interval '30 minutes'
       FROM generate_series(1,$3) g`, [columns.phone ?? null, columns.ipHash ?? null, count]);
    const ipHash = async () => (await db.pool.query('SELECT ip_hash FROM account_deletion_challenges LIMIT 1')).rows[0].ip_hash as string;

    const a = await login('+77010000001');
    const b = await login('+77010000002');
    let aChallenge = '';
    await t.test('request returns a challenge; a repeat within 60 s is 429', async () => {
      const first = await requestDeletion(a.token);
      assert.equal(first.status, 200);
      assert.match(first.body.challengeId, /^[0-9a-f-]{36}$/);
      assert.equal(first.body.retryAfterSeconds, 60);
      assert.ok(Date.parse(first.body.expiresAt) > Date.now());
      aChallenge = first.body.challengeId;
      assert.equal((await requestDeletion(a.token)).status, 429);
      assert.equal((await call('/account/deletion-code', 'POST')).status, 401);
    });
    await t.test("master A's requests and 429s do not touch master B's challenge", async () => {
      const bChallenge = await requestDeletion(b.token);
      assert.equal(bChallenge.status, 200);
      assert.equal((await requestDeletion(a.token)).status, 429);
      const rows = (await db.pool.query('SELECT id, consumed_at FROM account_deletion_challenges WHERE master_id=$1', [b.id])).rows;
      assert.equal(rows.length, 1); assert.equal(rows[0].consumed_at, null);
      // A new request revokes only the requester's earlier code.
      await clearCooldown(a.id);
      const renewed = await requestDeletion(a.token);
      assert.equal(renewed.status, 200);
      assert.equal((await db.pool.query('SELECT consumed_at FROM account_deletion_challenges WHERE id=$1', [aChallenge])).rows[0].consumed_at !== null, true);
      assert.equal((await call('/account/delete', 'POST', { challengeId: aChallenge, code: '123456' }, a.token)).status, 400);
      aChallenge = renewed.body.challengeId;
      assert.equal((await db.pool.query('SELECT consumed_at FROM account_deletion_challenges WHERE id=$1', [bChallenge.body.challengeId])).rows[0].consumed_at, null);
    });
    await t.test('parallel requests of one master give exactly one 200', async () => {
      const c = await login('+77010000003');
      const results = await Promise.all(Array.from({ length: 5 }, () => requestDeletion(c.token)));
      assert.equal(results.filter(r => r.status === 200).length, 1);
      assert.equal(results.filter(r => r.status === 429).length, 4);
    });
    await t.test('11th request in an hour for one phone is 429, sign-in codes count', async () => {
      const d = await login('+77010000004'); // one sign-in code
      assert.equal((await requestDeletion(d.token)).status, 200); // 2
      await addLoginRows(7, { phone: d.phone }); // 9 in total
      await clearCooldown(d.id);
      assert.equal((await requestDeletion(d.token)).status, 200); // 10th
      await clearCooldown(d.id);
      const limited = await requestDeletion(d.token);
      assert.equal(limited.status, 429); assert.ok(limited.body.message);
      // The window is one hour: older requests no longer count.
      await db.pool.query("UPDATE auth_challenges SET created_at=created_at-interval '2 hours' WHERE phone=$1", [d.phone]);
      assert.equal((await requestDeletion(d.token)).status, 200);
    });
    await t.test('51st request in an hour from one IP is 429, sign-in codes count', async () => {
      const e = await login('+77010000005');
      const hash = await ipHash();
      const used = +(await db.pool.query(`SELECT
        (SELECT count(*) FROM auth_challenges WHERE ip_hash=$1 AND created_at > now()-interval '1 hour')
        + (SELECT count(*) FROM account_deletion_challenges WHERE ip_hash=$1 AND created_at > now()-interval '1 hour') AS n`, [hash])).rows[0].n;
      await addLoginRows(49 - used, { ipHash: hash });
      assert.equal((await requestDeletion(e.token)).status, 200); // 50th
      await clearCooldown(e.id);
      assert.equal((await requestDeletion(e.token)).status, 429);
      // Sign-in counts deletion codes too.
      assert.equal((await call('/auth/request-code', 'POST', { phone: '+77010000008' })).status, 429);
    });
    await t.test('sign-in counts earlier deletion codes toward the hourly phone limit', async () => {
      await db.pool.query("UPDATE auth_challenges SET created_at=created_at-interval '2 hours'"); // free the IP window
      await db.pool.query("UPDATE account_deletion_challenges SET created_at=created_at-interval '2 hours'");
      const h = await login('+77010000009'); // one sign-in code
      for (let i = 0; i < 9; i++) {
        assert.equal((await requestDeletion(h.token)).status, 200);
        await clearCooldown(h.id);
      }
      await db.pool.query("UPDATE auth_challenges SET created_at=created_at-interval '2 minutes' WHERE phone=$1", [h.phone]); // sign-in cooldown over
      assert.equal((await call('/auth/request-code', 'POST', { phone: h.phone })).status, 429);
    });
    await t.test('wrong, foreign, expired, used and over-attempted challenges are 400, never 401', async () => {
      await db.pool.query("UPDATE auth_challenges SET created_at=created_at-interval '2 hours'"); // free the IP window
      const f = await login('+77010000006');
      const g = await login('+77010000007');
      await db.pool.query("UPDATE account_deletion_challenges SET created_at=created_at-interval '2 hours'"); // free the IP window
      const fChallenge = (await requestDeletion(f.token)).body.challengeId;
      const bad = async (token: string, body: unknown) => {
        const r = await call('/account/delete', 'POST', body, token);
        assert.equal(r.status, 400, JSON.stringify(r.body)); assert.ok(r.body.message);
      };
      await bad(f.token, { challengeId: randomUUID(), code: '123456' });
      await bad(f.token, { challengeId: 'nope', code: '123456' });
      await bad(f.token, { challengeId: fChallenge, code: '12345' });
      await bad(f.token, { challengeId: fChallenge, code: '123456', extra: 1 });
      await bad(g.token, { challengeId: fChallenge, code: '123456' }); // foreign
      await db.pool.query("UPDATE account_deletion_challenges SET expires_at=now()-interval '1 second' WHERE id=$1", [fChallenge]);
      await bad(f.token, { challengeId: fChallenge, code: '123456' }); // expired
      await clearCooldown(f.id);
      const second = (await requestDeletion(f.token)).body.challengeId;
      // Failed confirmations: increments persist and concurrent attempts are counted atomically.
      const service = app!.get(AccountDeletionService) as unknown as { codeMatches: (phone: string, code: string) => Promise<boolean> };
      const original = service.codeMatches;
      const attempts = async () => +(await db.pool.query('SELECT attempts FROM account_deletion_challenges WHERE id=$1', [second])).rows[0].attempts;
      service.codeMatches = async () => false;
      try {
        await bad(f.token, { challengeId: second, code: '123456' });
        assert.equal(await attempts(), 1);
        await Promise.all(Array.from({ length: 4 }, () => bad(f.token, { challengeId: second, code: '123456' })));
        assert.equal(await attempts(), 5);
        service.codeMatches = original;
        await bad(f.token, { challengeId: second, code: '000000' }); // 6th attempt, even with the right code
        assert.equal(await attempts(), 5);
      } finally { service.codeMatches = original; }
      assert.equal((await call('/workspace', 'GET', undefined, f.token)).status, 200); // still signed in
    });
    await t.test('deleting with the right code removes only that master; sign-in again starts empty', async () => {
      // A fixed name: random hex can trip the profanity filter (e.g. "e6..." reads as "еб").
      for (const m of [a, b]) {
        assert.equal((await call('/clients', 'POST', { requestId: randomUUID(), client: { id: randomUUID(), name: 'Test client', phone: m === a ? '+77010009001' : '+77010009002', note: '' } }, m.token)).status, 201);
        assert.equal((await call('/closed-days/2030-01-01', 'PUT', { closed: true }, m.token)).status, 200);
      }
      await db.pool.query("UPDATE masters SET profile_complete=true, profile='{\"firstName\":\"Gone\"}' WHERE id=$1", [a.id]);
      const countOwned = async (id: string) => {
        const tables = (await db.pool.query(`SELECT table_name FROM information_schema.columns WHERE table_schema=$1 AND column_name='master_id' AND table_name<>'account_deletion_challenges'`, [schema])).rows;
        let total = 0;
        for (const { table_name } of tables) total += +(await db.pool.query(`SELECT count(*) AS n FROM ${table_name} WHERE master_id=$1`, [id])).rows[0].n;
        return total + +(await db.pool.query('SELECT count(*) AS n FROM masters WHERE id=$1', [id])).rows[0].n;
      };
      assert.ok(await countOwned(a.id) > 3); const bBefore = await countOwned(b.id);
      const bChallenge = (await db.pool.query('SELECT id FROM account_deletion_challenges WHERE master_id=$1', [b.id])).rows[0].id;
      assert.equal((await call('/account/delete', 'POST', { challengeId: aChallenge, code: '000000' }, a.token)).status, 200);
      assert.equal((await call('/workspace', 'GET', undefined, a.token)).status, 401);
      assert.equal(await countOwned(a.id), 0);
      assert.equal(await countOwned(b.id), bBefore);
      // Limit records survive the account.
      assert.ok(+(await db.pool.query('SELECT count(*) AS n FROM account_deletion_challenges WHERE master_id=$1', [a.id])).rows[0].n >= 2);
      assert.equal((await call('/account/delete', 'POST', { challengeId: aChallenge, code: '000000' }, b.token)).status, 400);
      // B deletes by its own challenge, whatever A did.
      assert.equal((await call('/account/delete', 'POST', { challengeId: bChallenge, code: '000000' }, b.token)).status, 200);
      assert.equal(await countOwned(b.id), 0);
      await db.pool.query("UPDATE auth_challenges SET created_at=created_at-interval '2 hours'"); // free the sign-in windows
      const again = await login(a.phone);
      assert.notEqual(again.id, a.id);
      assert.equal(again.profileComplete, false);
      const workspace = await call('/workspace', 'GET', undefined, again.token);
      assert.equal(workspace.status, 200);
    });
    await t.test('deletion waits for an in-flight writer holding the master row lock and removes its rows', async () => {
      await db.pool.query("UPDATE auth_challenges SET created_at=created_at-interval '2 hours'"); // free the IP window
      await db.pool.query("UPDATE account_deletion_challenges SET created_at=created_at-interval '2 hours'");
      const m = await login('+77010000010');
      const challengeId = (await requestDeletion(m.token)).body.challengeId as string;
      const writer = await db.pool.connect();
      try {
        // A writer takes the same lock as bookings and workspace writes, then inserts a child row.
        await writer.query('BEGIN');
        await writer.query('SELECT id FROM masters WHERE id=$1 FOR UPDATE', [m.id]);
        await writer.query("INSERT INTO closed_days(master_id, day) VALUES($1, '2031-02-03')", [m.id]);
        let settled = false;
        const deletion = call('/account/delete', 'POST', { challengeId, code: '000000' }, m.token).then(r => { settled = true; return r; });
        // Deterministic: wait until the deletion is blocked on a lock, not a fixed sleep.
        let blocked = false;
        for (let i = 0; i < 200 && !blocked; i++) {
          blocked = +(await db.pool.query(
            "SELECT count(*) AS n FROM pg_stat_activity WHERE datname=current_database() AND wait_event_type='Lock' AND query ILIKE '%FROM masters%'")).rows[0].n > 0;
          if (!blocked) await new Promise(resolve => setTimeout(resolve, 25));
        }
        assert.ok(blocked, 'deletion must wait for the master row lock');
        assert.equal(settled, false);
        await writer.query('COMMIT');
        const result = await deletion;
        assert.equal(result.status, 200, JSON.stringify(result.body));
      } finally { await writer.query('ROLLBACK').catch(() => undefined); writer.release(); }
      assert.equal(+(await db.pool.query('SELECT count(*) AS n FROM closed_days WHERE master_id=$1', [m.id])).rows[0].n, 0);
      assert.equal(+(await db.pool.query('SELECT count(*) AS n FROM masters WHERE id=$1', [m.id])).rows[0].n, 0);
    });
    await t.test('confirm with a valid challenge after the master row is gone is 400 account.deleteCodeInvalid', async () => {
      await db.pool.query("UPDATE auth_challenges SET created_at=created_at-interval '2 hours'");
      await db.pool.query("UPDATE account_deletion_challenges SET created_at=created_at-interval '2 hours'");
      const n = await login('+77010000011');
      const challengeId = (await requestDeletion(n.token)).body.challengeId as string;
      await db.pool.query('DELETE FROM sessions WHERE master_id=$1', [n.id]);
      await db.pool.query('DELETE FROM booking_pages WHERE master_id=$1', [n.id]); // created at sign-in
      await db.pool.query('DELETE FROM masters WHERE id=$1', [n.id]);
      const service = app!.get(AccountDeletionService);
      await assert.rejects(service.confirm(n.id, 'unused-hash', { challengeId, code: '000000' }), (error: any) => {
        assert.equal(error.getStatus(), 400);
        assert.equal(error.getResponse().key, 'account.deleteCodeInvalid');
        return true;
      });
    });
    await t.test('sign-in and deletion codes on one phone end each other, so guesses get one 5-attempt budget', async () => {
      await db.pool.query("UPDATE auth_challenges SET created_at=created_at-interval '2 hours'");
      await db.pool.query("UPDATE account_deletion_challenges SET created_at=created_at-interval '2 hours'");
      const p = await login('+77010000012');
      const freeSignInCooldown = () => db.pool.query("UPDATE auth_challenges SET created_at=created_at-interval '2 minutes' WHERE phone=$1", [p.phone]);
      // A deletion code, then a sign-in code: the deletion code is over.
      const deletion = (await requestDeletion(p.token)).body.challengeId as string;
      await freeSignInCooldown();
      const signIn = await call('/auth/request-code', 'POST', { phone: p.phone });
      assert.equal(signIn.status, 200);
      assert.notEqual((await db.pool.query('SELECT consumed_at FROM account_deletion_challenges WHERE id=$1', [deletion])).rows[0].consumed_at, null);
      assert.equal((await call('/account/delete', 'POST', { challengeId: deletion, code: '000000' }, p.token)).status, 400);
      // A sign-in code, then a deletion code: the sign-in code is over.
      await clearCooldown(p.id);
      const next = (await requestDeletion(p.token)).body.challengeId as string;
      assert.notEqual((await db.pool.query('SELECT consumed_at FROM auth_challenges WHERE id=$1', [signIn.body.challengeId])).rows[0].consumed_at, null);
      assert.equal((await call('/auth/verify', 'POST', { challengeId: signIn.body.challengeId, code: '000000' })).status, 401);
      assert.equal(+(await db.pool.query('SELECT count(*) AS n FROM account_deletion_challenges WHERE phone=$1 AND consumed_at IS NULL', [p.phone])).rows[0].n, 1);
      // A wrong code costs an attempt; the open code still works.
      assert.equal((await call('/account/delete', 'POST', { challengeId: next, code: '123456' }, p.token)).status, 400);
      assert.equal((await call('/account/delete', 'POST', { challengeId: next, code: '000000' }, p.token)).status, 200);
    });
    await t.test('a code the provider has not sent yet cannot confirm', async () => {
      await db.pool.query("UPDATE auth_challenges SET created_at=created_at-interval '2 hours'");
      await db.pool.query("UPDATE account_deletion_challenges SET created_at=created_at-interval '2 hours'");
      const q = await login('+77010000013');
      const challengeId = (await requestDeletion(q.token)).body.challengeId as string;
      await db.pool.query('UPDATE account_deletion_challenges SET ready=false WHERE id=$1', [challengeId]);
      assert.equal((await call('/account/delete', 'POST', { challengeId, code: '000000' }, q.token)).status, 400);
      assert.equal((await call('/workspace', 'GET', undefined, q.token)).status, 200);
    });
    await t.test('a provider rejection costs the attempt; an outage or throttling gives it back', async () => {
      await db.pool.query("UPDATE auth_challenges SET created_at=created_at-interval '2 hours'");
      await db.pool.query("UPDATE account_deletion_challenges SET created_at=created_at-interval '2 hours'");
      const r = await login('+77010000014');
      const challengeId = (await requestDeletion(r.token)).body.challengeId as string;
      const attempts = async () => +(await db.pool.query('SELECT attempts FROM account_deletion_challenges WHERE id=$1', [challengeId])).rows[0].attempts;
      const service = app!.get(AccountDeletionService) as unknown as { codeMatches: (phone: string, code: string) => Promise<boolean> };
      const original = service.codeMatches;
      const confirm = () => call('/account/delete', 'POST', { challengeId, code: '123456' }, r.token);
      try {
        // Outages (a 5xx or a network error) and provider throttling check no code, so they do not count.
        service.codeMatches = async () => { throw new ServiceUnavailableException('Unavailable'); };
        assert.equal((await confirm()).status, 503);
        service.codeMatches = async () => { throw new TypeError('fetch failed'); };
        assert.equal((await confirm()).status, 500);
        service.codeMatches = async () => { throw new HttpException('Too many', 429); };
        const limited = await confirm();
        assert.equal(limited.status, 429); assert.equal(limited.body.key, 'account.deleteCodeRateLimited');
        assert.equal(await attempts(), 0);
        // Other rejections besides 401 answer the code: each one counts, and the app sees the localized 400.
        for (const status of [400, 403, 422, 400, 403]) {
          service.codeMatches = async () => { throw new HttpException('Rejected', status); };
          const rejected = await confirm();
          assert.equal(rejected.status, 400); assert.equal(rejected.body.key, 'account.deleteCodeInvalid');
        }
        assert.equal(await attempts(), 5);
        // The budget is spent: even the right code no longer works.
        service.codeMatches = original;
        assert.equal((await call('/account/delete', 'POST', { challengeId, code: '000000' }, r.token)).status, 400);
      } finally { service.codeMatches = original; }
      assert.equal((await call('/workspace', 'GET', undefined, r.token)).status, 200);
    });
  } finally {
    if (app) await app.close(); else await db.pool.end();
    await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`); await admin.end();
    for (const key of Object.keys(process.env)) if (!(key in saved)) delete process.env[key];
    Object.assign(process.env, saved);
  }
});
