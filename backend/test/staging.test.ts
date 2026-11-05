import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { test } from 'node:test';
import { configuration } from '../src/config';
import { createApp } from '../src/app';
import { AuthService } from '../src/auth';
import { Database } from '../src/database';

function stagingEnvironment() {
  const saved = { ...process.env };
  Object.assign(process.env, {
    APP_ENV: 'staging', NODE_ENV: 'production', HOST: '0.0.0.0', ENABLE_TEST_AUTH: 'false', DEV_ALLOW_LAN: 'false', PORT: '3000',
    STAGING_AUTH_MODE: 'supabase',
    AUTH_SECRET: 'test-staging-secret-with-more-than-32-characters',
    STAGING_PHONE_ALLOWLIST: '+77000000001, +77000000002',
    SUPABASE_AUTH_URL: 'https://exampleproject.supabase.co/auth/v1', SUPABASE_PUBLISHABLE_KEY: 'test-publishable-key',
    DATABASE_URL: 'postgresql://postgres.exampleproject:fake-password@aws-0-eu-central-1.pooler.supabase.com:5432/postgres?sslmode=require',
    PUBLIC_ORIGIN: 'https://masterapp-staging.example.com',
  });
  delete process.env.DATABASE_SSL_CA;
  return () => {
    for (const key of Object.keys(process.env)) if (!(key in saved)) delete process.env[key];
    Object.assign(process.env, saved);
  };
}

test('staging fails closed for local Auth, missing secrets and unsafe database settings', () => {
  const restore = stagingEnvironment();
  try {
    const config = configuration();
    assert.equal(config.staging, true);
    assert.equal(config.lan, false);
    assert.deepEqual(config.phones, ['+77000000001', '+77000000002']);
    assert.deepEqual(config.databaseOptions.ssl, { rejectUnauthorized: true });
    assert.equal(config.databaseOptions.options, '-c search_path=masterapp,extensions,public');
    assert.equal(new URL(config.databaseUrl).search, '');
    const invalid: Record<string, string[]> = {
      APP_ENV: ['production', 'typo'], NODE_ENV: ['development'], HOST: ['127.0.0.1'], ENABLE_TEST_AUTH: ['true'], DEV_ALLOW_LAN: ['true'],
      AUTH_SECRET: ['', 'replace-with-a-random-secret-at-least-32-characters'], STAGING_PHONE_ALLOWLIST: ['', '*', '77000000001'],
      SUPABASE_PUBLISHABLE_KEY: [''],
      SUPABASE_AUTH_URL: ['http://127.0.0.1:9999', 'https://exampleproject.supabase.co', 'https://exampleproject.supabase.co/auth/v1?test=1'],
      PUBLIC_ORIGIN: ['http://example.com', 'https://example.com/book', 'https://user:password@example.com', 'https://localhost'],
      PORT: ['NaN', '0', '65536'],
      DATABASE_URL: [
        'postgresql://postgres.other:password@aws-0-eu-central-1.pooler.supabase.com:5432/postgres',
        config.databaseUrl.replace(':5432/', ':6543/'), config.databaseUrl + '?sslmode=disable',
        config.databaseUrl + '?sslrejectunauthorized=false', config.databaseUrl + '?options=-c%20search_path=public',
      ],
    };
    for (const [key, values] of Object.entries(invalid)) {
      const valid = process.env[key];
      for (const value of values) {
        process.env[key] = value;
        assert.throws(configuration, Error, `${key} should be rejected`);
      }
      process.env[key] = valid;
    }
    delete process.env.PUBLIC_ORIGIN;
    process.env.RENDER_EXTERNAL_URL = 'https://assigned-by-render.onrender.com';
    assert.equal(configuration().publicOrigin, process.env.RENDER_EXTERNAL_URL);
  } finally { restore(); }
});

