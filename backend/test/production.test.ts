import assert from 'node:assert/strict';
import { createHmac, randomBytes, randomUUID } from 'node:crypto';
import { AddressInfo } from 'node:net';
import { test } from 'node:test';
import { configuration } from '../src/config';
import { createApp } from '../src/app';
import { AuthService } from '../src/auth';
import { Database } from '../src/database';
import { createSmsHookServer, smsHookConfig, verifySignature, whatsappMessage } from '../src/sms-hook';

function productionEnvironment() {
  const saved = { ...process.env };
  Object.assign(process.env, {
    APP_ENV: 'production', NODE_ENV: 'production', HOST: '0.0.0.0', ENABLE_TEST_AUTH: 'false', DEV_ALLOW_LAN: 'false', PORT: '3000',
    AUTH_SECRET: 'test-production-secret-with-more-than-32-characters',
    PRODUCTION_PHONE_ALLOWLIST: '+77000000001',
    SUPABASE_AUTH_URL: 'http://auth:9999',
    DATABASE_URL: 'postgresql://masterapp_api:fake-password@db:5432/masterapp',
    PUBLIC_ORIGIN: 'https://api.example.com',
  });
  for (const key of ['STAGING_AUTH_MODE', 'SUPABASE_PUBLISHABLE_KEY', 'RENDER_EXTERNAL_URL']) delete process.env[key];
  return () => {
    for (const key of Object.keys(process.env)) if (!(key in saved)) delete process.env[key];
    Object.assign(process.env, saved);
  };
}

test('production fails closed for test auth, public Auth over HTTP and unsafe settings', () => {
  const restore = productionEnvironment();
  try {
    const config = configuration();
    assert.equal(config.production, true);
    assert.equal(config.staging, false);
    assert.equal(config.hosted, true);
    assert.equal(config.fixedTestAuth, false);
    assert.equal(config.openSignIn, false);
    assert.deepEqual(config.phones, ['+77000000001']);
    assert.equal(config.publicOrigin, 'https://api.example.com');
    assert.equal(config.authURL, 'http://auth:9999');
    const invalid: Record<string, string[]> = {
      NODE_ENV: ['development', 'test'], HOST: ['127.0.0.1'], ENABLE_TEST_AUTH: ['true', ''], DEV_ALLOW_LAN: ['true'],
      STAGING_AUTH_MODE: ['fixed-code', 'typo'],
      AUTH_SECRET: ['', 'short', 'replace-with-a-random-secret-at-least-32-characters'],
      PRODUCTION_PHONE_ALLOWLIST: ['*', '77000000001', '+77000000001,abc'],
      SUPABASE_AUTH_URL: ['http://auth.example.com:9999', 'http://203.0.113.5:9999', 'http://user:pass@auth:9999', 'http://auth:9999?x=1'],
      PUBLIC_ORIGIN: ['', 'http://api.example.com', 'https://api.example.com/v1', 'https://localhost', 'https://203.0.113.5'],
      DATABASE_URL: ['postgresql://masterapp_api@db:5432/masterapp', 'postgresql://masterapp_api:pw@db.example.com:5432/masterapp',
        'postgresql://masterapp_api:pw@db:5432/', 'postgresql://masterapp_api:pw@db:5432/masterapp?sslmode=disable', 'mysql://u:p@db/masterapp'],
    };
    for (const [key, values] of Object.entries(invalid)) {
      const valid = process.env[key];
      for (const value of values) {
        process.env[key] = value;
        assert.throws(configuration, Error, `${key}=${value} should be rejected`);
      }
      if (valid === undefined) delete process.env[key]; else process.env[key] = valid;
    }
    // Fail closed: an empty or missing allowlist stops startup unless sign-in is opened explicitly.
    for (const value of [' ', '']) {
      process.env.PRODUCTION_PHONE_ALLOWLIST = value;
      assert.throws(configuration, /PRODUCTION_PHONE_ALLOWLIST must list/);
    }
    delete process.env.PRODUCTION_PHONE_ALLOWLIST;
    assert.throws(configuration, /PRODUCTION_PHONE_ALLOWLIST must list/);
    process.env.PRODUCTION_OPEN_SIGN_IN = 'yes';
    assert.throws(configuration, /true or false/);
    process.env.PRODUCTION_OPEN_SIGN_IN = 'true';
    assert.equal(configuration().openSignIn, true);
    process.env.PRODUCTION_PHONE_ALLOWLIST = '+77000000001';
    assert.throws(configuration, /not both/);
    process.env.PRODUCTION_OPEN_SIGN_IN = 'false';
    assert.equal(configuration().openSignIn, false);
    process.env.SUPABASE_AUTH_URL = 'https://auth.example.com';
    assert.equal(configuration().authURL, 'https://auth.example.com');
    // Render's assigned address is a staging-only fallback.
    delete process.env.PUBLIC_ORIGIN; process.env.RENDER_EXTERNAL_URL = 'https://assigned.onrender.com';
    assert.throws(configuration, /PUBLIC_ORIGIN/);
  } finally { restore(); }
});

