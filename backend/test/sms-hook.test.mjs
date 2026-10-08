import 'dotenv/config';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import pg from 'pg';

test('staging SMS hook gates phones and expiry; codes are inaccessible to application roles', async () => {
  const url = new URL(process.env.DATABASE_URL);
  assert.equal(url.hostname, '127.0.0.1', 'This test may only use local PostgreSQL');
  const client = new pg.Client({ connectionString: url.toString() });
  await client.connect();
  try {
    await client.query('BEGIN');
    const existing = await client.query("SELECT to_regnamespace('staging_auth') AS schema, to_regprocedure('public.masterapp_staging_sms(jsonb)') AS hook");
    assert.equal(existing.rows[0].schema, null, 'Do not overwrite an existing staging setup');
    assert.equal(existing.rows[0].hook, null);
    for (const role of ['anon', 'authenticated', 'supabase_auth_admin']) {
      await client.query(`DO $$ BEGIN CREATE ROLE ${role} NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$`);
    }
    await client.query(await readFile(new URL('../staging/sms-hook.sql', import.meta.url), 'utf8'));
    const hook = async (phone, otp) => (await client.query('SELECT public.masterapp_staging_sms($1::jsonb) AS result', [
      JSON.stringify({ user: { phone }, sms: { otp } }),
    ])).rows[0].result;
    await client.query('SET LOCAL ROLE supabase_auth_admin');
    assert.deepEqual(await hook('77000000001', '456789'), {});
    assert.deepEqual(await hook('+77000000001', '987654'), {});
    assert.equal((await hook('77000000003', '456789')).error.http_code, 403);
    assert.equal((await hook('77000000001', 'bad')).error.http_code, 400);
    assert.equal((await hook(null, '456789')).error.http_code, 403);
    await client.query('RESET ROLE');
    const inbox = (await client.query('SELECT * FROM staging_auth.sms_inbox')).rows;
    assert.equal(inbox.length, 1);
    assert.equal(inbox[0].code, '987654');
    assert.equal(inbox[0].expires_at - inbox[0].created_at, 300_000);
    await client.query("UPDATE staging_auth.allowed_phones SET valid_until=now()-interval '1 second' WHERE phone='+77000000001'");
    await client.query('SET LOCAL ROLE supabase_auth_admin');
    assert.equal((await hook('77000000001', '111111')).error.http_code, 403);
    await client.query('RESET ROLE');
    for (const role of ['anon', 'authenticated']) {
      await client.query(`SET LOCAL ROLE ${role}`);
      for (const sql of ['SELECT * FROM staging_auth.sms_inbox', 'SELECT * FROM staging_auth.allowed_phones',
        "SELECT public.masterapp_staging_sms('{}'::jsonb)"]) {
        await client.query('SAVEPOINT denied');
        await assert.rejects(client.query(sql), { code: '42501' });
        await client.query('ROLLBACK TO SAVEPOINT denied');
      }
      await client.query('RESET ROLE');
    }
  } finally { await client.query('ROLLBACK'); await client.end(); }
});
