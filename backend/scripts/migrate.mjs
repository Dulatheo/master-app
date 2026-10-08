import { readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { resolve, dirname } from 'node:path';
import pg from 'pg';
import dotenv from 'dotenv';
const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
dotenv.config({ path: resolve(root, '.env'), quiet: true });
const staging = process.env.APP_ENV === 'staging';
// Staging is built before migrations. Reuse the runtime's project/TLS validation.
const options = staging ? (await import('../dist/src/config.js')).configuration().databaseOptions
  : { connectionString: process.env.DATABASE_URL };
const client = new pg.Client(options);
await client.connect();
try {
  await client.query('BEGIN');
  await client.query("SELECT pg_advisory_xact_lock(hashtext('masterapp-migrations'))");
  if (staging) {
    await client.query('CREATE SCHEMA IF NOT EXISTS masterapp');
    await client.query('REVOKE ALL ON SCHEMA masterapp FROM PUBLIC, anon, authenticated');
    await client.query('ALTER DEFAULT PRIVILEGES IN SCHEMA masterapp REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated');
    await client.query('ALTER DEFAULT PRIVILEGES IN SCHEMA masterapp REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated');
    await client.query('ALTER DEFAULT PRIVILEGES IN SCHEMA masterapp REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC, anon, authenticated');
    await client.query('SET LOCAL search_path=masterapp,extensions,public');
  }
  await client.query('CREATE TABLE IF NOT EXISTS schema_migrations (name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())');
  for (const name of readdirSync(resolve(root, 'migrations')).filter(x => x.endsWith('.sql')).sort()) {
    const applied = await client.query('SELECT 1 FROM schema_migrations WHERE name=$1', [name]);
    if (applied.rowCount) continue;
    await client.query(readFileSync(resolve(root, 'migrations', name), 'utf8'));
    await client.query('INSERT INTO schema_migrations(name) VALUES($1)', [name]);
    console.log(`Applied ${name}`);
  }
  if (staging) {
    await client.query('REVOKE ALL ON ALL TABLES IN SCHEMA masterapp FROM PUBLIC, anon, authenticated');
    await client.query('REVOKE ALL ON ALL SEQUENCES IN SCHEMA masterapp FROM PUBLIC, anon, authenticated');
    await client.query('REVOKE ALL ON ALL FUNCTIONS IN SCHEMA masterapp FROM PUBLIC, anon, authenticated');
  }
  await client.query('COMMIT');
} catch (error) {
  await client.query('ROLLBACK');
  throw error;
} finally { await client.end(); }
