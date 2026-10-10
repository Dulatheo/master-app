import 'dotenv/config';
import { BlockList, isIP } from 'node:net';
import type { PoolConfig } from 'pg';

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
  const environment = process.env.APP_ENV ?? 'local';
  if (!['local', 'staging'].includes(environment)) throw new Error('APP_ENV must be local or staging. Production is not configured yet.');
  const staging = environment === 'staging';
  const authMode = process.env.STAGING_AUTH_MODE ?? 'supabase';
  if (!['supabase', 'fixed-code'].includes(authMode) || (authMode === 'fixed-code' && !staging)) {
    throw new Error('STAGING_AUTH_MODE=fixed-code is allowed only with APP_ENV=staging.');
  }
  const fixedTestAuth = staging && authMode === 'fixed-code';
  const lan = NODE_ENV === 'development' && DEV_ALLOW_LAN === 'true' && HOST === '0.0.0.0';
  if (staging) {
    if (NODE_ENV !== 'production' || HOST !== '0.0.0.0' || ENABLE_TEST_AUTH !== 'false' || DEV_ALLOW_LAN === 'true') {
      throw new Error('Staging requires NODE_ENV=production, HOST=0.0.0.0 and ENABLE_TEST_AUTH=false; local LAN mode must be disabled.');
    }
  } else if (!['development', 'test'].includes(NODE_ENV ?? '') || ENABLE_TEST_AUTH !== 'true' || (HOST !== '127.0.0.1' && !lan)) {
    throw new Error('Test authentication is local-only. Set NODE_ENV=development, HOST=127.0.0.1, ENABLE_TEST_AUTH=true. For device testing on a trusted Wi-Fi, use npm run start:lan. Production deployment is not configured yet.');
  }
  if (!DATABASE_URL || AUTH_SECRET.length < 32 || AUTH_SECRET.startsWith('replace-')) throw new Error(staging
    ? 'Set DATABASE_URL and a random AUTH_SECRET of at least 32 characters in server environment settings.'
    : 'Run npm run setup to create local credentials.');
  const phoneSetting = staging ? 'STAGING_PHONE_ALLOWLIST' : 'DEV_PHONE_ALLOWLIST';
  const phones = (process.env[phoneSetting] ?? '').split(',').map(phone => phone.trim()).filter(Boolean);
  if (!fixedTestAuth && (!phones.length || phones.some(phone => !/^\+[1-9]\d{6,14}$/.test(phone)))) throw new Error(`${phoneSetting} must contain explicit test numbers.`);
  const authURL = new URL(process.env.SUPABASE_AUTH_URL ?? 'http://127.0.0.1:9999');
  if (authURL.username || authURL.password || authURL.search || authURL.hash
      || (authURL.protocol !== 'https:' && !(authURL.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(authURL.hostname)))) {
    throw new Error('SUPABASE_AUTH_URL must be HTTPS or a loopback HTTP URL.');
  }
  const port = Number(process.env.PORT ?? 3000);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('PORT must be between 1 and 65535.');
  let publicOrigin: string | undefined;
  let databaseUrl = DATABASE_URL;
  const databaseOptions: PoolConfig = { connectionString: DATABASE_URL };
  if (staging) {
    // A universal code must never be usable against another hosted project's data.
    if (fixedTestAuth && authURL.hostname !== 'wofsssommirmgsywnawc.supabase.co') {
      throw new Error('Fixed-code auth is restricted to the MasterApp staging Supabase project.');
    }
    if (authURL.protocol !== 'https:' || !/^[a-z0-9]+\.supabase\.co$/.test(authURL.hostname)
        || authURL.port || authURL.pathname.replace(/\/$/, '') !== '/auth/v1' || !process.env.SUPABASE_PUBLISHABLE_KEY?.trim()) {
      throw new Error('Staging requires a hosted SUPABASE_AUTH_URL ending in /auth/v1 and SUPABASE_PUBLISHABLE_KEY.');
    }
    const origin = new URL(process.env.PUBLIC_ORIGIN ?? process.env.RENDER_EXTERNAL_URL ?? 'http://invalid');
    if (origin.protocol !== 'https:' || origin.username || origin.password || origin.pathname !== '/' || origin.search || origin.hash
        || origin.hostname === 'localhost' || isIP(origin.hostname.replace(/^\[|\]$/g, ''))) {
      throw new Error('PUBLIC_ORIGIN (or RENDER_EXTERNAL_URL) must be the public HTTPS origin without a path.');
    }
    publicOrigin = origin.origin;
    const database = new URL(DATABASE_URL);
    const project = authURL.hostname.split('.')[0];
    // Only the matching staging project's session pooler is supported initially.
    if (!['postgres:', 'postgresql:'].includes(database.protocol) || !database.hostname.endsWith('.pooler.supabase.com')
        || database.port !== '5432' || database.username !== `postgres.${project}` || database.pathname !== '/postgres' || !database.password) {
      throw new Error('Use the matching Supabase project Session pooler DATABASE_URL on port 5432.');
    }
    for (const [key, value] of database.searchParams) {
      if (key !== 'sslmode' || !['require', 'verify-full'].includes(value)) {
        throw new Error('DATABASE_URL supports only sslmode=require or verify-full; TLS verification is always enabled.');
      }
    }
    // pg connection-string SSL settings override its ssl object; remove them to enforce certificate validation.
    database.search = '';
    databaseUrl = database.toString();
    Object.assign(databaseOptions, { connectionString: databaseUrl,
      ssl: { rejectUnauthorized: true, ...(process.env.DATABASE_SSL_CA ? { ca: process.env.DATABASE_SSL_CA.replace(/\\n/g, '\n') } : {}) },
      options: '-c search_path=masterapp,extensions,public', connectionTimeoutMillis: 10_000,
    });
  }
  return { environment, staging, fixedTestAuth, publicOrigin, databaseUrl, databaseOptions, secret: AUTH_SECRET, phones, lan, host: HOST, port,
    authURL: authURL.toString().replace(/\/$/, ''), authKey: process.env.SUPABASE_PUBLISHABLE_KEY };
}
