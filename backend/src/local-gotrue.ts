// Local tooling only: never imported by the running MasterApp API.
import { spawn } from 'node:child_process';
import { randomBytes, randomInt } from 'node:crypto';
import { existsSync } from 'node:fs';
import { createServer } from 'node:net';
import { dirname, resolve } from 'node:path';
import { Pool } from 'pg';

export async function startLocalGoTrue(databaseURL: string, phones: string[], port?: number, jwtSecret = randomBytes(32).toString('hex')) {
  const db = new URL(databaseURL);
  if (!['development', 'test'].includes(process.env.NODE_ENV ?? '') || !['127.0.0.1', 'localhost'].includes(db.hostname)) throw new Error('Local GoTrue requires a loopback database and development/test environment.');
  const binary = resolve(process.env.GOTRUE_BINARY ?? '.local/gotrue-bin/auth');
  if (!existsSync(binary)) throw new Error('Supabase Auth is not installed. Run npm run auth:setup.');
  const database = new Pool({ connectionString: databaseURL });
  try { await database.query('CREATE SCHEMA IF NOT EXISTS auth'); } finally { await database.end(); }
  db.searchParams.set('search_path', 'auth');
  const authDatabaseURL = db.toString();
  {
    const socket = createServer();
    await new Promise<void>((ok, fail) => { socket.once('error', fail); socket.listen(port ?? 0, '127.0.0.1', ok); });
    port = (socket.address() as { port: number }).port;
    await new Promise<void>(ok => socket.close(() => ok()));
  }
  const codes = new Map(phones.map(phone => [phone, String(randomInt(0, 1_000_000)).padStart(6, '0')]));
  const env: NodeJS.ProcessEnv = {
    PATH: process.env.PATH, HOME: process.env.HOME, TMPDIR: process.env.TMPDIR,
    GOTRUE_DB_DRIVER: 'postgres', GOTRUE_DB_DATABASE_URL: authDatabaseURL, DATABASE_URL: authDatabaseURL, DB_NAMESPACE: 'auth', GOTRUE_DB_NAMESPACE: 'auth',
    GOTRUE_API_HOST: '127.0.0.1', PORT: String(port), API_EXTERNAL_URL: `http://127.0.0.1:${port}`,
    GOTRUE_SITE_URL: 'http://localhost:3000', GOTRUE_JWT_SECRET: jwtSecret, GOTRUE_JWT_EXP: '3600',
    GOTRUE_JWT_AUD: 'authenticated', GOTRUE_JWT_DEFAULT_GROUP_NAME: 'authenticated',
    GOTRUE_EXTERNAL_EMAIL_ENABLED: 'false', GOTRUE_EXTERNAL_PHONE_ENABLED: 'true',
    GOTRUE_EXTERNAL_ANONYMOUS_USERS_ENABLED: 'false', GOTRUE_SMS_AUTOCONFIRM: 'false',
    GOTRUE_SMS_OTP_EXP: '300', GOTRUE_SMS_OTP_LENGTH: '6', GOTRUE_SMS_MAX_FREQUENCY: process.env.NODE_ENV === 'test' ? '1ms' : '60s',
    GOTRUE_SMS_TEST_OTP: [...codes].map(([phone, code]) => `${phone.slice(1)}:${code}`).join(','),
    GOTRUE_SMS_TEST_OTP_VALID_UNTIL: new Date(Date.now() + 24 * 3600_000).toISOString(),
    GOTRUE_SECURITY_REFRESH_TOKEN_ROTATION_ENABLED: 'true', GOTRUE_SECURITY_REFRESH_TOKEN_REUSE_INTERVAL: '10',
    GOTRUE_RATE_LIMIT_VERIFY: '1000', GOTRUE_RATE_LIMIT_TOKEN_REFRESH: '1000',
    GOTRUE_LOG_LEVEL: 'error', GOTRUE_TRACING_ENABLED: 'false', GOTRUE_METRICS_ENABLED: 'false',
  };
  const child = spawn(binary, [], { cwd: dirname(binary), env, stdio: ['ignore', 'pipe', 'pipe'] });
  let output = ''; let spawnError: Error | undefined;
  child.on('error', error => { spawnError = error; });
  for (const pipe of [child.stdout, child.stderr]) pipe.on('data', chunk => { output = (output + chunk.toString()).slice(-6000); });
  const url = `http://127.0.0.1:${port}`;
  const stop = async () => {
    if (child.exitCode !== null || child.signalCode !== null || spawnError) return;
    await new Promise<void>(ok => {
      const timer = setTimeout(() => child.kill('SIGKILL'), 5000);
      child.once('exit', () => { clearTimeout(timer); ok(); });
      child.kill('SIGTERM');
    });
  };
  try {
    for (let attempt = 0; attempt < 100; attempt++) {
      if (spawnError) throw spawnError;
      if (child.exitCode !== null || child.signalCode !== null) throw new Error(`GoTrue failed to start: ${output.replaceAll(authDatabaseURL, '[database]').replaceAll(databaseURL, '[database]').replaceAll(decodeURIComponent(db.password), '[redacted]')}`);
      try { if ((await fetch(url + '/health', { signal: AbortSignal.timeout(500) })).ok) return { url, codes, stop, child }; } catch {}
      await new Promise(ok => setTimeout(ok, 100));
    }
    throw new Error('GoTrue startup timed out.');
  } catch (error) { await stop(); throw error; }
}
