import 'dotenv/config';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { configuration, isLocalPeer } from '../src/config';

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
