import { existsSync, mkdirSync, readFileSync, writeFileSync, chmodSync } from 'node:fs';
import { randomBytes } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import dotenv from 'dotenv';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
process.chdir(root);
const action = process.argv[2];
if (action === 'setup' && !existsSync('.env')) {
  const password = randomBytes(24).toString('hex');
  const template = readFileSync('.env.example', 'utf8')
    .replaceAll('replace-with-a-random-local-password', password)
    .replace('replace-with-a-random-secret-at-least-32-characters', randomBytes(32).toString('hex'));
  writeFileSync('.env', template, { mode: 0o600 });
  console.log('Created .env with local credentials (excluded from git).');
}
if (!existsSync('.env')) throw new Error('Run npm run setup first.');
dotenv.config({ quiet: true });
const bins = [process.env.PG_BIN, '/opt/homebrew/opt/postgresql@17/bin', '/usr/local/opt/postgresql@17/bin'].filter(Boolean);
const bin = bins.find(p => existsSync(resolve(p, 'pg_ctl')));
if (!bin) throw new Error('Install PostgreSQL: brew install postgresql@17 (or set PG_BIN).');
const local = resolve('.local');
const data = resolve(local, 'postgres');
const url = new URL(process.env.DATABASE_URL);
if (url.hostname !== '127.0.0.1' || url.port !== '54329' || url.pathname !== '/masterapp') {
  throw new Error('Local helper only manages 127.0.0.1:54329/masterapp. Use your own database tooling for other URLs.');
}
const env = { ...process.env, PGPASSWORD: decodeURIComponent(url.password) };
function run(command, args, options = {}) {
  const result = spawnSync(resolve(bin, command), args, { env, stdio: 'inherit', ...options });
  if (result.error) throw result.error;
  if (result.status !== 0) throw new Error(`${command} failed (exit ${result.status}).`);
}
const connection = ['-h', url.hostname, '-p', url.port, '-U', decodeURIComponent(url.username)];
if (action === 'setup' || action === 'start') {
  mkdirSync(local, { recursive: true, mode: 0o700 });
  if (!existsSync(resolve(data, 'PG_VERSION'))) {
    if (action !== 'setup') throw new Error('Database is not initialized. Run npm run setup.');
    const passwordFile = resolve(local, 'init-password');
    writeFileSync(passwordFile, env.PGPASSWORD, { mode: 0o600 });
    chmodSync(passwordFile, 0o600);
    run('initdb', ['-D', data, '-U', decodeURIComponent(url.username), '--encoding=UTF8', '--locale=C', '--auth=scram-sha-256', `--pwfile=${passwordFile}`]);
    // It contains the same ignored development-only credential as .env.
  }
  const status = spawnSync(resolve(bin, 'pg_ctl'), ['-D', data, 'status'], { stdio: 'ignore' });
  if (status.status !== 0) run('pg_ctl', ['-D', data, '-l', resolve(local, 'postgres.log'), '-o', '-h 127.0.0.1 -p 54329 -k /tmp', '-w', 'start']);
  const check = spawnSync(resolve(bin, 'psql'), [...connection, '-d', 'postgres', '-tAc', "SELECT 1 FROM pg_database WHERE datname='masterapp'"], { env, encoding: 'utf8' });
  if (check.status !== 0) throw new Error('Cannot connect to the local database.');
  if (check.stdout.trim() !== '1') run('createdb', [...connection, 'masterapp']);
  console.log('PostgreSQL ready at 127.0.0.1:54329. Data persists in backend/.local/postgres.');
  if (action === 'setup') await import('./migrate.mjs');
} else if (action === 'stop') {
  run('pg_ctl', ['-D', data, '-m', 'fast', '-w', 'stop']);
} else if (action === 'status') {
  run('pg_ctl', ['-D', data, 'status']);
} else if (action === 'shell') {
  run('psql', [...connection, '-d', 'masterapp']);
} else if (action === 'backup') {
  mkdirSync(resolve(local, 'backups'), { recursive: true, mode: 0o700 });
  const destination = resolve(local, 'backups', `masterapp-${new Date().toISOString().replaceAll(':', '-')}.dump`);
  run('pg_dump', [...connection, '-d', 'masterapp', '-Fc', '-f', destination]);
  chmodSync(destination, 0o600);
  console.log(`Backup saved: ${destination}`);
} else throw new Error('Unknown action: setup, start, stop, status, shell, backup.');
