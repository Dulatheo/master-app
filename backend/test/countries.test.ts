import 'dotenv/config';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { test } from 'node:test';
import { INestApplication } from '@nestjs/common';
import { DateTime } from 'luxon';
import { Pool } from 'pg';
import { createApp } from '../src/app';
import { configuration } from '../src/config';
import { countries, countryOf, timezoneAliases, timezoneFor } from '../src/countries';
import { Database } from '../src/database';
import { AuthGateway, AuthUser } from '../src/supabase-auth';

function withEnv(values: Record<string, string>, remove: string[] = []) {
  const saved = { ...process.env };
  Object.assign(process.env, values);
  for (const key of remove) delete process.env[key];
  return () => {
    for (const key of Object.keys(process.env)) if (!(key in saved)) delete process.env[key];
    Object.assign(process.env, saved);
  };
}

test('countries table: currency, zones, dial code and channels per country', () => {
  assert.deepEqual(Object.keys(countries).sort(), ['CA', 'KZ', 'US']);
  assert.deepEqual([countries.KZ.currency, countries.US.currency, countries.CA.currency], ['KZT', 'USD', 'CAD']);
  assert.deepEqual([countries.KZ.dialCode, countries.US.dialCode, countries.CA.dialCode], ['+7', '+1', '+1']);
  assert.deepEqual([countries.KZ.signIn, countries.US.signIn, countries.CA.signIn], ['phone-code', 'social', 'social']);
  assert.deepEqual([countries.KZ.reminderChannel, countries.US.reminderChannel, countries.CA.reminderChannel], ['whatsapp', 'sms', 'sms']);
  // Kazakhstan is unchanged: one zone for the whole country.
  assert.deepEqual(countries.KZ.timezones, ['Asia/Almaty']);
  assert.equal(countries.KZ.defaultTimezone, 'Asia/Almaty');
  for (const [code, rules] of Object.entries(countries)) {
    assert.ok(rules.timezones.includes(rules.defaultTimezone), `${code} default zone is allowed`);
    assert.equal(new Set(rules.timezones).size, rules.timezones.length, `${code} zones are unique`);
    for (const zone of rules.timezones) assert.ok(DateTime.now().setZone(zone).isValid, `${zone} is a valid IANA zone`);
  }
  for (const [alias, canonical] of Object.entries(timezoneAliases)) {
    assert.ok(DateTime.now().setZone(alias).isValid, `${alias} is a valid IANA zone`);
    assert.ok([...countries.US.timezones, ...countries.CA.timezones].includes(canonical), `${alias} maps to a listed zone`);
  }
  assert.ok(countries.US.timezones.includes('America/Los_Angeles') && countries.US.timezones.includes('Pacific/Honolulu'));
  assert.ok(countries.CA.timezones.includes('America/Vancouver') && countries.CA.timezones.includes('America/St_Johns'));
  assert.equal(countries.US.timezones.some(zone => countries.CA.timezones.includes(zone)), false);
  assert.equal(countryOf('US'), 'US');
  assert.equal(countryOf('XX'), 'KZ');
  assert.equal(countryOf(undefined), 'KZ');
});

test('time zone rule: the client zone if allowed, else the stored one if allowed, else the default', () => {
  assert.equal(timezoneFor('KZ', 'Asia/Almaty', undefined), 'Asia/Almaty');
  assert.equal(timezoneFor('KZ', 'America/Chicago', 'Asia/Almaty'), 'Asia/Almaty');
  assert.equal(timezoneFor('US', 'America/Chicago', 'America/Denver'), 'America/Chicago');
  assert.equal(timezoneFor('US', 'Asia/Almaty', 'America/Denver'), 'America/Denver');
  assert.equal(timezoneFor('US', 'America/Toronto', undefined), 'America/New_York');
  assert.equal(timezoneFor('US', 'Asia/Almaty', 'Asia/Almaty'), 'America/New_York');
  assert.equal(timezoneFor('CA', 'America/Vancouver', undefined), 'America/Vancouver');
  assert.equal(timezoneFor('CA', 'Not/AZone', undefined), 'America/Toronto');
  // tz database aliases a device may still report are stored under their canonical name.
  for (const [alias, canonical] of [['America/Indianapolis', 'America/Indiana/Indianapolis'], ['US/Pacific', 'America/Los_Angeles'],
    ['America/Louisville', 'America/Kentucky/Louisville'], ['US/Hawaii', 'Pacific/Honolulu']] as const) {
    assert.equal(timezoneFor('US', alias, undefined), canonical, alias);
    assert.equal(timezoneFor('CA', alias, undefined), 'America/Toronto', `${alias} is not Canadian`);
  }
  for (const [alias, canonical] of [['America/Yellowknife', 'America/Edmonton'], ['America/Montreal', 'America/Toronto'],
    ['America/Thunder_Bay', 'America/Toronto'], ['Canada/Pacific', 'America/Vancouver'], ['America/Pangnirtung', 'America/Iqaluit']] as const) {
    assert.equal(timezoneFor('CA', alias, undefined), canonical, alias);
    assert.equal(timezoneFor('US', alias, undefined), 'America/New_York', `${alias} is not American`);
  }
  assert.equal(timezoneFor('US', 'Asia/Almaty', 'US/Central'), 'America/Chicago', 'a stored alias is canonicalised too');
  assert.equal(timezoneFor('KZ', 'US/Pacific', undefined), 'Asia/Almaty');
});

