import { randomUUID } from 'node:crypto';
import { Pool } from 'pg';
import { startLocalGoTrue } from '../src/local-gotrue';

export async function testGoTrue() {
  process.env.NODE_ENV = 'test';
  const name = `test_auth_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: process.env.DATABASE_URL });
  // Upstream migrations grant read access to this conventional PostgreSQL role.
  // Our local cluster was initialized under masterapp, so create a login-disabled role if absent.
  await admin.query('DO $$ BEGIN CREATE ROLE postgres NOLOGIN; EXCEPTION WHEN duplicate_object OR unique_violation THEN NULL; END $$');
  await admin.query(`CREATE DATABASE ${name}`);
  const databaseURL = new URL(process.env.DATABASE_URL!); databaseURL.pathname = '/' + name;
  const previousURL = process.env.SUPABASE_AUTH_URL;
  const previousPhones = process.env.DEV_PHONE_ALLOWLIST;
  process.env.DEV_PHONE_ALLOWLIST = '+77000000001,+77000000002,+77000000003';
  const cleanup = async () => { await admin.query(`DROP DATABASE ${name} WITH (FORCE)`); await admin.end(); };
  try {
    const runtime = await startLocalGoTrue(databaseURL.toString(), ['+77000000001', '+77000000002', '+77000000003']);
    process.env.SUPABASE_AUTH_URL = runtime.url;
    return { ...runtime, async close() {
      await runtime.stop();
      if (previousURL === undefined) delete process.env.SUPABASE_AUTH_URL; else process.env.SUPABASE_AUTH_URL = previousURL;
      if (previousPhones === undefined) delete process.env.DEV_PHONE_ALLOWLIST; else process.env.DEV_PHONE_ALLOWLIST = previousPhones;
      await cleanup();
    } };
  } catch (error) { await cleanup(); throw error; }
}