test('fixed-code auth requires explicit staging mode and the dedicated staging database', () => {
  const restore = stagingEnvironment();
  try {
    process.env.STAGING_AUTH_MODE = 'fixed-code';
    assert.throws(configuration, /restricted/);
    process.env.SUPABASE_AUTH_URL = 'https://wofsssommirmgsywnawc.supabase.co/auth/v1';
    process.env.DATABASE_URL = process.env.DATABASE_URL!.replace('postgres.exampleproject', 'postgres.wofsssommirmgsywnawc');
    delete process.env.STAGING_PHONE_ALLOWLIST;
    assert.equal(configuration().fixedTestAuth, true);
    process.env.APP_ENV = 'local';
    assert.throws(configuration, /only with APP_ENV=staging/);
    process.env.APP_ENV = 'production';
    assert.throws(configuration, /only with APP_ENV=staging/);
    process.env.APP_ENV = 'staging';
    process.env.PRODUCTION_OPEN_SIGN_IN = 'true';
    assert.throws(configuration, /only with APP_ENV=production/);
    delete process.env.PRODUCTION_OPEN_SIGN_IN;
    process.env.STAGING_AUTH_MODE = 'typo';
    assert.throws(configuration, /STAGING_AUTH_MODE/);
  } finally { restore(); }
});

test('staging HTTP serves booking assets, uses fixed browser origin, secure cookies and nearest proxy IP', async () => {
  const restore = stagingEnvironment();
  const database = { pool: { query: async () => ({ rows: [] }) } } as unknown as Database;
  const app = await createApp({ database, quiet: true });
  try {
    const auth = app.get(AuthService);
    // Before replacing the endpoint dependencies, ensure unlisted phones never reach Auth or PostgreSQL.
    await assert.rejects(auth.requestCode({ phone: '+77009999999' }, '203.0.113.1'), /список участников/);
    const ips: string[] = [];
    auth.health = async () => {};
    auth.requestCode = async (_body, ip) => {
      ips.push(ip);
      return { challengeId: randomUUID(), expiresAt: new Date(), retryAfterSeconds: 60 };
    };
    auth.verifyCustomer = async () => ({
      token: 'a'.repeat(43), expiresAt: new Date(Date.now() + 60_000), customer: { id: randomUUID(), phone: '+77000000001' },
    });
    await app.listen(0, '127.0.0.1');
    const base = await app.getUrl();
    const headers = { 'Content-Type': 'application/json', Origin: configuration().publicOrigin!, 'X-Forwarded-Proto': 'https',
      'X-Forwarded-For': '198.51.100.99, 203.0.113.7' };
    const post = (path: string, extra: Record<string, string> = {}) => fetch(base + path, { method: 'POST', headers: { ...headers, ...extra }, body: '{}' });
    const health = await fetch(base + '/v1/health');
    assert.equal((await health.json() as { environment: string }).environment, 'staging');
    assert.equal((await fetch(base + '/book/example')).status, 200);
    assert.equal((await fetch(base + '/booking-assets/booking.js')).status, 200);
    assert.equal((await post('/v1/auth/request-code')).status, 200);
    assert.equal(ips[0], '203.0.113.7'); // Ignore attacker-controlled leftmost XFF.
    assert.equal((await post('/v1/customer/auth/request-code')).status, 200);
    assert.equal((await post('/v1/customer/auth/request-code', { Origin: 'https://evil.example', 'X-Forwarded-Host': 'evil.example' })).status, 403);
    assert.equal((await post('/v1/customer/auth/request-code', { 'Sec-Fetch-Site': 'cross-site' })).status, 403);
    const response = await post('/v1/customer/auth/verify');
    assert.equal(response.status, 200);
    assert.match(response.headers.get('set-cookie')!, /; Secure/);
    assert.match(response.headers.get('set-cookie')!, /; HttpOnly/);
    assert.match(response.headers.get('set-cookie')!, /SameSite=Lax/);
  } finally { await app.close(); restore(); }
});