test('test-only sign-in country is on locally and in staging fixed-code mode, never in production', () => {
  const staging = { APP_ENV: 'staging', NODE_ENV: 'production', HOST: '0.0.0.0', ENABLE_TEST_AUTH: 'false', DEV_ALLOW_LAN: 'false',
    STAGING_PHONE_ALLOWLIST: '+77000000001', PUBLIC_ORIGIN: 'https://masterapp-staging.example.com',
    AUTH_SECRET: 'test-staging-secret-with-more-than-32-characters',
    SUPABASE_AUTH_URL: 'https://wofsssommirmgsywnawc.supabase.co/auth/v1', SUPABASE_PUBLISHABLE_KEY: 'test-key',
    DATABASE_URL: 'postgresql://postgres.wofsssommirmgsywnawc:fake@aws-0-eu-central-1.pooler.supabase.com:5432/postgres' };
  let restore = withEnv({ ...staging, STAGING_AUTH_MODE: 'fixed-code' });
  try { assert.equal(configuration().testCountrySignIn, true); } finally { restore(); }
  restore = withEnv({ ...staging, STAGING_AUTH_MODE: 'supabase' });
  try { assert.equal(configuration().testCountrySignIn, false); } finally { restore(); }
  restore = withEnv(productionEnv, ['STAGING_AUTH_MODE', 'SUPABASE_PUBLISHABLE_KEY', 'RENDER_EXTERNAL_URL']);
  try { assert.equal(configuration().testCountrySignIn, false); } finally { restore(); }
  assert.equal(configuration().testCountrySignIn, true, 'local run');
});

const productionEnv = {
  APP_ENV: 'production', NODE_ENV: 'production', HOST: '0.0.0.0', ENABLE_TEST_AUTH: 'false', DEV_ALLOW_LAN: 'false', PORT: '3000',
  AUTH_SECRET: 'test-production-secret-with-more-than-32-characters', PRODUCTION_PHONE_ALLOWLIST: '+77000000001',
  SUPABASE_AUTH_URL: 'http://auth:9999', DATABASE_URL: 'postgresql://masterapp_api:fake-password@db:5432/masterapp',
  PUBLIC_ORIGIN: 'https://api.example.com',
};

