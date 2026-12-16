import 'dotenv/config';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { test } from 'node:test';
import { INestApplication } from '@nestjs/common';
import { DateTime } from 'luxon';
import { Pool } from 'pg';
import sharp from 'sharp';
import { createApp } from '../src/app';
import { digest } from '../src/auth';
import { configuration } from '../src/config';
import { Database } from '../src/database';
import { testGoTrue } from './gotrue';
import { grantPremium } from './premium';

test('Customer web booking against an isolated PostgreSQL schema', async t => {
  process.env.NODE_ENV = 'test';
  const schema = `test_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: configuration().databaseUrl });
  let app: INestApplication | undefined;
  let db: Database;
  let base: string;
  const gotrue = await testGoTrue();
  const codes = gotrue.codes;
  type Identity = { cookie?: string; csrf?: string; token?: string };
  async function call(path: string, method = 'GET', body?: unknown, identity: Identity = {}, extra: Record<string, string> = {}) {
    const response = await fetch(base + path, { method, headers: { ...(body ? { 'Content-Type': 'application/json' } : {}),
      ...(identity.token ? { Authorization: `Bearer ${identity.token}` } : {}), ...(identity.cookie ? { Cookie: identity.cookie } : {}),
      ...(identity.csrf ? { 'X-CSRF-Token': identity.csrf } : {}), ...extra }, body: body ? JSON.stringify(body) : undefined });
    return { status: response.status, body: await response.json() as any, cookie: response.headers.get('set-cookie') };
  }
  async function login(phone: string, customer = false) {
    const prefix = customer ? '/customer' : '';
    const request = await call(`${prefix}/auth/request-code`, 'POST', { phone });
    assert.equal(request.status, 200);
    const verification = { challengeId: request.body.challengeId, code: codes.get(phone) };
    // A challenge can never be exchanged for the other account type.
    assert.equal((await call(`${customer ? '' : '/customer'}/auth/verify`, 'POST', verification)).status, 401);
    const result = await call(`${prefix}/auth/verify`, 'POST', verification);
    assert.equal(result.status, 200);
    return { ...result, identity: { token: result.body.token, cookie: result.cookie?.split(';')[0], csrf: result.body.csrfToken } as Identity };
  }
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await admin.connect();
    try {
      await setup.query(`SET search_path=${schema},public`);
      for (const file of (await readdir('migrations')).filter(f => f.endsWith('.sql')).sort()) await setup.query(await readFile(`migrations/${file}`, 'utf8'));
    } finally { setup.release(); }
    db = new Database({ options: `-c search_path=${schema},public` });
    app = await createApp({ database: db, quiet: true });
    await app.listen(0, '127.0.0.1'); base = `${await app.getUrl()}/v1`;
    const master = await login('+77000000001');
    const otherMaster = await login('+77000000002');
    await grantPremium(db);
    const service = { id: randomUUID(), name: 'Маникюр', minutes: 60, priceMinor: 700000 };
    const photoId = randomUUID();
    const jpeg = await sharp({ create: { width: 10, height: 10, channels: 3, background: '#5da282' } }).jpeg().toBuffer();
    const profile = { firstName: 'Мастер', lastName: 'Тест', email: 'private@example.com', dateOfBirth: '1990-01-01', specialization: 'Маникюр', experienceIndex: 1,
      city: 'Алматы', region: '', address: 'Публичный адрес', apartment: '12', floor: '', entrance: '', additionalInfo: 'Вход со двора', timezone: 'Asia/Almaty', currency: 'KZT', services: [service],
      photos: { avatar: { id: photoId, data: jpeg.toString('base64') }, portfolio: [{ id: randomUUID(), data: jpeg.toString('base64'), category: 'diploma' }] },
      hours: { weekdays: [0,1,2,3,4,5,6], start: 600, end: 1200, breakStart: 840, breakEnd: 900 } };
    assert.equal((await call('/profile', 'PUT', profile, master.identity)).status, 200);
    const page = (await call('/workspace', 'GET', undefined, master.identity)).body.bookingPage;
    const url = `/public/masters/${page.slug}`;
    await t.test('publication defaults on, can be turned off, and exposes only whitelisted fields', async () => {
      assert.equal(page.enabled, true); assert.equal(page.autoConfirm, false); assert.equal(page.clientsOnly, false);
      assert.equal((await call(url)).status, 200);
      assert.equal((await call('/booking-page', 'PUT', { enabled: false }, master.identity)).status, 200);
      assert.equal((await call(url)).status, 404);
      assert.equal((await call('/booking-page', 'PUT', { enabled: true }, otherMaster.identity)).status, 400);
      assert.equal((await call('/booking-page', 'PUT', { enabled: true }, master.identity)).status, 200);
      const publicProfile = await call(url);
      assert.equal(publicProfile.status, 200);
      assert.deepEqual(Object.keys(publicProfile.body).sort(), ['name','specialization','city','address','apartment','floor','entrance','additionalInfo','autoConfirm','timezone','currency','country','services','photos','minDay','maxDay','personalDiscount','promotions','branding'].sort());
      assert.equal(publicProfile.body.branding, false); // Premium: no Jazu header and footer.
      assert.equal(JSON.stringify(publicProfile.body).includes('private'), false);
      assert.deepEqual(publicProfile.body.photos, { avatar: { id: photoId } });
      const photo = await fetch(base + url + `/photos/${photoId}`);
      assert.equal(photo.status, 200); assert.equal(photo.headers.get('content-type'), 'image/jpeg');
      assert.equal((await call(url + `/photos/${randomUUID()}`)).status, 404);
      const web = await fetch(`${await app!.getUrl()}/book/${page.slug}`);
      assert.equal(web.status, 200); assert.match(await web.text(), /booking-assets\/booking.js/);
      const script = await fetch(`${await app!.getUrl()}/booking-assets/booking.js`);
      assert.equal(script.status, 200); assert.match(script.headers.get('content-type')!, /javascript/);
      assert.ok(web.headers.get('content-security-policy'));
    });
    await db.pool.query("UPDATE auth_challenges SET created_at=now()-interval '61 seconds'");
    const customer = await login('+77000000002', true);
    const otherCustomer = await login('+77000000001', true);
    await t.test('customer cookie, CSRF, origin and master isolation', async () => {
      assert.match(customer.cookie!, /HttpOnly/); assert.match(customer.cookie!, /SameSite=Lax/); assert.match(customer.cookie!, /Path=\/v1;/);
      assert.equal(customer.body.token, undefined);
      const day = 86400000;
      assert.ok(new Date(customer.body.expiresAt).getTime() > Date.now() + 399 * day, 'A client stays signed in for 400 days');
      assert.ok(new Date(master.body.expiresAt).getTime() < Date.now() + 15 * day, 'A master is signed out after 14 days away');
      assert.equal((await call('/customer/session', 'GET', undefined, customer.identity)).body.phone, '+77000000002');
      const cookieEnd = (response: { cookie: string | null }) => new Date(response.cookie!.match(/Expires=([^;]+)/)![1]!).getTime();
      const customerEnd = async () => (await db.pool.query("SELECT expires_at FROM customer_sessions WHERE customer_id=(SELECT id FROM customers WHERE phone='+77000000002')")).rows[0].expires_at.getTime();
      // Coming back moves the end forward again, and the cookie follows it on whichever request renewed it.
      await db.pool.query("UPDATE customer_sessions SET expires_at=now()+interval '10 days' WHERE customer_id=(SELECT id FROM customers WHERE phone='+77000000002')");
      const publicRead = await call(url, 'GET', undefined, customer.identity);
      assert.equal(publicRead.status, 200);
      assert.ok(await customerEnd() > Date.now() + 399 * day, 'A public page read renews the session');
      assert.ok(cookieEnd(publicRead) > Date.now() + 398 * day, 'and sends the renewed cookie');
      await db.pool.query("UPDATE customer_sessions SET expires_at=now()+interval '10 days' WHERE customer_id=(SELECT id FROM customers WHERE phone='+77000000002')");
      const renewed = await call('/customer/session', 'GET', undefined, customer.identity);
      assert.ok(new Date(renewed.body.expiresAt).getTime() > Date.now() + 399 * day, 'A visit renews the session');
      assert.ok(cookieEnd(renewed) > Date.now() + 398 * day, 'The cookie is renewed too');
      // A master's session moves forward the same way, two weeks from the last request.
      const masterEnd = async () => (await db.pool.query('SELECT expires_at FROM sessions WHERE token_hash=$1', [digest(master.body.token)])).rows[0].expires_at.getTime();
      await db.pool.query("UPDATE sessions SET expires_at=now()+interval '3 days' WHERE token_hash=$1", [digest(master.body.token)]);
      assert.equal((await call('/workspace', 'GET', undefined, master.identity)).status, 200);
      assert.ok(await masterEnd() > Date.now() + 13 * day && await masterEnd() < Date.now() + 15 * day, 'Using the app renews a master for 14 days');
      assert.equal((await call('/workspace', 'GET', undefined, customer.identity)).status, 401);
      assert.equal((await call('/customer/session', 'GET', undefined, master.identity)).status, 401);
      assert.equal((await call('/workspace', 'GET', undefined, { token: customer.identity.cookie!.split('=')[1] })).status, 401);
      assert.equal((await call('/customer/session', 'DELETE', {}, { cookie: customer.identity.cookie })).status, 403);
      assert.equal((await call('/customer/session', 'DELETE', {}, { ...customer.identity, csrf: 'é'.repeat(64) })).status, 403);
      assert.equal((await call('/customer/session', 'DELETE', {}, customer.identity, { Origin: 'https://attacker.example' })).status, 403);
      assert.equal((await call('/customer/auth/request-code', 'POST', { phone: '+77000000002' }, {}, { 'Sec-Fetch-Site': 'cross-site' })).status, 403);
    });
    const tomorrow = DateTime.now().setZone('Asia/Almaty').plus({ days: 2 }).startOf('day');
    const day = tomorrow.toISODate()!;
    const start = tomorrow.plus({ hours: 10 }).toISO()!;
    const endpoint = `/customer/masters/${page.slug}/bookings`;
    const input = { requestId: randomUUID(), serviceIds: [service.id], start, name: 'Клиент из сайта', note: 'Клиентская заметка', expectedTotalMinor: 700000, expectedMinutes: 60 };
    const existingContact = { id: randomUUID(), name: 'Приватное имя мастера', phone: '+77000000002', note: 'Приватная заметка' };
    assert.equal((await call('/clients', 'POST', { requestId: randomUUID(), client: existingContact }, master.identity)).status, 201);
    let bookingId: string;
    await t.test('availability, server prices and idempotent booking appear in master workspace', async () => {
      const available = await call(`${url}/availability?day=${day}&services=${service.id}`);
      assert.equal(available.status, 200); assert.ok(available.body.starts.includes(start));
      assert.deepEqual(Object.keys(available.body).sort(), ['starts','minutes','totalMinor','discountMinor','discount'].sort());
      assert.equal(available.body.discountMinor, 0); assert.equal(available.body.discount, null); // Anonymous: no personal discount.
      assert.equal((await call(`${url}/availability?day=${day}&services=${service.id},${service.id}`)).status, 400);
      assert.equal((await call(endpoint, 'POST', { ...input, expectedTotalMinor: 1 }, customer.identity)).status, 409);
      assert.equal((await call(endpoint, 'POST', { ...input, phone: '+77000000001' }, customer.identity)).status, 400);
      const created = await call(endpoint, 'POST', input, customer.identity);
      assert.equal(created.status, 201); assert.equal(created.body.status, 'pending'); bookingId = created.body.id;
      assert.deepEqual((await call(endpoint, 'POST', input, customer.identity)).body, created.body);
      assert.equal((await call(endpoint, 'POST', { ...input, note: 'changed' }, customer.identity)).status, 409);
      const workspace = (await call('/workspace', 'GET', undefined, master.identity)).body;
      assert.equal(workspace.events.length, 1); assert.equal(workspace.clients.length, 1);
      assert.equal(workspace.clients[0].name, existingContact.name); assert.equal(workspace.clients[0].note, existingContact.note);
      assert.equal(workspace.events[0].clientPhone, '+77000000002'); assert.equal(workspace.events[0].note, ''); // The master's own note starts empty.
      assert.equal(workspace.events[0].customerNote, input.note); assert.ok(Date.parse(workspace.events[0].createdAt) <= Date.now()); // Request card: "From client", "5 min ago".
      const requests = (await call('/booking-requests', 'GET', undefined, master.identity)).body;
      assert.equal(requests.items.length, 1); assert.equal(requests.items[0].id, workspace.events[0].id); assert.equal(requests.items[0].status, 'pending');
      assert.equal((await call('/booking-requests', 'GET', undefined, otherMaster.identity)).body.items.length, 0);
      await db.pool.query('UPDATE calendar_events SET note=$1 WHERE id=$2', ['Private master event note', bookingId]);
      const own = (await call('/customer/bookings', 'GET', undefined, customer.identity)).body.bookings;
      assert.equal(own.length, 1); assert.equal(own[0].note, input.note); assert.equal(JSON.stringify(own).includes('Private'), false);
      // The master's zone, else the country's default: a master without a stored zone still gives one.
      const ownerOf = '(SELECT master_id FROM calendar_events WHERE id=$1)';
      await db.pool.query(`UPDATE masters SET profile=profile-'timezone' WHERE id=${ownerOf}`, [bookingId]);
      assert.equal((await call('/customer/bookings', 'GET', undefined, customer.identity)).body.bookings[0].timezone, 'Asia/Almaty');
      assert.equal((await call(`/customer/bookings/${bookingId}`, 'GET', undefined, customer.identity)).body.timezone, 'Asia/Almaty');
      await db.pool.query(`UPDATE masters SET profile=jsonb_set(profile,'{timezone}','"Asia/Almaty"') WHERE id=${ownerOf}`, [bookingId]);
      assert.equal((await call('/customer/bookings', 'GET', undefined, otherCustomer.identity)).body.bookings.length, 0);
      assert.equal((await call('/workspace', 'GET', undefined, otherMaster.identity)).body.events.length, 0);
    });
    await t.test('a signed-in customer sees and gets their personal discount', async () => {
      assert.equal((await call(`/clients/${existingContact.id}/discount`, 'PUT', { kind: 'percent', value: 10, note: 'Свой клиент' }, master.identity)).status, 200);
      const later = tomorrow.plus({ hours: 15 }).toISO()!;
      const profile = await call(url, 'GET', undefined, customer.identity);
      assert.deepEqual(profile.body.personalDiscount, { kind: 'percent', value: 10 }); // Not the master's private note.
      const available = await call(`${url}/availability?day=${day}&services=${service.id}`, 'GET', undefined, customer.identity);
      assert.equal(available.body.totalMinor, 700_000); assert.equal(available.body.discountMinor, 70_000);
      const order = { ...input, requestId: randomUUID(), start: later };
      // Shown no discount (stale page): refused with its own message, nothing booked.
      const stale = await call(endpoint, 'POST', order, customer.identity);
      assert.equal(stale.status, 409); assert.match(stale.body.message, /Скидка на этот визит изменилась/);
      // The discount changed after the customer saw 10%: refused again.
      assert.equal((await call(`/clients/${existingContact.id}/discount`, 'PUT', { kind: 'percent', value: 15, note: '' }, master.identity)).status, 200);
      assert.equal((await call(endpoint, 'POST', { ...order, requestId: randomUUID(), expectedDiscountMinor: 70_000 }, customer.identity)).status, 409);
      assert.equal((await call(`/clients/${existingContact.id}/discount`, 'PUT', { kind: 'percent', value: 10, note: '' }, master.identity)).status, 200);
      // The list price is still checked on its own.
      assert.equal((await call(endpoint, 'POST', { ...order, requestId: randomUUID(), expectedTotalMinor: 630_000, expectedDiscountMinor: 70_000 }, customer.identity)).status, 409);
      const created = await call(endpoint, 'POST', { ...order, requestId: randomUUID(), expectedDiscountMinor: 70_000 }, customer.identity);
      assert.equal(created.status, 201); assert.equal(created.body.discountMinor, 70_000);
      const event = (await call('/workspace', 'GET', undefined, master.identity)).body.events.find((e: any) => e.id === created.body.id);
      assert.deepEqual(event.discount, { kind: 'percent', value: 10, source: 'personal', amountMinor: 70_000 });
      assert.equal((await call(`/customer/bookings/${created.body.id}`, 'GET', undefined, customer.identity)).body.discountMinor, 70_000);
      assert.equal((await call(`/clients/${existingContact.id}/discount`, 'DELETE', undefined, master.identity)).status, 200);
      await admin.query(`DELETE FROM ${schema}.notifications WHERE event_id=$1`, [created.body.id]);
      await admin.query(`DELETE FROM ${schema}.calendar_events WHERE id=$1`, [created.body.id]); // Later checks count events.
    });
    await t.test('a running promotion lowers the price for its days; the best discount wins', async () => {
      const promoDay = tomorrow.plus({ days: 1 });
      const promo = await call('/promotions', 'POST', { name: 'Осеннее предложение', kind: 'percent', value: 15, startsOn: promoDay.toISODate(), endsOn: promoDay.toISODate() }, master.identity);
      assert.equal(promo.status, 201);
      assert.deepEqual((await call(url)).body.promotions, [{ name: 'Осеннее предложение', kind: 'percent', value: 15, startsOn: promoDay.toISODate(), endsOn: promoDay.toISODate() }]);
      // Anonymous on the promotion's day: 15% off; on another day: none.
      const onDay = (await call(`${url}/availability?day=${promoDay.toISODate()}&services=${service.id}`)).body;
      assert.equal(onDay.discountMinor, 105_000); assert.deepEqual(onDay.discount, { kind: 'percent', value: 15, source: 'promotion', label: 'Осеннее предложение' });
      assert.equal((await call(`${url}/availability?day=${day}&services=${service.id}`)).body.discountMinor, 0);
      // A 10% personal discount loses to the 15% promotion; the booking keeps the promotion's name.
      assert.equal((await call(`/clients/${existingContact.id}/discount`, 'PUT', { kind: 'percent', value: 10, note: '' }, master.identity)).status, 200);
      const order = { ...input, requestId: randomUUID(), start: promoDay.plus({ hours: 11 }).toISO()! };
      assert.equal((await call(endpoint, 'POST', { ...order, expectedDiscountMinor: 70_000 }, customer.identity)).status, 409);
      const created = await call(endpoint, 'POST', { ...order, requestId: randomUUID(), expectedDiscountMinor: 105_000 }, customer.identity);
      assert.equal(created.status, 201);
      const event = (await call('/workspace', 'GET', undefined, master.identity)).body.events.find((e: any) => e.id === created.body.id);
      assert.deepEqual(event.discount, { kind: 'percent', value: 15, source: 'promotion', amountMinor: 105_000, label: 'Осеннее предложение' });
      // Stopped: the page no longer advertises it and the price is back to the personal discount.
      assert.equal((await call(`/promotions/${promo.body.id}/stop`, 'PUT', {}, master.identity)).status, 200);
      assert.deepEqual((await call(url)).body.promotions, []);
      assert.equal((await call(`${url}/availability?day=${promoDay.toISODate()}&services=${service.id}`, 'GET', undefined, customer.identity)).body.discountMinor, 70_000);
      assert.equal((await call(`/clients/${existingContact.id}/discount`, 'DELETE', undefined, master.identity)).status, 200);
      await admin.query(`DELETE FROM ${schema}.notifications WHERE event_id=$1`, [created.body.id]);
      await admin.query(`DELETE FROM ${schema}.calendar_events WHERE id=$1`, [created.body.id]); // Later checks count events.
    });
    await t.test('calendar conflicts, closed days, past and booking horizon', async () => {
      assert.equal((await call(endpoint, 'POST', { ...input, requestId: randomUUID() }, otherCustomer.identity)).status, 409);
      const starts = (await call(`${url}/availability?day=${day}&services=${service.id}`)).body.starts;
      assert.equal(starts.includes(start), false);
      assert.equal((await call(endpoint, 'POST', { ...input, requestId: randomUUID(), start: tomorrow.plus({ hours: 14 }).toISO() }, customer.identity)).status, 409);
      assert.equal((await call(endpoint, 'POST', { ...input, requestId: randomUUID(), start: tomorrow.plus({ days: 91, hours: 10 }).toISO() }, customer.identity)).status, 400);
      assert.equal((await call(endpoint, 'POST', { ...input, requestId: randomUUID(), start: tomorrow.minus({ days: 5 }).plus({ hours: 10 }).toISO() }, customer.identity)).status, 400);
      await call(`/closed-days/${day}`, 'PUT', { closed: true }, master.identity);
      assert.deepEqual((await call(`${url}/availability?day=${day}&services=${service.id}`)).body.starts, []);
      assert.equal((await call(endpoint, 'POST', { ...input, requestId: randomUUID(), start: tomorrow.plus({ hours: 11 }).toISO() }, customer.identity)).status, 409);
      await call(`/closed-days/${day}`, 'PUT', { closed: false }, master.identity);
    });
    await t.test('concurrent customers can only reserve a slot once', async () => {
      const concurrent = { ...input, start: tomorrow.plus({ hours: 11 }).toISO() };
      const outcomes = await Promise.all([customer, otherCustomer].map(c => call(endpoint, 'POST', { ...concurrent, requestId: randomUUID() }, c.identity)));
      assert.deepEqual(outcomes.map(r => r.status).sort(), [201, 409]);
      const winner = outcomes.findIndex(r => r.status === 201);
      assert.equal((await call(`/customer/bookings/${outcomes[winner]!.body.id}/cancel`, 'PUT', {}, [customer, otherCustomer][winner]!.identity)).status, 200);
    });
    await t.test('only owner can cancel, disabled page retains access to existing visits', async () => {
      assert.equal((await call(`/customer/bookings/${bookingId}/cancel`, 'PUT', {}, otherCustomer.identity)).status, 404);
      await call('/booking-page', 'PUT', { enabled: false }, master.identity);
      assert.equal((await call(url)).status, 404);
      assert.equal((await call(url + `/photos/${photoId}`)).status, 404);
      assert.equal((await call(endpoint, 'POST', { ...input, requestId: randomUUID() }, customer.identity)).status, 404);
      assert.equal((await call(endpoint, 'POST', input, customer.identity)).body.id, bookingId);
      assert.ok((await call('/customer/bookings', 'GET', undefined, customer.identity)).body.bookings.length > 0);
      assert.equal((await call(`/customer/bookings/${bookingId}/cancel`, 'PUT', {}, customer.identity)).status, 200);
      assert.equal((await call(`/customer/bookings/${bookingId}/cancel`, 'PUT', {}, customer.identity)).status, 200);
      await call('/booking-page', 'PUT', { enabled: true }, master.identity);
      assert.ok((await call(`${url}/availability?day=${day}&services=${service.id}`)).body.starts.includes(start));
      const created = await call(endpoint, 'POST', { ...input, requestId: randomUUID() }, customer.identity);
      assert.equal(created.status, 201);
      await call(`/bookings/${created.body.id}/cancel`, 'PUT', {}, master.identity);
      const own = (await call('/customer/bookings', 'GET', undefined, customer.identity)).body.bookings;
      assert.equal(own.find((b: any) => b.id === created.body.id).status, 'cancelled');
    });
    await t.test('master approval, automatic setting, ownership and final states', async () => {
      const manual = await call(endpoint, 'POST', { ...input, requestId: randomUUID() }, customer.identity);
      assert.equal(manual.status, 201); assert.equal(manual.body.status, 'pending');
      const id = manual.body.id;
      const detailPath = `/customer/bookings/${id}`;
      assert.equal((await call(detailPath, 'GET', undefined, customer.identity)).body.status, 'pending');
      assert.equal((await call(detailPath, 'GET', undefined, otherCustomer.identity)).status, 404);
      assert.equal((await call(`/bookings/${id}/confirm`, 'PUT', {}, otherMaster.identity)).status, 404);
      assert.equal((await call(`/bookings/${id}/confirm`, 'PUT', {}, customer.identity)).status, 401);
      const settings = await call('/booking-page', 'PUT', { autoConfirm: true }, master.identity);
      assert.equal(settings.body.enabled, true); assert.equal(settings.body.slug, page.slug);
      assert.equal((await call(detailPath, 'GET', undefined, customer.identity)).body.status, 'pending');
      assert.equal((await call(`/bookings/${id}/confirm`, 'PUT', {}, master.identity)).status, 200);
      assert.equal((await call(`/bookings/${id}/confirm`, 'PUT', {}, master.identity)).status, 200);
      assert.equal((await call(detailPath, 'GET', undefined, customer.identity)).body.status, 'scheduled');
      assert.equal((await call('/booking-requests', 'GET', undefined, master.identity)).body.items.some((item: { id: string }) => item.id === id), false);
      await call(`/bookings/${id}/cancel`, 'PUT', {}, master.identity);
      assert.equal((await call(`/bookings/${id}/confirm`, 'PUT', {}, master.identity)).status, 409);
      const automatic = await call(endpoint, 'POST', { ...input, requestId: randomUUID() }, customer.identity);
      assert.equal(automatic.body.status, 'scheduled');
      await call(`/bookings/${automatic.body.id}/cancel`, 'PUT', {}, master.identity);
      await call('/booking-page', 'PUT', { autoConfirm: false }, master.identity);
      const pending = await call(endpoint, 'POST', { ...input, requestId: randomUUID() }, customer.identity);
      assert.equal(pending.body.status, 'pending');
      // A master's direct booking must also respect the pending reservation.
      assert.equal((await call('/bookings', 'POST', { requestId: randomUUID(), client: existingContact, services: [service], starts: [start], note: '', remindClient: false }, master.identity)).status, 409);
      const race = await Promise.all([
        call(`/bookings/${pending.body.id}/confirm`, 'PUT', {}, master.identity),
        call(`/customer/bookings/${pending.body.id}/cancel`, 'PUT', {}, customer.identity),
      ]);
      assert.equal(race[1]!.status, 200); assert.ok([200,409].includes(race[0]!.status));
      assert.equal((await call(`/customer/bookings/${pending.body.id}`, 'GET', undefined, customer.identity)).body.status, 'cancelled');
      const stale = await call(endpoint, 'POST', { ...input, requestId: randomUUID() }, customer.identity);
      await db.pool.query("UPDATE calendar_events SET starts_at=now()-interval '2 hours',ends_at=now()-interval '1 hour' WHERE id=$1", [stale.body.id]);
      assert.equal((await call(`/bookings/${stale.body.id}/confirm`, 'PUT', {}, master.identity)).status, 409);
      assert.equal((await call(`/bookings/${stale.body.id}/cancel`, 'PUT', {}, master.identity)).status, 200);
    });
    await t.test('a client request and both cancellations are stored for the master', async () => {
      try {
      const requestSlot = tomorrow.plus({ days: 4, hours: 10 }).toISO()!;
      const request = await call(endpoint, 'POST', { ...input, requestId: randomUUID(), start: requestSlot }, customer.identity);
      assert.equal(request.status, 201);
      const opened = await call('/notifications?filter=requests', 'GET', undefined, master.identity);
      const requested = opened.body.items.find((item: { event: { id: string } }) => item.event.id === request.body.id);
      assert.equal(requested.kind, 'booking_request');
      assert.equal(requested.event.status, 'pending');
      assert.equal(requested.readAt, null);
      assert.ok(opened.body.unreadCount >= 1);
      assert.equal((await call(`/customer/bookings/${request.body.id}/cancel`, 'PUT', {}, customer.identity)).status, 200);
      assert.equal((await call(`/customer/bookings/${request.body.id}/cancel`, 'PUT', {}, customer.identity)).status, 200);
      const declined = (await call('/notifications?filter=cancellations', 'GET', undefined, master.identity)).body.items.filter((item: { event: { id: string }; kind: string }) => item.event.id === request.body.id);
      assert.deepEqual(declined.map((item: { kind: string }) => item.kind), ['request_cancelled']);
      await call('/booking-page', 'PUT', { autoConfirm: true }, master.identity);
      const automatic = await call(endpoint, 'POST', { ...input, requestId: randomUUID(), start: tomorrow.plus({ days: 4, hours: 12 }).toISO() }, customer.identity);
      assert.equal(automatic.status, 201); assert.equal(automatic.body.status, 'scheduled');
      assert.equal((await call('/notifications?filter=requests', 'GET', undefined, master.identity)).body.items.find((item: { event: { id: string } }) => item.event.id === automatic.body.id).kind, 'booking_request');
      const beforeMasterCancel = (await call('/notifications', 'GET', undefined, master.identity)).body.items.length;
      assert.equal((await call(`/bookings/${automatic.body.id}/cancel`, 'PUT', {}, master.identity)).status, 200);
      assert.equal((await call('/notifications', 'GET', undefined, master.identity)).body.items.length, beforeMasterCancel);
      const visit = await call(endpoint, 'POST', { ...input, requestId: randomUUID(), start: tomorrow.plus({ days: 4, hours: 15 }).toISO() }, customer.identity);
      assert.equal(visit.body.status, 'scheduled');
      assert.equal((await call(`/customer/bookings/${visit.body.id}/cancel`, 'PUT', {}, customer.identity)).status, 200);
      assert.equal((await call('/notifications?filter=cancellations', 'GET', undefined, master.identity)).body.items.find((item: { event: { id: string } }) => item.event.id === visit.body.id).kind, 'booking_cancelled');
      assert.equal((await call('/notifications', 'GET', undefined, otherMaster.identity)).body.items.some((item: { event: { id: string } }) => item.event.id === visit.body.id), false);
      } finally {
        await call('/booking-page', 'PUT', { autoConfirm: false }, master.identity);
      }
    });
    await t.test('clients-only booking accepts saved numbers and refuses everyone else', async () => {
      const access = `${url}/client-access`;
      assert.equal((await call(access, 'POST', { phone: '+77000000003' })).body.allowed, true);
      const enabled = await call('/booking-page', 'PUT', { clientsOnly: true }, master.identity);
      assert.equal(enabled.status, 200); assert.equal(enabled.body.clientsOnly, true); assert.equal(enabled.body.enabled, true);
      const refused = await call(access, 'POST', { phone: '+77000000003' });
      assert.equal(refused.status, 403); assert.equal(refused.body.message, 'К сожалению данному мастеру запись ограничена.');
      assert.equal((await call(access, 'POST', { phone: '+77000000002' })).status, 200);
      assert.equal((await call(access, 'POST', { phone: '87000000002' })).status, 400);
      assert.equal((await call(access, 'POST', { phone: '+77000000002' }, {}, { 'Sec-Fetch-Site': 'cross-site' })).status, 403);
      const stranger = await login('+77000000003', true);
      const before = (await call('/workspace', 'GET', undefined, master.identity)).body.clients.length;
      const denied = await call(endpoint, 'POST', { ...input, requestId: randomUUID(), start: tomorrow.plus({ hours: 16 }).toISO() }, stranger.identity);
      assert.equal(denied.status, 403); assert.equal(denied.body.message, 'К сожалению данному мастеру запись ограничена.');
      assert.equal((await call('/workspace', 'GET', undefined, master.identity)).body.clients.length, before);
      const allowed = await call(endpoint, 'POST', { ...input, requestId: randomUUID(), start: tomorrow.plus({ hours: 16 }).toISO() }, customer.identity);
      assert.equal(allowed.status, 201);
      await call(`/bookings/${allowed.body.id}/cancel`, 'PUT', {}, master.identity);
      assert.equal((await call('/booking-page', 'PUT', { clientsOnly: false }, master.identity)).body.clientsOnly, false);
    });
    await t.test('public booking rejects profanity in the name and the comment, before a code and on booking', async () => {
      const access = `${url}/client-access`;
      const profane = 'Уберите нецензурные слова.';
      const checked = await call(access, 'POST', { phone: '+77000000002', name: 'х у й', note: 'Пожелания' });
      assert.equal(checked.status, 400); assert.equal(checked.body.message, `name: ${profane}`);
      const both = await call(access, 'POST', { phone: '+77000000002', name: 'Сука', note: 'всё пиzдец' });
      assert.equal(both.status, 400); assert.equal(both.body.message, `name: ${profane}; note: ${profane}`);
      assert.equal((await call(access, 'POST', { phone: '+77000000002', name: 'Ербол', note: 'Без спешки' })).body.allowed, true);
      const before = (await call('/workspace', 'GET', undefined, master.identity)).body;
      const visit = { ...input, start: tomorrow.plus({ days: 5, hours: 12 }).toISO() };
      for (const [field, value] of [['name', 'Бля'], ['note', 'f.u.c.k']] as const) {
        const refused = await call(endpoint, 'POST', { ...visit, requestId: randomUUID(), [field]: value }, customer.identity);
        assert.equal(refused.status, 400, field); assert.equal(refused.body.message, `${field}: ${profane}`);
      }
      const after = (await call('/workspace', 'GET', undefined, master.identity)).body;
      assert.equal(after.clients.length, before.clients.length);
      assert.equal(after.events.length, before.events.length);
      const clean = await call(endpoint, 'POST', { ...visit, requestId: randomUUID() }, customer.identity);
      assert.equal(clean.status, 201);
      await call(`/bookings/${clean.body.id}/cancel`, 'PUT', {}, master.identity);
    });
    await t.test('blocking protects all master information for a verified customer', async () => {
      const path = `/clients/${existingContact.id}/block`;
      assert.equal((await call(path, 'PUT', { blocked: true }, otherMaster.identity)).status, 404);
      assert.equal((await call(path, 'PUT', { blocked: true }, master.identity)).status, 200);
      assert.equal((await call('/workspace', 'GET', undefined, master.identity)).body.clients.find((c: any) => c.id === existingContact.id).blocked, true);
      assert.equal((await call(url)).status, 200);
      assert.equal((await call(url, 'GET', undefined, otherCustomer.identity)).status, 200);
      assert.equal((await call(url, 'GET', undefined, customer.identity)).status, 403);
      assert.equal((await call(`${url}/availability?day=${day}&services=${service.id}`, 'GET', undefined, customer.identity)).status, 403);
      assert.equal((await call(endpoint, 'POST', input, customer.identity)).status, 403);
      assert.equal((await call(endpoint, 'POST', { ...input, requestId: randomUUID() }, customer.identity)).status, 403);
      assert.equal((await call(`/customer/bookings/${bookingId}`, 'GET', undefined, customer.identity)).status, 403);
      assert.equal((await call('/customer/bookings', 'GET', undefined, customer.identity)).body.bookings.length, 0);
      assert.equal((await fetch(base + `${url}/photos/${photoId}`, { headers: { Cookie: customer.identity.cookie! } })).status, 403);
      assert.equal((await call(path, 'PUT', { blocked: false }, master.identity)).status, 200);
      assert.equal((await call(url, 'GET', undefined, customer.identity)).status, 200);
      assert.equal((await call(`/customer/bookings/${bookingId}`, 'GET', undefined, customer.identity)).status, 200);
    });
    await t.test('workplaces, interval boundaries and confirmed address relocation', async () => {
      const a = { id: randomUUID(), name: 'Салон А', city: 'Алматы', region: '', address: 'Адрес А', apartment: '', floor: '', entrance: '', additionalInfo: '' };
      const b = { ...a, id: randomUUID(), name: 'Салон Б', address: 'Адрес Б' };
      const weekday = tomorrow.weekday - 1;
      const first = { id: randomUUID(), weekday, date: null, start: 600, end: 780, workplaceId: a.id };
      const second = { ...first, id: randomUUID(), start: 900, end: 1200, workplaceId: a.id };
      const multi = { ...profile, photos: { avatar: null, portfolio: [] }, workplaces: [a,b], defaultWorkplaceId: a.id, workIntervals: [first,second] };
      assert.equal((await call('/profile','PUT',multi,otherMaster.identity)).status,200);
      const otherPage = (await call('/workspace','GET',undefined,otherMaster.identity)).body.bookingPage;
      const publicURL = `/public/masters/${otherPage.slug}`;
      const target = `/customer/masters/${otherPage.slug}/bookings`;
      const slots = await call(`${publicURL}/availability?day=${day}&services=${service.id}`);
      assert.equal(slots.status,200);
      assert.equal(slots.body.locations[start].id,a.id);
      assert.deepEqual(slots.body.changedStarts, []);
      assert.ok(!slots.body.starts.includes(tomorrow.plus({hours:12,minutes:30}).toISO()));
      assert.ok(slots.body.starts.includes(tomorrow.plus({hours:15}).toISO()));
      const invalid = { ...multi, workIntervals: [first,{...second,start:700}] };
      assert.equal((await call('/profile','PUT',invalid,otherMaster.identity)).status,400);
      const created = await call(target,'POST',{...input,requestId:randomUUID(),expectedWorkplace:a},customer.identity);
      assert.equal(created.status,201); assert.equal(created.body.workplace.id,a.id);
      const moved = { ...multi, workIntervals:[{...first,workplaceId:b.id},{...second,workplaceId:b.id}] };
      const preview = await call('/profile/preview','POST',moved,otherMaster.identity);
      assert.equal(preview.status,201); assert.equal(preview.body.affected.length,1);
      assert.equal(preview.body.affected[0].oldWorkplace.id,a.id);
      assert.equal(preview.body.affected[0].newWorkplace.id,b.id);
      assert.equal((await call('/profile','PUT',moved,otherMaster.identity)).status,409);
      assert.equal((await call(`/customer/bookings/${created.body.id}`,'GET',undefined,customer.identity)).body.workplace.id,a.id);
      // Another booking arriving while the master reads the list invalidates the old confirmation.
      const arriving = await call(target,'POST',{...input,requestId:randomUUID(),start:tomorrow.plus({hours:11}).toISO(),expectedWorkplace:a},customer.identity);
      assert.equal(arriving.status,201);
      assert.equal((await call('/profile?confirmationToken='+preview.body.token,'PUT',moved,otherMaster.identity)).status,409);
      const refreshed = await call('/profile/preview','POST',moved,otherMaster.identity);
      assert.equal(refreshed.body.affected.length,2);
      assert.equal((await call('/profile?confirmationToken='+refreshed.body.token,'PUT',moved,otherMaster.identity)).status,200);
      assert.equal((await call(`/customer/bookings/${created.body.id}`,'GET',undefined,customer.identity)).body.address,b.address);
      const changedSlots = await call(`${publicURL}/availability?day=${day}&services=${service.id}`);
      assert.ok(changedSlots.body.changedStarts.length > 0);
      const stale = {...input,requestId:randomUUID(),start:tomorrow.plus({hours:11}).toISO(),expectedWorkplace:a};
      assert.equal((await call(target,'POST',stale,customer.identity)).status,409);
      const manual = {requestId:randomUUID(), client:{id:randomUUID(), name:'Manual',phone:'+77000000888',note:''},services:[service],starts:[tomorrow.plus({hours:11}).toISO()],note:'',remindClient:false,expectedWorkplaces:[a]};
      assert.equal((await call('/bookings','POST',manual,otherMaster.identity)).status,409);
      const noInterval = {...moved, workIntervals:[moved.workIntervals[1]]};
      assert.equal((await call('/profile/preview','POST',noInterval,otherMaster.identity)).status,409);
      const uppercase = {...moved, workplaces:moved.workplaces.map(p=>({...p,id:p.id.toUpperCase()})),defaultWorkplaceId:a.id.toUpperCase(), workIntervals:moved.workIntervals.map(i=>({...i,id:i.id.toUpperCase(),workplaceId:i.workplaceId.toUpperCase()}))};
      assert.equal((await call('/profile','PUT',uppercase,otherMaster.identity)).status,200);
      // Deleting the former default with a replacement is safe and doesn't relocate again.
      const deleted = {...moved,workplaces:[b],defaultWorkplaceId:b.id};
      assert.equal((await call('/profile','PUT',deleted,otherMaster.identity)).status,200);
      assert.equal((await call('/profile','PUT',{...deleted,workplaces:[],defaultWorkplaceId:null,workIntervals:[]},otherMaster.identity)).status,400);
      // A date exception replaces that weekday's repeating intervals.
      const exception = {...moved.workIntervals[1],id:randomUUID(),date:tomorrow.plus({days:7}).toISODate(),start:960,end:1080};
      assert.equal((await call('/profile','PUT',{...deleted,workIntervals:[...deleted.workIntervals,exception]},otherMaster.identity)).status,200);
      const exceptionSlots = await call(`${publicURL}/availability?day=${exception.date}&services=${service.id}`);
      assert.ok(exceptionSlots.body.starts.every((v:string)=>DateTime.fromISO(v).setZone('Asia/Almaty').hour>=16));
    });
    await t.test('session survives server restart and is revoked on logout', async () => {
      await app!.close();
      db = new Database({ options: `-c search_path=${schema},public` });
      app = await createApp({ database: db, quiet: true }); await app.listen(0, '127.0.0.1'); base = `${await app.getUrl()}/v1`;
      assert.equal((await call('/customer/session', 'GET', undefined, customer.identity)).status, 200);
      assert.equal((await call('/customer/session', 'DELETE', {}, customer.identity)).status, 200);
      assert.equal((await call('/customer/session', 'GET', undefined, customer.identity)).status, 401);
      await db.pool.query("UPDATE customer_sessions SET expires_at=now()-interval '1 second'");
      assert.equal((await call('/customer/session', 'GET', undefined, otherCustomer.identity)).status, 401);
      // A dead cookie doesn't break the public page: the read is anonymous and the browser is told to drop it.
      const cleared = (response: { cookie: string | null }) => /masterapp_customer=;[^,]*Expires=Thu, 01 Jan 1970/.test(response.cookie ?? '');
      const publicRead = await call(url, 'GET', undefined, otherCustomer.identity);
      assert.equal(publicRead.status, 200);
      assert.equal(publicRead.body.personalDiscount, null);
      assert.ok(cleared(publicRead), 'A public read drops a dead cookie');
      const privateRead = await call(`/customer/bookings/${randomUUID()}`, 'GET', undefined, otherCustomer.identity);
      assert.equal(privateRead.status, 401);
      assert.ok(cleared(privateRead), 'Any customer request drops a dead cookie');
    });
  } finally { if (app) await app.close(); await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`); await admin.end(); await gotrue.close(); }
});
