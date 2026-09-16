import 'dotenv/config';

export function configuration() {
  const { NODE_ENV, HOST = '127.0.0.1', DATABASE_URL, AUTH_SECRET = '', AUTH_DELIVERY, ENABLE_TEST_AUTH } = process.env;
  if (!['development', 'test'].includes(NODE_ENV ?? '') || AUTH_DELIVERY !== 'console' || ENABLE_TEST_AUTH !== 'true' || HOST !== '127.0.0.1') {
    throw new Error('Console authentication is local-only. Set NODE_ENV=development, HOST=127.0.0.1, AUTH_DELIVERY=console, ENABLE_TEST_AUTH=true. Production delivery is not implemented yet.');
  }
  if (!DATABASE_URL || AUTH_SECRET.length < 32 || AUTH_SECRET.startsWith('replace-')) throw new Error('Run npm run setup to create local credentials.');
  const phones = (process.env.DEV_PHONE_ALLOWLIST ?? '').split(',').filter(Boolean);
  if (!phones.length || phones.some(phone => !/^\+[1-9]\d{6,14}$/.test(phone))) throw new Error('DEV_PHONE_ALLOWLIST must contain explicit test numbers.');
  return { databaseUrl: DATABASE_URL, secret: AUTH_SECRET, phones, host: HOST, port: Number(process.env.PORT ?? 3000) };
}
