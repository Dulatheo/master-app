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
import { Database } from '../src/database';
import { testGoTrue } from './gotrue';
import { grantPremium } from './premium';

test('Jazu Premium: Free limits and the plan, against an isolated PostgreSQL schema', async t => {
  process.env.NODE_ENV = 'test';
  const schema = `test_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: configuration().databaseUrl });
  let app: INestApplication | undefined;
  let db: Database;
  let base: string;
  const gotrue = await testGoTrue();
  async function call(path: string, method = 'GET', body?: unknown, token?: string) {
    const response = await fetch(base + path, { method, headers: { ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}),
      ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: body !== undefined ? JSON.stringify(body) : undefined });
    return { status: response.status, body: await response.json() as any };
  }
  async function login(phone: string) {
    const request = await call('/auth/request-code', 'POST', { phone });
    assert.equal(request.status, 200);
    const verified = await call('/auth/verify', 'POST', { challengeId: request.body.challengeId, code: gotrue.codes.get(phone) });
    assert.equal(verified.status, 200);
    return verified.body.token as string;
  }
  const premiumRequired = (response: { status: number; body: any }) => {
    assert.equal(response.status, 403, JSON.stringify(response.body));
    assert.equal(response.body.key, 'premium.required');
  };
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await admin.connect();
    try {
      await setup.query(`SET search_path=${schema},public`);
      for (const file of (await readdir('migrations')).filter(f => f.endsWith('.sql')).sort()) await setup.query(await readFile(`migrations/${file}`, 'utf8'));
    } finally { setup.release(); }
    db = new Database({ options: `-c search_path=${schema},public` });
    app = await createApp({ database: db, quiet: true, pushTransports: [], reminderSender: null });
    await app.listen(0, '127.0.0.1'); base = `${await app.getUrl()}/v1`;

    const token = await login('+77000000001');
    const masterId = (await db.pool.query("SELECT id FROM masters WHERE phone='+77000000001'")).rows[0].id as string;
    const service = { id: randomUUID(), name: 'Маникюр', minutes: 60, priceMinor: 700000 };
    const place = (name: string) => ({ id: randomUUID(), name, city: 'Алматы', region: '', address: `Адрес ${name}`, apartment: '', floor: '', entrance: '', additionalInfo: '' });
    const main = place('А');
    const profile = { firstName: 'Дана', lastName: 'Тест', email: 'private@example.com', dateOfBirth: '1990-01-01', specialization: 'Маникюр', experienceIndex: 1,
      city: 'Алматы', region: '', address: 'Абая 10', apartment: '', floor: '', entrance: '', additionalInfo: '', timezone: 'Asia/Almaty', currency: 'KZT', services: [service],
      hours: { weekdays: [0,1,2,3,4,5,6], start: 480, end: 1320, breakStart: 840, breakEnd: 840 },
      workplaces: [main], defaultWorkplaceId: main.id,
      workIntervals: [0,1,2,3,4,5,6].map(weekday => ({ id: randomUUID(), weekday, date: null, start: 480, end: 1320, workplaceId: main.id })) };
    assert.equal((await call('/profile', 'PUT', profile, token)).status, 200);
    const slug = (await call('/workspace', 'GET', undefined, token)).body.bookingPage.slug;
    const client = { id: randomUUID(), name: 'Айгерим', phone: '+77000000050', note: '' };
    const today = DateTime.now().setZone('Asia/Almaty');
    const period = { startsOn: today.toISODate(), endsOn: today.plus({ days: 10 }).toISODate() };
    const promotion = { name: 'Осень', kind: 'percent', value: 10, ...period };
    const booking = (hour: number, discount?: object) => ({ requestId: randomUUID(), client, services: [service],
      starts: [today.plus({ days: 2 }).set({ hour, minute: 0, second: 0, millisecond: 0 }).toISO()], note: '', remindClient: false, ...(discount ? { discount } : {}) });

    await t.test('a new master is on Free', async () => {
      const free = { tier: 'free', startedAt: null, expiresAt: null, autoRenew: false, store: null, productId: null, reminders: { used: 0, limit: 150 } };
      assert.deepEqual((await call('/workspace', 'GET', undefined, token)).body.plan, free);
      assert.deepEqual((await call('/subscription', 'GET', undefined, token)).body, free);
      assert.equal((await call('/subscription')).status, 401);
    });

    await t.test('Free refuses Premium features with premium.required and keeps the free ones', async () => {
      premiumRequired(await call('/promotions', 'POST', promotion, token));
      premiumRequired(await call('/client-groups', 'PUT', { newDays: 30, regularVisits: 3, regularDays: 90, lapsedDays: 60 }, token));
      const plain = await call('/bookings', 'POST', booking(10), token); assert.equal(plain.status, 201, JSON.stringify(plain.body));
      premiumRequired(await call(`/clients/${client.id}/discount`, 'PUT', { kind: 'percent', value: 10, note: '' }, token));
      assert.equal((await call(`/clients/${client.id}/discount`, 'DELETE', undefined, token)).status, 200);
      premiumRequired(await call('/bookings', 'POST', booking(12, { source: 'personal' }), token));
      // A one-off discount is free.
      const custom = await call('/bookings', 'POST', booking(14, { source: 'custom', kind: 'percent', value: 5 }), token); assert.equal(custom.status, 201, JSON.stringify(custom.body));
      // One workplace is free; a second one is Premium.
      premiumRequired(await call('/profile', 'PUT', { ...profile, workplaces: [main, place('Б')] }, token));
      assert.equal((await call('/profile', 'PUT', { ...profile, workplaces: [{ ...main, name: 'Студия' }] }, token)).status, 200);
      assert.equal((await call('/expenses?month=' + today.toFormat('yyyy-MM'), 'GET', undefined, token)).status, 200);
    });

    await t.test('Free sees only the month\'s headline numbers in the report', async () => {
      const keys = ['expensesMinor', 'incomeMinor', 'locked', 'month', 'previousIncomeMinor', 'profitMinor', 'today'];
      const report = await call('/reports/month', 'GET', undefined, token);
      assert.equal(report.status, 200);
      assert.deepEqual(Object.keys(report.body).sort(), keys);
      assert.equal(report.body.locked, true);
      assert.equal(report.body.month, today.toFormat('yyyy-MM'));
      assert.equal(report.body.profitMinor, report.body.incomeMinor - report.body.expensesMinor);
      const earlier = await call(`/reports/month?month=${today.minus({ months: 1 }).toFormat('yyyy-MM')}`, 'GET', undefined, token);
      assert.equal(earlier.status, 200);
      assert.deepEqual(Object.keys(earlier.body).sort(), keys);
    });

    await t.test('a Free page shows the Jazu branding and gives no discounts', async () => {
      const page = await call(`/public/masters/${slug}`);
      assert.equal(page.body.branding, true);
      assert.deepEqual(page.body.promotions, []);
    });

    await t.test('the store\'s free month is a trial: Premium opens, and closes when it ends', async () => {
      await db.pool.query(`INSERT INTO subscriptions(master_id,store,product_id,store_subscription_id,in_trial,expires_at)
        VALUES($1,'google','premium','token-1',true,now()+interval '30 days')`, [masterId]);
      const plan = (await call('/subscription', 'GET', undefined, token)).body;
      assert.equal(plan.tier, 'trial');
      assert.equal(plan.store, 'google');
      assert.equal(plan.autoRenew, true);
      const created = await call('/promotions', 'POST', promotion, token);
      assert.equal(created.status, 201);
      assert.equal((await call('/profile', 'PUT', { ...profile, workplaces: [main, place('Б')] }, token)).status, 200);
      assert.equal((await call(`/clients/${client.id}/discount`, 'PUT', { kind: 'percent', value: 10, note: '' }, token)).status, 200);
      const page = (await call(`/public/masters/${slug}`)).body;
      assert.equal(page.branding, false);
      assert.equal(page.promotions.length, 1);
      assert.equal((await call('/reports/month', 'GET', undefined, token)).body.locked, false);

      // The trial ran out without a charge: back to Free (`expired`), with the data kept.
      await db.pool.query("UPDATE subscriptions SET expires_at=now()-interval '1 second' WHERE master_id=$1", [masterId]);
      const ended = (await call('/subscription', 'GET', undefined, token)).body;
      assert.equal(ended.tier, 'expired');
      assert.equal(ended.autoRenew, false);
      assert.equal((await call('/reports/month', 'GET', undefined, token)).body.locked, true);
      assert.equal((await call('/promotions', 'GET', undefined, token)).body.items.length, 1);
      premiumRequired(await call(`/promotions/${created.body.id}`, 'PUT', promotion, token));
      assert.equal((await call(`/promotions/${created.body.id}/stop`, 'PUT', undefined, token)).status, 200);
      // The two workplaces stay and can be edited, but not a third one.
      const two = (await call('/workspace', 'GET', undefined, token)).body.master.profile.workplaces;
      assert.equal(two.length, 2);
      assert.equal((await call('/profile', 'PUT', { ...profile, workplaces: two }, token)).status, 200);
      premiumRequired(await call('/profile', 'PUT', { ...profile, workplaces: [...two, place('В')] }, token));
      const page2 = (await call(`/public/masters/${slug}`)).body;
      assert.equal(page2.branding, true);
      assert.equal(page2.personalDiscount, null);
    });

    await t.test('paid Premium, and a refund ends it at once', async () => {
      await grantPremium(db);
      await db.pool.query('UPDATE subscriptions SET in_trial=false WHERE master_id=$1', [masterId]);
      assert.equal((await call('/subscription', 'GET', undefined, token)).body.tier, 'premium');
      await db.pool.query('UPDATE subscriptions SET revoked_at=now() WHERE master_id=$1', [masterId]);
      assert.equal((await call('/subscription', 'GET', undefined, token)).body.tier, 'expired');
      premiumRequired(await call('/promotions', 'POST', promotion, token));
      // Another master's running subscription never makes this one's plan look active.
      await login('+77000000003');
      await grantPremium(db, ['+77000000003']);
      assert.equal((await call('/subscription', 'GET', undefined, token)).body.tier, 'expired');
      assert.equal((await call('/workspace', 'GET', undefined, token)).body.plan.tier, 'expired');
    });

    await t.test('one store purchase belongs to one master', async () => {
      const other = await login('+77000000002');
      assert.ok(other);
      await assert.rejects(db.pool.query(`INSERT INTO subscriptions(master_id,store,product_id,store_subscription_id,expires_at)
        SELECT m.id,s.store,s.product_id,s.store_subscription_id,now()+interval '1 month'
        FROM masters m, subscriptions s WHERE m.phone='+77000000002' AND s.master_id=$1`, [masterId]), /duplicate key/);
    });
  } finally { if (app) await app.close(); await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`); await admin.end(); await gotrue.close(); }
});
