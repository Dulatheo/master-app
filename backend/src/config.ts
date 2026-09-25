import 'dotenv/config';
import { BlockList, isIP } from 'node:net';

// BlockList performs subnet matching, including IPv4-mapped IPv6 addresses.
const localPeers = new BlockList();
for (const [network, prefix] of [
  ['127.0.0.0', 8], ['10.0.0.0', 8], ['172.16.0.0', 12],
  ['192.168.0.0', 16], ['169.254.0.0', 16],
] as const) localPeers.addSubnet(network, prefix, 'ipv4');
localPeers.addAddress('::1', 'ipv6');
localPeers.addSubnet('fe80::', 10, 'ipv6');
localPeers.addSubnet('fc00::', 7, 'ipv6');

export function isPrivateIPv4(address: string): boolean {
  if (isIP(address) !== 4) return false;
  const [a, b] = address.split('.').map(Number);
  return a === 10 || (a === 172 && b! >= 16 && b! <= 31) || (a === 192 && b === 168);
}
export function isLocalPeer(address: string): boolean {
  const family = isIP(address);
  return family !== 0 && localPeers.check(address, family === 6 ? 'ipv6' : 'ipv4');
}

export function configuration() {
  const { NODE_ENV, HOST = '127.0.0.1', DATABASE_URL, AUTH_SECRET = '', ENABLE_TEST_AUTH, DEV_ALLOW_LAN } = process.env;
  const lan = NODE_ENV === 'development' && DEV_ALLOW_LAN === 'true' && HOST === '0.0.0.0';
  if (!['development', 'test'].includes(NODE_ENV ?? '') || ENABLE_TEST_AUTH !== 'true' || (HOST !== '127.0.0.1' && !lan)) {
    throw new Error('Test authentication is local-only. Set NODE_ENV=development, HOST=127.0.0.1, ENABLE_TEST_AUTH=true. For device testing on a trusted Wi-Fi, use npm run start:lan. Production deployment is not configured yet.');
  }
  if (!DATABASE_URL || AUTH_SECRET.length < 32 || AUTH_SECRET.startsWith('replace-')) throw new Error('Run npm run setup to create local credentials.');
  const phones = (process.env.DEV_PHONE_ALLOWLIST ?? '').split(',').filter(Boolean);
  if (!phones.length || phones.some(phone => !/^\+[1-9]\d{6,14}$/.test(phone))) throw new Error('DEV_PHONE_ALLOWLIST must contain explicit test numbers.');
  const authURL = new URL(process.env.SUPABASE_AUTH_URL ?? 'http://127.0.0.1:9999');
  if (authURL.username || authURL.password || authURL.search || authURL.hash
      || (authURL.protocol !== 'https:' && !(authURL.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(authURL.hostname)))) {
    throw new Error('SUPABASE_AUTH_URL must be HTTPS or a loopback HTTP URL.');
  }
  return { databaseUrl: DATABASE_URL, secret: AUTH_SECRET, phones, lan, host: HOST, port: Number(process.env.PORT ?? 3000),
    authURL: authURL.toString().replace(/\/$/, ''), authKey: process.env.SUPABASE_PUBLISHABLE_KEY };
}
