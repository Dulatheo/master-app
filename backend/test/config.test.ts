import 'dotenv/config';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { configuration, isLocalPeer } from '../src/config';
import { supportContacts } from '../src/support';

test('LAN testing requires an explicit development opt-in; production stays closed', () => {
  const saved = { ...process.env };
  try {
    process.env.NODE_ENV = 'development'; process.env.HOST = '127.0.0.1'; delete process.env.DEV_ALLOW_LAN;
    assert.equal(configuration().lan, false);
    process.env.HOST = '0.0.0.0'; assert.throws(configuration, /local-only/);
    process.env.DEV_ALLOW_LAN = 'true'; assert.equal(configuration().lan, true);
    process.env.NODE_ENV = 'production'; assert.throws(configuration, /local-only/);
    process.env.NODE_ENV = 'development'; process.env.ENABLE_TEST_AUTH = 'false'; assert.throws(configuration, /local-only/);
  } finally {
    for (const key of Object.keys(process.env)) if (!(key in saved)) delete process.env[key];
    Object.assign(process.env, saved);
  }
});
test('LAN mode accepts loopback, private and link-local peers in native and mapped forms', () => {
  for (const ip of [
    '127.0.0.1', '::1', '0:0:0:0:0:0:0:1', '::ffff:192.168.1.4',
    '192.168.50.2', '10.1.2.3', '172.16.0.2', '172.31.255.254',
    '169.254.39.137', '::ffff:169.254.39.137', '::ffff:a9fe:2789',
    'fe80::1', 'fe80::1%en8', 'febf::1', 'fc00::1', 'fd8b:d18e:a09e::2',
  ]) assert.equal(isLocalPeer(ip), true, ip);
  for (const ip of [
    '8.8.8.8', '::ffff:8.8.8.8', '::ffff:808:808', '172.15.0.1', '172.32.0.1',
    '192.169.0.1', '169.253.255.255', '169.255.0.1', '10.1.2.999',
    '192.168.1.4.evil.example', '', '2001:4860:4860::8888', 'fec0::1', 'fbff::1',
    'ff02::1', '0.0.0.0', '::',
  ]) assert.equal(isLocalPeer(ip), false, ip);
});

test('support contacts fall back to defaults and reject malformed settings', () => {
  const defaults = supportContacts({});
  assert.match(defaults.whatsapp, /^\+7\d{10}$/);
  assert.deepEqual(defaults.pages, { ru: 'https://jazu.me/ru/support/', kk: 'https://jazu.me/support/', en: 'https://jazu.me/en/support/' });
  const custom = supportContacts({ SUPPORT_WHATSAPP: '+77001234567', SUPPORT_EMAIL: 'help@example.com', SUPPORT_HOURS: '09:00–18:00 (GMT+5)', SUPPORT_SITE_ORIGIN: 'https://example.com' });
  assert.deepEqual(custom, { whatsapp: '+77001234567', email: 'help@example.com', hours: '09:00–18:00 (GMT+5)',
    pages: { ru: 'https://example.com/ru/support/', kk: 'https://example.com/support/', en: 'https://example.com/en/support/' } });
  assert.equal(supportContacts({ SUPPORT_EMAIL: '  ' }).email, defaults.email);
  assert.throws(() => supportContacts({ SUPPORT_WHATSAPP: '87001234567' }), /SUPPORT_WHATSAPP/);
  assert.throws(() => supportContacts({ SUPPORT_EMAIL: 'not-an-email' }), /SUPPORT_EMAIL/);
  assert.throws(() => supportContacts({ SUPPORT_SITE_ORIGIN: 'http://jazu.me' }), /SUPPORT_SITE_ORIGIN/);
  assert.throws(() => supportContacts({ SUPPORT_SITE_ORIGIN: 'https://jazu.me/help' }), /SUPPORT_SITE_ORIGIN/);
});
