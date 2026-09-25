import 'dotenv/config';
import { createHash, randomBytes } from 'node:crypto';
import { existsSync } from 'node:fs';
import { chmod, mkdir, readFile, writeFile } from 'node:fs/promises';
import { spawnSync } from 'node:child_process';
import { resolve } from 'node:path';
import pg from 'pg';
import { startLocalGoTrue } from '../dist/src/local-gotrue.js';

const version = 'v2.197.0';
const archiveHash = '3fb7998e7061e2c14f3f9555b1d94d447358c965395728e0d81eac82e0e5868b';
const directory = resolve('.local/gotrue-bin');
const configFile = resolve('.local/gotrue.json');
const action = process.argv[2];
const appURL = new URL(process.env.DATABASE_URL ?? '');
if (process.env.NODE_ENV !== 'development' || appURL.hostname !== '127.0.0.1' || appURL.port !== '54329' || appURL.pathname !== '/masterapp') {
  throw new Error('This helper only manages local development on 127.0.0.1:54329/masterapp. Run npm run setup first.');
}
if (action === 'setup') {
  await mkdir(directory, { recursive: true, mode: 0o700 });
  const stamp = resolve(directory, 'installed-version');
  if (process.env.GOTRUE_BINARY && !existsSync(resolve(process.env.GOTRUE_BINARY))) throw new Error('GOTRUE_BINARY does not exist.');
  if (!process.env.GOTRUE_BINARY && (!existsSync(stamp) || (await readFile(stamp, 'utf8')).trim() !== version)) {
    if (process.platform !== 'darwin' || process.arch !== 'arm64') throw new Error('Automatic installation supports Apple Silicon. Install the pinned official Auth release for your platform and set GOTRUE_BINARY.');
    const url = `https://github.com/supabase/auth/releases/download/${version}/auth-${version}-darwin-arm64.tar.gz`;
    console.log(`Downloading official Supabase Auth ${version}…`);
    const response = await fetch(url, { signal: AbortSignal.timeout(120000) });
    if (!response.ok) throw new Error('Could not download Supabase Auth.');
    const archive = Buffer.from(await response.arrayBuffer());
    if (createHash('sha256').update(archive).digest('hex') !== archiveHash) throw new Error('Supabase Auth archive checksum mismatch.');
    const destination = resolve(directory, 'auth.tar.gz');
    await writeFile(destination, archive, { mode: 0o600 });
    const extracted = spawnSync('tar', ['-xzf', destination, '-C', directory], { stdio: 'inherit' });
    if (extracted.status !== 0) throw new Error('Could not extract Supabase Auth.');
    await writeFile(stamp, version + '\n');
  }
  if (!existsSync(configFile)) {
    const admin = new pg.Client({ connectionString: appURL.toString() });
    await admin.connect();
    try {
      await admin.query('DO $$ BEGIN CREATE ROLE postgres NOLOGIN; EXCEPTION WHEN duplicate_object OR unique_violation THEN NULL; END $$');
      const role = 'masterapp_auth_owner'; const name = 'masterapp_auth';
      if ((await admin.query('SELECT 1 FROM pg_roles WHERE rolname=$1', [role])).rowCount
          || (await admin.query('SELECT 1 FROM pg_database WHERE datname=$1', [name])).rowCount) {
        throw new Error('Auth database/role already exists, but .local/gotrue.json is missing. Restore that file; existing data will not be overwritten.');
      }
      const password = randomBytes(32).toString('hex');
      const databaseURL = new URL(appURL); databaseURL.username = role; databaseURL.password = password; databaseURL.pathname = '/' + name;
      // All SQL identifiers are fixed constants and the generated password is hex.
      await admin.query(`CREATE ROLE ${role} LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD '${password}'`);
      await admin.query(`CREATE DATABASE ${name} OWNER ${role}`);
      await admin.query(`REVOKE ALL ON DATABASE ${name} FROM PUBLIC`);
      await writeFile(configFile, JSON.stringify({ version, databaseURL: databaseURL.toString(), jwtSecret: randomBytes(32).toString('hex') }, null, 2), { mode: 0o600 });
    } finally { await admin.end(); }
  }
  console.log('Supabase Auth installed. Separate local Auth database ready. Next: npm run auth:start');
} else if (action === 'start') {
  const config = JSON.parse(await readFile(configFile, 'utf8'));
  const authURL = new URL(process.env.SUPABASE_AUTH_URL ?? 'http://127.0.0.1:9999');
  if (authURL.hostname !== '127.0.0.1' || authURL.pathname !== '/' || authURL.protocol !== 'http:') throw new Error('auth:start requires SUPABASE_AUTH_URL=http://127.0.0.1:9999 (or another local port).');
  const phones = (process.env.DEV_PHONE_ALLOWLIST ?? '').split(',').filter(Boolean);
  if (!phones.length || phones.some(phone => !/^\+[1-9]\d{6,14}$/.test(phone))) throw new Error('Set DEV_PHONE_ALLOWLIST to explicit test numbers.');
  const auth = await startLocalGoTrue(config.databaseURL, phones, Number(authURL.port || 80), config.jwtSecret);
  console.log(`Supabase Auth ready: ${auth.url}. Keep this terminal open.`);
  console.log('LOCAL TEST NUMBERS ONLY. No SMS are sent. Codes are valid for this run, up to 24 hours:');
  for (const [phone, code] of auth.codes) console.log(`${phone} → ${code}`);
  for (const signal of ['SIGINT', 'SIGTERM']) process.once(signal, async () => { await auth.stop(); process.exit(0); });
  auth.child.once('exit', code => { process.exitCode = code ?? 1; });
} else if (action === 'backup') {
  const config = JSON.parse(await readFile(configFile, 'utf8'));
  const url = new URL(config.databaseURL);
  const binaries = [process.env.PG_BIN, '/opt/homebrew/opt/postgresql@17/bin', '/usr/local/opt/postgresql@17/bin'].filter(Boolean);
  const directory = binaries.find(p => existsSync(resolve(p, 'pg_dump')));
  if (!directory) throw new Error('Set PG_BIN to your PostgreSQL binaries.');
  await mkdir('.local/backups', { recursive: true, mode: 0o700 });
  const destination = resolve('.local/backups', `masterapp-auth-${new Date().toISOString().replaceAll(':', '-')}.dump`);
  const result = spawnSync(resolve(directory, 'pg_dump'), ['-h', url.hostname, '-p', url.port, '-U', decodeURIComponent(url.username), '-d', url.pathname.slice(1), '-Fc', '-f', destination],
    { env: { ...process.env, PGPASSWORD: decodeURIComponent(url.password) }, stdio: 'inherit' });
  if (result.status !== 0) throw new Error('Auth backup failed.');
  await chmod(destination, 0o600); console.log(`Auth backup saved: ${destination}`);
} else throw new Error('Use setup, start or backup.');
