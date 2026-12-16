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
import { countries, roundMoney } from '../src/countries';
import { Database } from '../src/database';
import { bestDiscount, discountMinor } from '../src/discounts';
import { summarizeVisits } from '../src/reports';
import { AuthGateway, AuthUser } from '../src/supabase-auth';
import { grantPremium } from './premium';

test('money step: whole tenge in Kazakhstan, cents in the US and Canada', () => {
  assert.deepEqual([countries.KZ.moneyStep, countries.US.moneyStep, countries.CA.moneyStep], [100, 1, 1]);
  assert.equal(roundMoney('KZ', 123_450), 123_500);
  assert.equal(roundMoney('KZ', 123_449.9), 123_400);
  assert.equal(roundMoney('US', 1_234.5), 1_235);
  assert.equal(roundMoney('CA', 1_234.49), 1_234);
});

test('Kazakhstan rounding is exactly the old whole-tenge formulas', () => {
  // The expressions discounts.ts and reports.ts used before money steps, kept here as the reference.
  const oldPercent = (total: number, percent: number) => Math.round(total * percent / 100 / 100) * 100;
  const oldAverage = (income: number, count: number) => Math.round(income / count / 100) * 100;
  for (let total = 0; total <= 2_000_000; total += 50) {
    for (const percent of [1, 3, 7, 10, 15, 33, 50, 99, 100]) {
      assert.equal(discountMinor(total, { kind: 'percent', value: percent }, 'KZ'), total <= 0 ? 0 : Math.min(total, oldPercent(total, percent)));
    }
  }
  for (let income = 0; income <= 3_000_000; income += 37) {
    for (const count of [1, 2, 3, 7, 11]) {
      const visits = Array.from({ length: count }, (_, i) => ({ status: 'scheduled' as const, weekday: 0, hour: 10, netMinor: i === 0 ? income : 0, services: [] }));
      assert.equal(summarizeVisits(visits, 'KZ').visits.averageMinor, oldAverage(income, count));
    }
  }
});

test('US and Canadian percent discounts and averages round to the cent', () => {
  // 15% of $33.33 is 499.95 cents.
  assert.equal(discountMinor(3_333, { kind: 'percent', value: 15 }, 'US'), 500);
  assert.equal(discountMinor(3_333, { kind: 'percent', value: 15 }, 'KZ'), 500);
  assert.equal(discountMinor(3_301, { kind: 'percent', value: 10 }, 'CA'), 330);
  assert.equal(discountMinor(3_301, { kind: 'percent', value: 10 }, 'KZ'), 300);
  assert.equal(discountMinor(1_999, { kind: 'amount', value: 1_250 }, 'US'), 1_250);
  assert.deepEqual(bestDiscount(3_301, [{ kind: 'percent', value: 10, source: 'personal' }], 'US').off, 330);
  const visit = (netMinor: number) => ({ status: 'scheduled' as const, weekday: 0, hour: 10, netMinor, services: [] });
  assert.equal(summarizeVisits([visit(1_000), visit(1_001), visit(1_001)], 'US').visits.averageMinor, 1_001);
  assert.equal(summarizeVisits([visit(2_550), visit(2_501)], 'US').visits.averageMinor, 2_526); // 2 525.5
  assert.equal(summarizeVisits([visit(2_550), visit(2_501)], 'KZ').visits.averageMinor, 2_500);
});