test('production HTTP enforces the allowlist, fixed origin, secure cookies and nearest proxy IP', async () => {
  const restore = productionEnvironment();
  const database = { pool: { query: async () => ({ rows: [] }) } } as unknown as Database;
  const app = await createApp({ database, quiet: true });
  try {
    const auth = app.get(AuthService);
    await assert.rejects(auth.requestCode({ phone: '+77009999999' }, '203.0.113.1'), /список участников/);
    const ips: string[] = [];
    auth.health = async () => {};
    auth.requestCode = async (_body, ip) => { ips.push(ip); return { challengeId: randomUUID(), expiresAt: new Date(), retryAfterSeconds: 60 }; };
    auth.verifyCustomer = async () => ({ token: 'a'.repeat(43), expiresAt: new Date(Date.now() + 60_000), customer: { id: randomUUID(), phone: '+77000000001' } });
    await app.listen(0, '127.0.0.1');
    const base = await app.getUrl();
    const headers = { 'Content-Type': 'application/json', Origin: 'https://api.example.com', 'X-Forwarded-Proto': 'https', 'X-Forwarded-For': '198.51.100.99, 203.0.113.7' };
    const post = (path: string, extra: Record<string, string> = {}) => fetch(base + path, { method: 'POST', headers: { ...headers, ...extra }, body: '{}' });
    assert.equal((await (await fetch(base + '/v1/health')).json() as { environment: string }).environment, 'production');
    assert.equal((await fetch(base + '/book/example')).status, 200);
    assert.equal((await post('/v1/auth/request-code')).status, 200);
    assert.equal(ips[0], '203.0.113.7');
    assert.equal((await post('/v1/customer/auth/request-code', { Origin: 'https://evil.example' })).status, 403);
    const response = await post('/v1/customer/auth/verify');
    assert.equal(response.status, 200);
    assert.match(response.headers.get('set-cookie')!, /; Secure/);
  } finally { await app.close(); restore(); }
});

const secret = randomBytes(32);
const hookSecret = `v1,whsec_${secret.toString('base64')}`;
function signed(body: string, at = Math.floor(Date.now() / 1000), key = secret) {
  const id = randomUUID();
  const signature = createHmac('sha256', key).update(`${id}.${at}.${body}`).digest('base64');
  return { 'webhook-id': id, 'webhook-timestamp': String(at), 'webhook-signature': `v1,${signature}` };
}

test('send-sms hook config requires a whsec secret and WhatsApp settings', () => {
  const env = { SEND_SMS_HOOK_SECRETS: hookSecret, WHATSAPP_PHONE_NUMBER_ID: '123456789012345', WHATSAPP_ACCESS_TOKEN: 'EAAG' + 'x'.repeat(40),
    WHATSAPP_OTP_TEMPLATE: 'jazu_login_code', WHATSAPP_OTP_TEMPLATE_LANGUAGE: 'ru' };
  const config = smsHookConfig(env);
  assert.equal(config.secrets[0]!.equals(secret), true);
  assert.equal(config.port, 8081);
  for (const [key, value] of Object.entries({ SEND_SMS_HOOK_SECRETS: 'whsec_abc', WHATSAPP_PHONE_NUMBER_ID: '', WHATSAPP_ACCESS_TOKEN: 'short',
    WHATSAPP_OTP_TEMPLATE: 'Bad Name', WHATSAPP_OTP_TEMPLATE_LANGUAGE: 'russian', SEND_SMS_HOOK_PORT: '0' })) {
    assert.throws(() => smsHookConfig({ ...env, [key]: value }), Error, key);
  }
});

test('send-sms hook verifies Standard Webhooks signatures', () => {
  const body = '{"sms":{"phone":"77000000001","otp":"123456"}}';
  assert.equal(verifySignature([secret], signed(body), body), true);
  const other = randomBytes(32);
  assert.equal(verifySignature([other, secret], signed(body), body), true, 'rotated secrets');
  assert.equal(verifySignature([secret], signed(body), body + ' '), false, 'changed body');
  assert.equal(verifySignature([secret], signed(body, undefined, other), body), false, 'wrong key');
  assert.equal(verifySignature([secret], signed(body, Math.floor(Date.now() / 1000) - 600), body), false, 'stale timestamp');
  assert.equal(verifySignature([secret], { 'webhook-id': 'x', 'webhook-timestamp': '1' }, body), false, 'missing signature');
});

test('send-sms hook delivers the code once, and only for a signed, valid payload', async () => {
  const sent: [string, string][] = [];
  let fail = false;
  const server = createSmsHookServer([secret], async (phone, code) => { if (fail) throw new Error('upstream down'); sent.push([phone, code]); });
  await new Promise<void>(ok => server.listen(0, '127.0.0.1', ok));
  const url = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  const send = (body: string, headers: Record<string, string> = signed(body)) =>
    fetch(url + '/send-sms', { method: 'POST', headers: { 'Content-Type': 'application/json', ...headers }, body });
  const errors = console.error; console.error = () => {};
  try {
    const body = JSON.stringify({ metadata: { name: 'send-sms' }, user: { phone: '77000000001' }, sms: { phone: '77000000001', otp: '123456' } });
    assert.equal((await send(body)).status, 204);
    assert.deepEqual(sent, [['77000000001', '123456']]);
    assert.equal((await send(body, { ...signed(body), 'webhook-signature': 'v1,AAAA' })).status, 401);
    const bad = JSON.stringify({ sms: { phone: '77000000001', otp: '12345' } });
    assert.equal((await send(bad)).status, 400);
    assert.equal((await send('x'.repeat(70_000))).status, 413);
    fail = true;
    assert.equal((await send(body)).status, 503);
    assert.equal((await fetch(url + '/health')).status, 204);
    assert.equal(sent.length, 1);
  } finally { console.error = errors; await new Promise(ok => server.close(ok)); }
});

test('WhatsApp authentication template carries the code in body and copy button', () => {
  const message = whatsappMessage('jazu_login_code', 'ru', '+77000000001', '654321');
  assert.equal(message.to, '77000000001');
  assert.deepEqual(message.template.components.map(c => c.parameters[0]!.text), ['654321', '654321']);
});