test('production rejects the sign-in country before touching the database', async () => {
  const restore = withEnv(productionEnv, ['STAGING_AUTH_MODE', 'SUPABASE_PUBLISHABLE_KEY', 'RENDER_EXTERNAL_URL']);
  const queries: string[] = [];
  const database = { pool: { query: async (sql: string) => { queries.push(sql); return { rows: [] }; } },
    transaction: async (work: (client: unknown) => Promise<unknown>) => work({ query: async (sql: string) => { queries.push(sql); return { rows: [] }; } }) } as unknown as Database;
  const app = await createApp({ database, quiet: true });
  try {
    await app.listen(0, '127.0.0.1');
    const url = `${await app.getUrl()}/v1/auth/verify`;
    const verify = (body: unknown) => fetch(url, { method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://api.example.com', 'X-Forwarded-Proto': 'https' }, body: JSON.stringify(body) });
    const input = { challengeId: randomUUID(), code: '123456' };
    assert.equal((await verify({ ...input, country: 'US' })).status, 400);
    assert.equal((await verify({ ...input, country: 'KZ' })).status, 400);
    assert.equal(queries.length, 0);
    // Without the field the request goes on as before (an unknown challenge is a wrong code).
    assert.equal((await verify(input)).status, 401);
    assert.ok(queries.length > 0);
  } finally { await app.close(); restore(); }
});

test('country on masters: sign-in, profile saves and responses', async t => {
  const phones = ['+77000000011', '+15550000012', '+15550000013'];
  const restore = withEnv({ NODE_ENV: 'test', DEV_PHONE_ALLOWLIST: phones.join(',') });
  const schema = `test_country_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: configuration().databaseUrl });
  // A stand-in for GoTrue: any six-digit code signs in, and each phone keeps one user ID.
  const users = new Map<string, AuthUser>();
  const userFor = (phone: string) => { if (!users.has(phone)) users.set(phone, { id: randomUUID(), phone }); return users.get(phone)!; };
  const provider: AuthGateway = {
    health: async () => {}, requestCode: async () => {}, logout: async () => {},
    verify: async phone => ({ accessToken: `access:${phone}`, refreshToken: `refresh:${phone}`, expiresAt: Date.now() + 3_600_000, user: userFor(phone) }),
    refresh: async () => { throw new Error('not used'); },
    user: async token => userFor(token.slice('access:'.length)),
  };
  let app: INestApplication | undefined;
  let database: Database | undefined;
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await admin.connect();
    try {
      await setup.query(`SET search_path=${schema},public`);
      for (const name of (await readdir('migrations')).filter(n => n.endsWith('.sql')).sort()) await setup.query(await readFile(`migrations/${name}`, 'utf8'));
    } finally { setup.release(); }
    database = new Database({ options: `-c search_path=${schema},public` });
    app = await createApp({ database, auth: provider, quiet: true });
    await app.listen(0, '127.0.0.1');
    const base = `${await app.getUrl()}/v1`;
    const call = async (path: string, method = 'GET', body?: unknown, token?: string) => {
      const response = await fetch(base + path, { method, headers: { ...(body ? { 'Content-Type': 'application/json' } : {}),
        ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: body ? JSON.stringify(body) : undefined });
      return { status: response.status, body: await response.json() as any };
    };
    const login = async (phone: string, extra: Record<string, unknown> = {}) => {
      // Lets the same phone sign in again inside the 60 s resend cooldown.
      await database!.pool.query(`UPDATE auth_challenges SET created_at=now()-interval '2 minutes' WHERE phone=$1`, [phone]);
      const challenge = await call('/auth/request-code', 'POST', { phone });
      assert.equal(challenge.status, 200);
      return call('/auth/verify', 'POST', { challengeId: challenge.body.challengeId, code: '123456', ...extra });
    };
    const service = { id: randomUUID(), name: 'Manicure', minutes: 60, priceMinor: 700_000 };
    // What released iOS and Android apps send on every save.
    const oldProfile = { firstName: 'Test', lastName: 'Master', email: '', dateOfBirth: null, specialization: null, experienceIndex: null,
      city: 'City', region: '', address: '', apartment: '', floor: '', entrance: '', additionalInfo: '', timezone: 'Asia/Almaty', currency: 'KZT',
      services: [service], hours: { weekdays: [0, 1, 2, 3, 4, 5, 6], start: 600, end: 1200, breakStart: 840, breakEnd: 900 } };
    const stored = async (id: string) => (await database!.pool.query('SELECT country,profile FROM masters WHERE id=$1', [id])).rows[0];

    let kz: { token: string; id: string };
    await t.test('a master signed in without a country is in Kazakhstan; the old app payload saves as before', async () => {
      const login1 = await login(phones[0]!);
      assert.equal(login1.status, 200);
      assert.equal(login1.body.master.country, 'KZ');
      kz = { token: login1.body.token, id: login1.body.master.id };
      const saved = await call('/profile', 'PUT', oldProfile, kz.token);
      assert.equal(saved.status, 200);
      assert.equal(saved.body.country, 'KZ');
      assert.equal(saved.body.profile.timezone, 'Asia/Almaty');
      assert.equal(saved.body.profile.currency, 'KZT');
      const row = await stored(kz.id);
      assert.equal(row.country, 'KZ');
      assert.equal(row.profile.timezone, 'Asia/Almaty');
      assert.equal(row.profile.currency, 'KZT');
      // A Kazakhstan master cannot move to another zone or currency.
      const moved = await call('/profile', 'PUT', { ...oldProfile, timezone: 'America/Chicago', currency: 'USD' }, kz.token);
      assert.equal(moved.status, 200);
      assert.equal((await stored(kz.id)).profile.timezone, 'Asia/Almaty');
      assert.equal((await stored(kz.id)).profile.currency, 'KZT');
      assert.equal((await call('/home', 'GET', undefined, kz.token)).body.master.country, 'KZ');
    });

    let us: { token: string; id: string };
    await t.test('a test master created in the US gets USD and only US zones', async () => {
      const created = await login(phones[1]!, { country: 'US' });
      assert.equal(created.status, 200);
      assert.equal(created.body.master.country, 'US');
      us = { token: created.body.token, id: created.body.master.id };
      // Before any profile, the schedule runs in the country's default zone. 03:00 UTC on 1 January 2030 is
      // 31 December in New York but 1 January in Almaty, so the day lists tell the two zones apart.
      const breakId = randomUUID();
      await database!.pool.query("INSERT INTO calendar_events(id,master_id,kind,starts_at,ends_at) VALUES($1,$2,'break',$3,$4)",
        [breakId, us.id, '2030-01-01T03:00:00Z', '2030-01-01T03:30:00Z']);
      const ids = async (day: string) => (await call(`/days/${day}`, 'GET', undefined, us.token)).body.events.map((e: { id: string }) => e.id);
      assert.deepEqual(await ids('2029-12-31'), [breakId]);
      assert.deepEqual(await ids('2030-01-01'), []);
      await database!.pool.query('DELETE FROM calendar_events WHERE master_id=$1 AND id=$2', [us.id, breakId]);
      // An old app sends Asia/Almaty and KZT: the country's default zone and USD are stored instead.
      let saved = await call('/profile', 'PUT', oldProfile, us.token);
      assert.equal(saved.status, 200);
      assert.equal(saved.body.profile.currency, 'USD');
      assert.equal(saved.body.profile.timezone, 'America/New_York');
      // A US zone is accepted; a foreign or Canadian one keeps the stored zone.
      saved = await call('/profile', 'PUT', { ...oldProfile, timezone: 'America/Chicago' }, us.token);
      assert.equal(saved.body.profile.timezone, 'America/Chicago');
      for (const timezone of ['Asia/Almaty', 'Europe/London', 'America/Toronto', 'Not/AZone']) {
        saved = await call('/profile', 'PUT', { ...oldProfile, timezone, currency: 'CAD' }, us.token);
        assert.equal(saved.status, 200);
        assert.equal(saved.body.profile.timezone, 'America/Chicago', timezone);
        assert.equal(saved.body.profile.currency, 'USD');
      }
      const row = await stored(us.id);
      assert.equal(row.profile.timezone, 'America/Chicago');
      assert.equal(row.profile.currency, 'USD');
      // The address-change preview takes the old payload too.
      assert.equal((await call('/profile/preview', 'POST', oldProfile, us.token)).status, 201);
    });

    await t.test('responses carry the country', async () => {
      const home = await call('/home', 'GET', undefined, us.token);
      assert.equal(home.body.master.country, 'US');
      assert.equal(home.body.master.profile.currency, 'USD');
      const workspace = await call('/workspace', 'GET', undefined, us.token);
      assert.equal(workspace.body.master.country, 'US');
      await database!.pool.query('UPDATE booking_pages SET enabled=true WHERE master_id=$1', [us.id]);
      const page = await call(`/public/masters/${workspace.body.bookingPage.slug}`);
      assert.equal(page.status, 200);
      assert.equal(page.body.country, 'US');
      assert.equal(page.body.currency, 'USD');
      assert.equal(page.body.timezone, 'America/Chicago');
      assert.equal(page.body.minDay, DateTime.now().setZone('America/Chicago').toISODate());
      const kzPage = (await call('/workspace', 'GET', undefined, kz.token)).body.bookingPage.slug;
      const kzPublic = await call(`/public/masters/${kzPage}`);
      assert.equal(kzPublic.body.country, 'KZ');
      assert.equal(kzPublic.body.currency, 'KZT');
      assert.equal(kzPublic.body.timezone, 'Asia/Almaty');
    });

    await t.test('an existing master never changes country by signing in again', async () => {
      const again = await login(phones[1]!, { country: 'CA' });
      assert.equal(again.status, 200);
      assert.equal(again.body.master.id, us.id);
      assert.equal(again.body.master.country, 'US');
      const kzAgain = await login(phones[0]!, { country: 'US' });
      assert.equal(kzAgain.body.master.country, 'KZ');
      assert.equal((await stored(kz.id)).country, 'KZ');
    });

    await t.test('the country is validated, Canada works, and customers cannot send one', async () => {
      assert.equal((await login(phones[2]!, { country: 'GB' })).status, 400);
      const ca = await login(phones[2]!, { country: 'CA' });
      assert.equal(ca.status, 200);
      assert.equal(ca.body.master.country, 'CA');
      const saved = await call('/profile', 'PUT', { ...oldProfile, timezone: 'America/Vancouver' }, ca.body.token);
      assert.equal(saved.body.profile.currency, 'CAD');
      assert.equal(saved.body.profile.timezone, 'America/Vancouver');
      const alias = await call('/profile', 'PUT', { ...oldProfile, timezone: 'America/Yellowknife' }, ca.body.token);
      assert.equal(alias.body.profile.timezone, 'America/Edmonton');
      await assert.rejects(database!.pool.query("UPDATE masters SET country='GB' WHERE id=$1", [ca.body.master.id]), /masters_country_check/);
      const unknown = { challengeId: randomUUID(), code: '123456' };
      assert.equal((await call('/customer/auth/verify', 'POST', { ...unknown, country: 'US' })).status, 400);
      assert.equal((await call('/customer/auth/verify', 'POST', unknown)).status, 401);
    });
  } finally {
    if (app) await app.close();
    await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`);
    await admin.end();
    restore();
  }
});