test('amounts by currency through the API: Kazakhstan whole tenge, US cents', async t => {
  const phones = ['+77000000021', '+15550000022', '+77000000024'];
  const saved = { ...process.env };
  Object.assign(process.env, { NODE_ENV: 'test', DEV_PHONE_ALLOWLIST: phones.join(',') });
  const schema = `test_money_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: configuration().databaseUrl });
  const users = new Map<string, AuthUser>();
  const userFor = (phone: string) => { if (!users.has(phone)) users.set(phone, { id: randomUUID(), phone }); return users.get(phone)!; };
  const provider: AuthGateway = {
    health: async () => {}, requestCode: async () => {}, logout: async () => {},
    verify: async phone => ({ accessToken: `access:${phone}`, refreshToken: `refresh:${phone}`, expiresAt: Date.now() + 3_600_000, user: userFor(phone) }),
    refresh: async () => { throw new Error('not used'); },
    user: async token => userFor(token.slice('access:'.length)),
  };
  let app: INestApplication | undefined;
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await admin.connect();
    try {
      await setup.query(`SET search_path=${schema},public`);
      for (const name of (await readdir('migrations')).filter(n => n.endsWith('.sql')).sort()) await setup.query(await readFile(`migrations/${name}`, 'utf8'));
    } finally { setup.release(); }
    const database = new Database({ options: `-c search_path=${schema},public` });
    app = await createApp({ database, auth: provider, quiet: true });
    await app.listen(0, '127.0.0.1');
    const base = `${await app.getUrl()}/v1`;
    const call = async (path: string, method = 'GET', body?: unknown, token?: string) => {
      const response = await fetch(base + path, { method, headers: { ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}),
        ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: body !== undefined ? JSON.stringify(body) : undefined });
      return { status: response.status, body: await response.json() as any };
    };
    const login = async (phone: string, extra: Record<string, unknown> = {}) => {
      const challenge = await call('/auth/request-code', 'POST', { phone });
      assert.equal(challenge.status, 200);
      const verified = await call('/auth/verify', 'POST', { challengeId: challenge.body.challengeId, code: '123456', ...extra });
      assert.equal(verified.status, 200);
      return verified.body.token as string;
    };
    // $33.01 / 3 301 ₸ in minor units: the KZ master's price is not whole tenge, which services already allow.
    const service = { id: randomUUID(), name: 'Manicure', minutes: 60, priceMinor: 3_301 };
    const profile = { firstName: 'Test', lastName: 'Master', email: '', dateOfBirth: null, specialization: null, experienceIndex: null,
      city: 'City', region: '', address: '', apartment: '', floor: '', entrance: '', additionalInfo: '', timezone: 'Asia/Almaty', currency: 'KZT',
      services: [service], hours: { weekdays: [0, 1, 2, 3, 4, 5, 6], start: 600, end: 1200, breakStart: 840, breakEnd: 900 } };
    const masters = { KZ: await login(phones[0]!), US: await login(phones[1]!, { country: 'US' }) };
    await grantPremium(database);
    const zones: Record<string, string> = {};
    for (const [country, token] of Object.entries(masters)) {
      const response = await call('/profile', 'PUT', profile, token);
      assert.equal(response.status, 200);
      zones[country] = response.body.profile.timezone;
    }
    assert.deepEqual(zones, { KZ: 'Asia/Almaty', US: 'America/New_York' });
    // Each master gets their own client with this phone.
    const contact = { name: 'Client', phone: '+77000000023', note: '' };
    const clientIds = { KZ: randomUUID(), US: randomUUID() };
    const book = async (country: 'KZ' | 'US', hour: number, discount?: unknown) => {
      const [token, zone] = [masters[country], zones[country]!];
      const start = DateTime.now().setZone(zone).plus({ days: 2 }).set({ hour, minute: 0, second: 0, millisecond: 0 }).toISO();
      return call('/bookings', 'POST', { requestId: randomUUID(), client: { ...contact, id: clientIds[country] }, services: [service], starts: [start],
        note: '', remindClient: false, ...(discount ? { discount } : {}) }, token);
    };
    const event = async (token: string, id: string) => (await call('/workspace', 'GET', undefined, token)).body.events.find((e: any) => e.id === id);
    const expense = { amountMinor: 1_250, category: 'materials', spentOn: '2025-03-10', note: '', repeat: 'none' };
    const period = { startsOn: '2030-01-01', endsOn: '2030-01-31' };

    await t.test('a Kazakhstan master keeps whole tenge', async () => {
      const token = masters.KZ;
      assert.equal((await call('/expenses', 'POST', expense, token)).status, 400);
      assert.equal((await call('/expenses', 'POST', { ...expense, amountMinor: 50 }, token)).status, 400);
      assert.equal((await call('/expenses', 'POST', { ...expense, amountMinor: 1_200 }, token)).body.amountMinor, 1_200);
      assert.equal((await call('/promotions', 'POST', { name: 'x', kind: 'amount', value: 150, ...period }, token)).status, 400);
      assert.equal((await call('/promotions', 'POST', { name: 'x', kind: 'amount', value: 200, ...period }, token)).status, 201);
      assert.equal((await book('KZ', 10, { source: 'custom', kind: 'amount', value: 150 })).status, 400);
      // 10% of 3 301 is 330.1, so 300 in whole tenge.
      const created = await book('KZ', 11, { source: 'custom', kind: 'percent', value: 10 });
      assert.equal(created.status, 201);
      const id = created.body.ids[0];
      assert.equal((await event(token, id)).discount.amountMinor, 300);
      assert.equal((await call(`/clients/${clientIds.KZ}/discount`, 'PUT', { kind: 'amount', value: 150, note: '' }, token)).status, 400);
      assert.equal((await call(`/clients/${clientIds.KZ}/discount`, 'PUT', { kind: 'amount', value: 200, note: '' }, token)).status, 200);
      await database.pool.query(`UPDATE calendar_events SET starts_at=now()-interval '2 hours',ends_at=now()-interval '1 hour' WHERE id=$1`, [id]);
      assert.equal((await call(`/bookings/${id}/amount`, 'PUT', { amountMinor: 1_250 }, token)).status, 400);
      assert.equal((await call(`/bookings/${id}/amount`, 'PUT', { amountMinor: 1_200 }, token)).status, 200);
    });

    await t.test('a US master can use cents everywhere and rounds to the cent', async () => {
      const token = masters.US;
      const created = await call('/expenses', 'POST', expense, token);
      assert.equal(created.status, 201);
      assert.equal(created.body.amountMinor, 1_250);
      assert.equal((await call('/expenses?month=2025-03', 'GET', undefined, token)).body.totalMinor, 1_250);
      assert.equal((await call('/expenses', 'POST', { ...expense, amountMinor: 1 }, token)).status, 201);
      assert.equal((await call('/expenses', 'POST', { ...expense, amountMinor: 0 }, token)).status, 400);
      assert.equal((await call('/expenses', 'POST', { ...expense, amountMinor: 12.5 }, token)).status, 400);
      const promotion = await call('/promotions', 'POST', { name: 'x', kind: 'amount', value: 150, ...period }, token);
      assert.equal(promotion.status, 201);
      assert.equal(promotion.body.value, 150);
      assert.equal((await call(`/clients/${clientIds.US}/discount`, 'PUT', { kind: 'amount', value: 150, note: '' }, token)).status, 404); // No such client yet.
      // 10% of $33.01 is 330.1 cents: 330.
      const percent = await book('US', 10, { source: 'custom', kind: 'percent', value: 10 });
      assert.equal(percent.status, 201);
      assert.equal((await event(token, percent.body.ids[0])).discount.amountMinor, 330);
      const amount = await book('US', 11, { source: 'custom', kind: 'amount', value: 150 });
      assert.equal(amount.status, 201);
      assert.equal((await event(token, amount.body.ids[0])).discount.amountMinor, 150);
      const discount = await call(`/clients/${clientIds.US}/discount`, 'PUT', { kind: 'amount', value: 150, note: '' }, token);
      assert.equal(discount.status, 200);
      assert.deepEqual(discount.body.discount, { kind: 'amount', value: 150, note: '' });
      // A visit's final amount keeps its cents, and the report's average check is rounded to the cent.
      const ids = [percent.body.ids[0], amount.body.ids[0]];
      await database.pool.query(`UPDATE calendar_events SET starts_at=$2::timestamptz,ends_at=$2::timestamptz+interval '1 hour' WHERE id=$1`, [ids[0], '2025-03-10T15:00:00Z']);
      await database.pool.query(`UPDATE calendar_events SET starts_at=$2::timestamptz,ends_at=$2::timestamptz+interval '1 hour' WHERE id=$1`, [ids[1], '2025-03-11T15:00:00Z']);
      const final = await call(`/bookings/${ids[0]}/amount`, 'PUT', { amountMinor: 2_550 }, token);
      assert.equal(final.status, 200);
      assert.equal((await event(token, ids[0])).finalMinor, 2_550);
      // 2 550 and 3 301 − 150 = 3 151: income 5 701, average 2 850.5, so 2 851.
      const report = (await call('/reports/month?month=2025-03', 'GET', undefined, token)).body;
      assert.equal(report.incomeMinor, 5_701);
      assert.equal(report.visits.averageMinor, 2_851);
      assert.equal(report.expensesMinor, 1_251);
    });

    await t.test('the US booking page shows and books a percent discount rounded to the cent', async () => {
      const token = masters.US;
      const day = DateTime.now().setZone(zones.US!).plus({ days: 3 }).startOf('day');
      // 10% of $33.01 is 330.1 cents: 330 on the page; the whole-dollar figure, 300, is a stale price.
      assert.equal((await call('/promotions', 'POST', { name: 'Ten', kind: 'percent', value: 10, startsOn: day.toISODate(), endsOn: day.toISODate() }, token)).status, 201);
      const slug = (await call('/workspace', 'GET', undefined, token)).body.bookingPage.slug;
      await database.pool.query('UPDATE booking_pages SET enabled=true WHERE slug=$1', [slug]);
      const available = await call(`/public/masters/${slug}/availability?day=${day.toISODate()}&services=${service.id}`);
      assert.equal(available.status, 200);
      assert.equal(available.body.totalMinor, 3_301);
      assert.equal(available.body.discountMinor, 330);
      // A signed-in customer books with the price they were shown.
      const challenge = await call('/customer/auth/request-code', 'POST', { phone: phones[2] });
      assert.equal(challenge.status, 200);
      const verify = await fetch(`${base}/customer/auth/verify`, { method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ challengeId: challenge.body.challengeId, code: '123456' }) });
      assert.equal(verify.status, 200);
      const customer = { Cookie: verify.headers.get('set-cookie')!.split(';')[0]!, 'X-CSRF-Token': (await verify.json() as any).csrfToken };
      const order = (expectedDiscountMinor: number) => fetch(`${base}/customer/masters/${slug}/bookings`, { method: 'POST',
        headers: { 'Content-Type': 'application/json', ...customer }, body: JSON.stringify({ requestId: randomUUID(), serviceIds: [service.id],
          start: day.set({ hour: 12 }).toISO(), name: 'Customer', note: '', expectedTotalMinor: 3_301, expectedMinutes: 60, expectedDiscountMinor }) });
      assert.equal((await order(300)).status, 409);
      const created = await order(330);
      assert.equal(created.status, 201);
      const booking = await created.json() as any;
      assert.equal(booking.discountMinor, 330);
      assert.equal((await event(token, booking.id)).discount.amountMinor, 330);
    });

    await t.test('the database no longer requires whole units', async () => {
      const constraints = (await database.pool.query(`SELECT conname,pg_get_constraintdef(oid) AS def FROM pg_constraint
        WHERE connamespace=$1::regnamespace AND conname IN ('expenses_amount_minor_check','calendar_events_final_minor_check') ORDER BY conname`, [schema])).rows;
      assert.deepEqual(constraints.map(row => row.conname), ['calendar_events_final_minor_check', 'expenses_amount_minor_check']);
      for (const row of constraints) assert.doesNotMatch(row.def, /%/);
      // The bounds stay.
      assert.match(constraints[0].def, /final_minor >= 0/);
      assert.match(constraints[0].def, /final_minor <= 1000000000/);
      assert.match(constraints[1].def, /amount_minor > 0/);
      const [expenseId, eventId] = [randomUUID(), (await database.pool.query("SELECT id FROM calendar_events WHERE kind='booking' LIMIT 1")).rows[0].id];
      const master = (await database.pool.query('SELECT id FROM masters LIMIT 1')).rows[0].id;
      await assert.rejects(database.pool.query(`INSERT INTO expenses(master_id,id,amount_minor,category,spent_on) VALUES($1,$2,0,'other','2025-03-10')`, [master, expenseId]), /expenses_amount_minor_check/);
      await assert.rejects(database.pool.query('UPDATE calendar_events SET final_minor=-1 WHERE id=$1', [eventId]), /calendar_events_final_minor_check/);
      await assert.rejects(database.pool.query('UPDATE calendar_events SET final_minor=1000000001 WHERE id=$1', [eventId]), /calendar_events_final_minor_check/);
    });
  } finally {
    if (app) await app.close();
    await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`);
    await admin.end();
    for (const key of Object.keys(process.env)) if (!(key in saved)) delete process.env[key];
    Object.assign(process.env, saved);
  }
});
