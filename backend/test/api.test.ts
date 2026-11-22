import 'dotenv/config';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import sharp from 'sharp';
import { test } from 'node:test';
import { INestApplication } from '@nestjs/common';
import { DateTime } from 'luxon';
import { Pool } from 'pg';
import { createApp } from '../src/app';
import { testGoTrue } from './gotrue';
import { grantPremium } from './premium';
import { configuration } from '../src/config';
import { Database } from '../src/database';

test('HTTP API against an isolated PostgreSQL schema', async t => {
  process.env.NODE_ENV = 'test';
  const schema = `test_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: configuration().databaseUrl });
  let app: INestApplication | undefined;
  let database: Database;
  let base: string;
  const gotrue = await testGoTrue();
  const codes = gotrue.codes;
  async function startServer() {
    database = new Database({ options: `-c search_path=${schema},public` });
    app = await createApp({ database, quiet: true });
    await app.listen(0, '127.0.0.1');
    base = `${await app.getUrl()}/v1`;
  }
  async function call(path: string, method = 'GET', body?: unknown, token?: string) {
    const response = await fetch(base + path, { method, headers: { ...(body ? { 'Content-Type': 'application/json' } : {}), ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: body ? JSON.stringify(body) : undefined });
    return { status: response.status, body: await response.json() as any };
  }
  async function login(phone: string) {
    const challenge = await call('/auth/request-code', 'POST', { phone });
    assert.equal(challenge.status, 200);
    assert.equal(challenge.body.code, undefined);
    const verified = await call('/auth/verify', 'POST', { challengeId: challenge.body.challengeId.toUpperCase(), code: codes.get(phone) });
    assert.equal(verified.status, 200);
    return { ...verified.body, challengeId: challenge.body.challengeId };
  }
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await admin.connect();
    try {
      await setup.query(`SET search_path=${schema},public`);
      for (const migration of (await readdir('migrations')).filter(name => name.endsWith('.sql')).sort()) {
        await setup.query(await readFile(`migrations/${migration}`, 'utf8'));
      }
    } finally { setup.release(); }
    await startServer();
    await t.test('health and authentication boundary', async () => {
      assert.equal((await call('/health')).body.database, 'connected');
      assert.equal((await call('/workspace')).status, 401);
      const support = await call('/support');
      assert.equal(support.status, 200);
      assert.deepEqual(Object.keys(support.body).sort(), ['email', 'hours', 'pages', 'whatsapp']);
      assert.equal((await call('/workspace', 'GET', undefined, 'malformed')).status, 401);
      assert.equal((await call('/auth/request-code', 'POST', { phone: '+77012345678' })).status, 400);
    });
    const first = await login('+77000000001');
    const second = await login('+77000000002');
    await grantPremium(database!);
    await t.test('codes cannot be reused; resend cooldown is persisted', async () => {
      assert.equal((await call('/auth/verify', 'POST', { challengeId: first.challengeId, code: codes.get('+77000000001') })).status, 401);
      assert.equal((await call('/auth/request-code', 'POST', { phone: '+77000000001' })).status, 429);
    });
    const service = { id: randomUUID(), name: 'Маникюр', minutes: 60, priceMinor: 700_000, color: '#BE185D' };
    const profile = { firstName: 'Тест', lastName: 'Мастер', email: '', dateOfBirth: null, specialization: 'Маникюр', experienceIndex: null,
      city: 'Алматы', region: '', address: '', apartment: '', floor: '', entrance: '', additionalInfo: '', timezone: 'Asia/Almaty', currency: 'KZT', services: [service],
      hours: { weekdays: [0, 1, 2, 3, 4, 5, 6], start: 600, end: 1200, breakStart: 840, breakEnd: 900 } };
    assert.equal((await call('/profile', 'PUT', profile, first.token)).status, 200);
    assert.equal((await call('/profile', 'PUT', profile, second.token)).status, 200);
    const photoId = randomUUID();
    const photoBytes = await sharp({ create: { width: 2200, height: 100, channels: 3, background: '#5da282' } })
      .jpeg().withMetadata({ orientation: 6 }).toBuffer();
    const photo = { id: photoId, data: photoBytes.toString('base64') };
    async function getPhoto(id: string, token?: string) {
      return fetch(`${base}/photos/${id}`, { headers: token ? { Authorization: `Bearer ${token}` } : {} });
    }
    await t.test('photos save with profile; authenticated reads are normalized and isolated', async () => {
      const saved = await call('/profile', 'PUT', { ...profile, photos: { avatar: photo, portfolio: [] } }, first.token);
      assert.equal(saved.status, 200);
      assert.deepEqual(saved.body.profile.photos, { avatar: { id: photoId }, portfolio: [] });
      assert.equal((await getPhoto(photoId)).status, 401);
      assert.equal((await getPhoto(photoId, second.token)).status, 404);
      const response = await getPhoto(photoId, first.token);
      assert.equal(response.status, 200);
      assert.equal(response.headers.get('content-type'), 'image/jpeg');
      assert.equal(response.headers.get('cache-control'), 'private, no-store');
      const metadata = await sharp(Buffer.from(await response.arrayBuffer())).metadata();
      assert.ok(metadata.width! <= 1600 && metadata.height! <= 1600);
      assert.equal(metadata.orientation, undefined);
      assert.equal(metadata.exif, undefined);
      assert.equal((await call('/profile', 'PUT', profile, first.token)).status, 200); // Legacy client preserves the avatar.
      assert.deepEqual((await call('/workspace', 'GET', undefined, first.token)).body.master.profile.photos, { avatar: { id: photoId }, portfolio: [] });
      assert.equal((await call('/profile', 'PUT', { ...profile, photos: { avatar: { id: photoId } } }, second.token)).status, 409);
    });
    await t.test('portfolio photos from older clients are discarded', async () => {
      const diploma = { id: randomUUID(), data: photoBytes.toString('base64'), category: 'diploma' };
      const saved = await call('/profile', 'PUT', { ...profile, photos: { avatar: { id: photoId }, portfolio: [diploma] } }, first.token);
      assert.equal(saved.status, 200);
      assert.deepEqual(saved.body.profile.photos, { avatar: { id: photoId }, portfolio: [] });
      assert.equal((await getPhoto(diploma.id, first.token)).status, 404);
      // Images stored before the removal are deleted even by clients that omit photos.
      const legacy = randomUUID();
      await database.pool.query('INSERT INTO profile_photos(master_id,id,source_hash,image) SELECT master_id,$2,source_hash,image FROM profile_photos WHERE master_id=$1 AND id=$3', [first.master.id, legacy, photoId]);
      assert.equal((await call('/profile', 'PUT', profile, first.token)).status, 200);
      assert.equal((await getPhoto(legacy, first.token)).status, 404);
      assert.equal((await getPhoto(photoId, first.token)).status, 200);
    });
    await t.test('photo validation, atomic rollback and immutable IDs', async () => {
      const before = (await call('/workspace', 'GET', undefined, first.token)).body.master.profile;
      const invalid = await call('/profile', 'PUT', { ...profile, firstName: 'Must not save', photos: {
        avatar: { id: randomUUID(), data: Buffer.from('<svg/>').toString('base64') },
      } }, first.token);
      assert.equal(invalid.status, 400);
      assert.equal((await call('/profile', 'PUT', { ...profile, firstName: 'Must roll back', photos: { avatar: { id: randomUUID() } } }, first.token)).status, 409);
      assert.deepEqual((await call('/workspace', 'GET', undefined, first.token)).body.master.profile, before);
      assert.equal((await call('/profile', 'PUT', { ...profile, photos: { avatar: { ...photo, data: Buffer.alloc(1_048_577).toString('base64') } } }, first.token)).status, 400);
      const different = await sharp({ create: { width: 10, height: 10, channels: 3, background: '#ffffff' } }).png().toBuffer();
      assert.equal((await call('/profile', 'PUT', { ...profile, photos: { avatar: { ...photo, data: different.toString('base64') } } }, first.token)).status, 409);
      assert.deepEqual((await call('/workspace', 'GET', undefined, first.token)).body.master.profile, before);
    });
    await t.test('photo retry, replacement and removal persist without orphaned files', async () => {
      const count = async () => Number((await database.pool.query('SELECT count(*) FROM profile_photos WHERE master_id=$1', [first.master.id])).rows[0].count);
      const replacement = { ...photo, id: randomUUID() };
      const payload = { ...profile, photos: { avatar: replacement } };
      assert.equal((await call('/profile', 'PUT', payload, first.token)).status, 200);
      assert.equal((await call('/profile', 'PUT', payload, first.token)).status, 200);
      assert.equal(await count(), 1);
      assert.equal((await getPhoto(photoId, first.token)).status, 404);
      assert.equal((await getPhoto(replacement.id, first.token)).status, 200);
      assert.equal((await call('/profile', 'PUT', { ...profile, photos: { avatar: null } }, first.token)).status, 200);
      assert.equal(await count(), 0);
      // Leave one saved photo for the API restart test below.
      assert.equal((await call('/profile', 'PUT', { ...profile, photos: { avatar: photo } }, first.token)).status, 200);
      assert.equal(await count(), 1);
    });
    await t.test('online booking is enabled by default once a profile has services', async () => {
      const page = (await call('/workspace', 'GET', undefined, first.token)).body.bookingPage;
      assert.equal(page.enabled, true);
      assert.equal((await call('/booking-page', 'PUT', { enabled: false }, first.token)).body.enabled, false);
      assert.equal((await call('/profile', 'PUT', { ...profile, photos: { avatar: { id: photoId } } }, first.token)).status, 200);
      assert.equal((await call('/workspace', 'GET', undefined, first.token)).body.bookingPage.enabled, false); // The master's choice is kept.
      assert.equal((await call('/booking-page', 'PUT', { enabled: true }, first.token)).body.enabled, true);
    });
    await t.test('custom services belong only to the master who created them', async () => {
      const request = { requestId: randomUUID(), name: 'Уход для волос' };
      const created = await call('/custom-services', 'POST', request, first.token);
      assert.equal(created.status, 201);
      assert.equal(created.body.name, 'Уход для волос');
      assert.deepEqual((await call('/custom-services', 'POST', request, first.token)).body, created.body);
      assert.deepEqual((await call('/custom-services', 'POST', { requestId: randomUUID(), name: 'уход для волос' }, first.token)).body, created.body);
      assert.deepEqual((await call('/workspace', 'GET', undefined, first.token)).body.customServices, [created.body]);
      assert.deepEqual((await call('/workspace', 'GET', undefined, second.token)).body.customServices, []);
      assert.equal((await call(`/custom-services/${created.body.id}`, 'DELETE', undefined, second.token)).status, 404);
      const sameName = await call('/custom-services', 'POST', { requestId: randomUUID(), name: 'Уход для волос' }, second.token);
      assert.equal(sameName.status, 201);
      assert.notEqual(sameName.body.id, created.body.id);
      assert.equal((await call('/custom-services', 'POST', { requestId: randomUUID(), name: ' ' }, first.token)).status, 400);
      assert.equal((await call(`/custom-services/${created.body.id}`, 'DELETE', undefined, first.token)).status, 200);
      assert.deepEqual((await call('/workspace', 'GET', undefined, first.token)).body.customServices, []);
      assert.equal((await call(`/custom-services/${created.body.id}`, 'DELETE', undefined, first.token)).status, 404);
    });
    const contact = { id: randomUUID(), name: 'Тестовый клиент', phone: '+77000000003', note: 'Пожелание' };
    const clientRequest = { requestId: randomUUID(), client: contact };
    await t.test('client persistence, ownership and idempotency', async () => {
      assert.equal((await call('/clients', 'POST', clientRequest, first.token)).status, 201);
      assert.equal((await call('/clients', 'POST', clientRequest, first.token)).status, 201);
      assert.equal((await call('/workspace', 'GET', undefined, first.token)).body.clients.length, 1);
      assert.equal((await call('/workspace', 'GET', undefined, second.token)).body.clients.length, 0);
      assert.equal((await call('/clients', 'POST', { ...clientRequest, client: { ...contact, name: 'Changed' } }, first.token)).status, 409);
      assert.equal((await call('/clients', 'POST', { requestId: randomUUID(), client: { ...contact, id: randomUUID() } }, first.token)).status, 409);
      assert.equal((await call('/clients', 'POST', clientRequest, second.token)).status, 201); // Same phone may belong to both masters.
    });
    const day = DateTime.now().setZone('Asia/Almaty').plus({ days: 2 }).startOf('day');
    const start = day.set({ hour: 10 }).toISO()!;
    const booking = { requestId: randomUUID(), client: contact, services: [service], starts: [start], note: 'Заметка визита', remindClient: false };
    let bookingId: string;
    await t.test('two simultaneous bookings cannot occupy the same slot', async () => {
      const attempts = await Promise.all([call('/bookings', 'POST', booking, first.token), call('/bookings', 'POST', { ...booking, requestId: randomUUID() }, first.token)]);
      assert.deepEqual(attempts.map(a => a.status).sort(), [201, 409]);
      bookingId = attempts.find(a => a.status === 201)!.body.ids[0];
      assert.equal((await call('/bookings', 'POST', booking, second.token)).status, 201); // Independent calendars.
    });
    await t.test('booking retries return the same result without duplication', async () => {
      const retry = { ...booking, requestId: randomUUID(), starts: [day.set({ hour: 11 }).toISO()] };
      const a = await call('/bookings', 'POST', retry, first.token);
      const b = await call('/bookings', 'POST', retry, first.token);
      assert.equal(a.status, 201); assert.deepEqual(a.body, b.body);
    });
    await t.test('server validates work hours, regular breaks and timestamps', async () => {
      for (const hour of [9, 14, 20]) {
        assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [day.set({ hour }).toISO()] }, first.token)).status, 409);
      }
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: ['not-a-date'] }, first.token)).status, 400);
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [day.set({ hour: 12, minute: 7 }).toISO()] }, first.token)).status, 409);
    });
    await t.test('a conflicting series rolls back its earlier occurrences and new client', async () => {
      const request = { ...booking, requestId: randomUUID(), client: { ...contact, id: randomUUID(), phone: '+77000000004' }, starts: [day.set({ hour: 12 }).toISO(), start] };
      assert.equal((await call('/bookings', 'POST', request, first.token)).status, 409);
      const state = (await call('/workspace', 'GET', undefined, first.token)).body;
      assert.equal(state.events.length, 2); assert.equal(state.clients.length, 1);
    });
    await t.test('breaks share overlap protection with appointments', async () => {
      assert.equal((await call('/breaks', 'POST', { requestId: randomUUID(), start, minutes: 30 }, first.token)).status, 409);
      const breakStart = day.set({ hour: 12 }).toISO();
      assert.equal((await call('/breaks', 'POST', { requestId: randomUUID(), start: breakStart, minutes: 30 }, first.token)).status, 201);
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [breakStart] }, first.token)).status, 409);
    });
    await t.test('cancellation is scoped to the master and frees the slot', async () => {
      assert.equal((await call(`/bookings/${bookingId}/cancel`, 'PUT', {}, second.token)).status, 404);
      assert.equal((await call(`/bookings/${bookingId}/cancel`, 'PUT', {}, first.token)).status, 200);
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID() }, first.token)).status, 201);
    });
    await t.test('only finished confirmed visits can be marked as no-show and restored', async () => {
      const created = await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [day.set({ hour: 16 }).toISO()] }, first.token);
      assert.equal(created.status, 201);
      const id = created.body.ids[0];
      assert.equal((await call(`/bookings/${id}/attendance`, 'PUT', { noShow: true }, first.token)).status, 409); // Not finished yet.
      await admin.query(`UPDATE ${schema}.calendar_events SET starts_at=now()-interval '2 hours',ends_at=now()-interval '1 hour' WHERE id=$1`, [id]);
      assert.equal((await call(`/bookings/${id}/attendance`, 'PUT', { noShow: true }, second.token)).status, 404);
      assert.equal((await call(`/bookings/${id}/attendance`, 'PUT', { noShow: 'yes' }, first.token)).status, 400);
      assert.equal((await call(`/bookings/${id}/attendance`, 'PUT', { noShow: true }, first.token)).status, 200);
      const status = async () => (await call('/workspace', 'GET', undefined, first.token)).body.events.find((e: any) => e.id === id).status;
      assert.equal(await status(), 'no_show');
      assert.equal((await call(`/bookings/${id}/attendance`, 'PUT', { noShow: false }, first.token)).status, 200);
      assert.equal(await status(), 'scheduled');
      assert.equal((await call(`/bookings/${id}/cancel`, 'PUT', {}, first.token)).status, 200);
      assert.equal((await call(`/bookings/${id}/attendance`, 'PUT', { noShow: true }, first.token)).status, 409);
      await admin.query(`DELETE FROM ${schema}.calendar_events WHERE id=$1`, [id]); // Later checks count events.
    });
    await t.test('only a completed visit can have its amount changed, and every total follows it', async () => {
      const created = await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [day.set({ hour: 16 }).toISO()] }, first.token);
      assert.equal(created.status, 201);
      const id = created.body.ids[0];
      const amount = (body: unknown, token = first.token) => call(`/bookings/${id}/amount`, 'PUT', body, token);
      assert.equal((await amount({ amountMinor: 500_000 })).status, 409); // Not finished yet.
      await admin.query(`UPDATE ${schema}.calendar_events SET starts_at=now()-interval '2 hours',ends_at=now()-interval '1 hour' WHERE id=$1`, [id]);
      const event = async () => (await call('/workspace', 'GET', undefined, first.token)).body.events.find((e: any) => e.id === id);
      const booked = (await event()).services.reduce((sum: number, s: any) => sum + s.priceMinor, 0);
      const totals = async () => ({
        card: (await call(`/clients/${contact.id}`, 'GET', undefined, first.token)).body.stats.totalMinor as number,
        history: (await call('/history?period=week', 'GET', undefined, first.token)).body.stats.revenue as number,
      });
      const before = await totals();
      assert.equal((await event()).finalMinor, null);
      assert.equal((await amount({ amountMinor: 500_000 }, second.token)).status, 404);
      assert.equal((await call(`/bookings/${randomUUID()}/amount`, 'PUT', { amountMinor: 500_000 }, first.token)).status, 404);
      for (const bad of [{ amountMinor: 500_050 }, { amountMinor: -100 }, { amountMinor: 1_000_000_100 }, { amountMinor: '5000' }, {}, { amountMinor: 100, extra: 1 }]) {
        assert.equal((await amount(bad)).status, 400);
      }
      assert.deepEqual((await amount({ amountMinor: 500_000 })).body, { amountMinor: 500_000 });
      assert.equal((await event()).finalMinor, 500_000);
      const after = await totals();
      assert.equal(after.card - before.card, 500_000 - booked);
      assert.equal(after.history - before.history, 500_000 - booked);
      assert.equal((await amount({ amountMinor: 0 })).status, 200); // A free visit is allowed.
      assert.equal((await amount({ amountMinor: null })).status, 200);
      assert.equal((await event()).finalMinor, null);
      assert.deepEqual(await totals(), before);
      assert.equal((await call(`/bookings/${id}/attendance`, 'PUT', { noShow: true }, first.token)).status, 200);
      assert.equal((await amount({ amountMinor: 500_000 })).status, 409); // A no-show did not take place.
      assert.equal((await call(`/bookings/${id}/cancel`, 'PUT', {}, first.token)).status, 200);
      assert.equal((await amount({ amountMinor: 500_000 })).status, 409);
      await admin.query(`DELETE FROM ${schema}.calendar_events WHERE id=$1`, [id]); // Later checks count events.
    });
    await t.test('a personal discount is set on the client and kept by each booking', async () => {
      const discount = (body: unknown) => call(`/clients/${contact.id.toUpperCase()}/discount`, 'PUT', body, first.token);
      assert.equal((await discount({ kind: 'percent', value: 0, note: '' })).status, 400);
      assert.equal((await discount({ kind: 'amount', value: 150, note: '' })).status, 400); // Whole tenge only.
      assert.equal((await call(`/clients/${randomUUID()}/discount`, 'PUT', { kind: 'percent', value: 10, note: '' }, first.token)).status, 404);
      assert.equal((await discount({ kind: 'percent', value: 10, note: '  Свой клиент ' })).status, 200);
      const listed = (await call('/clients', 'GET', undefined, first.token)).body.items.find((c: any) => c.id === contact.id);
      assert.deepEqual(listed.discount, { kind: 'percent', value: 10, note: 'Свой клиент' });
      // Personal: 10% of 7 000 ₸ = 700 ₸; a one-off sum is capped at the visit's price.
      const other = day.plus({ days: 1 });
      const ids: string[] = [];
      const book = async (hour: number, extra: object) => {
        const created = await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [other.set({ hour }).toISO()], ...extra }, first.token);
        assert.equal(created.status, 201);
        ids.push(created.body.ids[0]);
        return (await call('/workspace', 'GET', undefined, first.token)).body.events.find((e: any) => e.id === created.body.ids[0]);
      };
      const personal = await book(10, { discount: { source: 'personal' } });
      assert.deepEqual(personal.discount, { kind: 'percent', value: 10, source: 'personal', amountMinor: 70_000 });
      const capped = await book(11, { discount: { source: 'custom', kind: 'amount', value: 9_000_000 } });
      assert.equal(capped.discount.amountMinor, 700_000);
      assert.equal((await book(12, {})).discount, null);
      // Removing the client's discount leaves existing bookings as they were.
      assert.equal((await call(`/clients/${contact.id}/discount`, 'DELETE', undefined, first.token)).status, 200);
      assert.equal((await call('/clients', 'GET', undefined, first.token)).body.items.find((c: any) => c.id === contact.id).discount, null);
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [other.set({ hour: 13 }).toISO()], discount: { source: 'personal' } }, first.token)).status, 409);
      assert.equal((await call('/workspace', 'GET', undefined, first.token)).body.events.find((e: any) => e.id === personal.id).discount.amountMinor, 70_000);
      // Totals count what was paid: 7 000 + 7 000 + 7 000 − 700 − 7 000.
      const before = (await call(`/clients/${contact.id}`, 'GET', undefined, first.token)).body.stats.totalMinor;
      await admin.query(`UPDATE ${schema}.calendar_events SET starts_at=starts_at-interval '6 days',ends_at=ends_at-interval '6 days' WHERE id=ANY($1)`, [ids]);
      const after = (await call(`/clients/${contact.id}`, 'GET', undefined, first.token)).body.stats.totalMinor;
      assert.equal(after - before, 3 * 700_000 - 70_000 - 700_000);
      await admin.query(`DELETE FROM ${schema}.calendar_events WHERE id=ANY($1)`, [ids]); // Later checks count events.
    });
    await t.test('promotions are created, edited, stopped and deleted; bookings keep their discount', async () => {
      const other = day.plus({ days: 1 });
      const period = { startsOn: other.toISODate(), endsOn: other.plus({ days: 2 }).toISODate() };
      assert.equal((await call('/promotions', 'POST', { name: '', kind: 'percent', value: 15, ...period }, first.token)).status, 400);
      assert.equal((await call('/promotions', 'POST', { name: 'x', kind: 'percent', value: 15, startsOn: period.endsOn, endsOn: period.startsOn }, first.token)).status, 400);
      assert.equal((await call('/promotions', 'POST', { name: 'x', kind: 'percent', value: 15, startsOn: '2026-02-28', endsOn: '2026-02-31' }, first.token)).status, 400);
      assert.equal((await call('/promotions', 'POST', { name: 'x', kind: 'percent', value: 15, startsOn: '2026-13-01', endsOn: '2026-13-02' }, first.token)).status, 400);
      const created = await call('/promotions', 'POST', { name: 'Осень', kind: 'percent', value: 15, ...period }, first.token);
      assert.equal(created.status, 201);
      const id = created.body.id;
      assert.equal((await call(`/promotions/${id.toUpperCase()}`, 'PUT', { name: 'Осеннее предложение', kind: 'amount', value: 200_000, ...period }, first.token)).status, 200);
      const listed = (await call('/promotions', 'GET', undefined, first.token)).body;
      assert.ok(listed.today);
      assert.deepEqual(listed.items[0], { id, name: 'Осеннее предложение', kind: 'amount', value: 200_000, ...period, stopped: false });
      assert.equal((await call('/promotions', 'GET', undefined, second.token)).body.items.length, 0); // Its own promotions only.
      // Booked with the promotion; a visit outside its dates is refused.
      const booked = await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [other.set({ hour: 10 }).toISO()], discount: { source: 'promotion', id: id.toUpperCase() } }, first.token);
      assert.equal(booked.status, 201);
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [day.set({ hour: 7 }).toISO()], discount: { source: 'promotion', id } }, first.token)).status, 409);
      const event = async () => (await call('/workspace', 'GET', undefined, first.token)).body.events.find((e: any) => e.id === booked.body.ids[0]);
      assert.deepEqual((await event()).discount, { kind: 'amount', value: 200_000, source: 'promotion', amountMinor: 200_000, label: 'Осеннее предложение' });
      // Stopped promotions can't be used; deleting it keeps the booking's discount.
      assert.equal((await call(`/promotions/${id}/stop`, 'PUT', {}, first.token)).body.stopped, true);
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [other.set({ hour: 12 }).toISO()], discount: { source: 'promotion', id } }, first.token)).status, 409);
      assert.equal((await call(`/promotions/${id}`, 'DELETE', undefined, second.token)).status, 404);
      assert.equal((await call(`/promotions/${id}`, 'DELETE', undefined, first.token)).status, 200);
      assert.equal((await event()).discount.label, 'Осеннее предложение');
      await admin.query(`DELETE FROM ${schema}.calendar_events WHERE id=$1`, [booked.body.ids[0]]); // Later checks count events.
    });
    await t.test('monthly report: money, visits, load, clients and top services, for one master only', async () => {
      const master = (phone: string) => admin.query(`SELECT id FROM ${schema}.masters WHERE phone=$1`, [phone]).then(result => result.rows[0].id as string);
      const [ownerId, otherId] = [await master('+77000000001'), await master('+77000000002')];
      const clientIds = [randomUUID(), randomUUID(), randomUUID()];
      for (const [index, id] of clientIds.entries()) {
        await admin.query(`INSERT INTO ${schema}.clients(id,master_id,name,phone) VALUES($1,$2,$3,$4)`, [id, ownerId, `Отчёт ${index}`, `+7700555000${index}`]);
      }
      const strangerClient = randomUUID();
      await admin.query(`INSERT INTO ${schema}.clients(id,master_id,name,phone) VALUES($1,$2,'Чужой','+77005559999')`, [strangerClient, otherId]);
      const eventIds: string[] = [];
      const add = async (masterId: string, clientId: string, start: string, status: string, priceMinor = 700_000, discountMinor = 0) => {
        const id = randomUUID();
        eventIds.push(id);
        await admin.query(`INSERT INTO ${schema}.calendar_events(id,master_id,kind,client_id,starts_at,ends_at,services,status,discount_minor)
          VALUES($1,$2,'booking',$3,$4::timestamptz,$4::timestamptz+interval '1 hour',$5::jsonb,$6,$7)`,
          [id, masterId, clientId, start, JSON.stringify([{ ...service, priceMinor }]), status, discountMinor]);
      };
      const [regular, fresh, absent] = clientIds as [string, string, string];
      await add(ownerId, regular, '2024-03-15T07:00:00Z', 'scheduled', 400_000);        // March: this client's first visit.
      await add(ownerId, regular, '2024-05-06T11:00:00Z', 'scheduled', 700_000, 100_000); // Monday, 16:00 in Almaty.
      await add(ownerId, fresh, '2024-05-13T11:30:00Z', 'scheduled');                   // Monday again: the fullest slot.
      await add(ownerId, fresh, '2024-05-20T11:00:00Z', 'scheduled');                   // A client counts once.
      await add(ownerId, fresh, '2024-04-30T19:30:00Z', 'scheduled', 100_000);          // 00:30 on May 1 in Almaty.
      await add(ownerId, absent, '2024-05-21T11:00:00Z', 'no_show', 300_000);
      await add(ownerId, absent, '2024-05-22T11:00:00Z', 'cancelled', 900_000);
      await add(otherId, strangerClient, '2024-05-07T11:00:00Z', 'scheduled', 9_900_000); // Another master's visit.
      const breakId = randomUUID();
      eventIds.push(breakId);
      await admin.query(`INSERT INTO ${schema}.calendar_events(id,master_id,kind,starts_at,ends_at) VALUES($1,$2,'break','2024-05-06T13:00:00Z','2024-05-06T14:00:00Z')`, [breakId, ownerId]);
      const report = async (month: string, token = first.token) => (await call(`/reports/month?month=${month}`, 'GET', undefined, token)).body;
      const may = await report('2024-05');
      assert.equal(may.month, '2024-05');
      assert.equal(may.incomeMinor, 600_000 + 700_000 + 700_000 + 100_000);
      assert.deepEqual([may.expensesMinor, may.profitMinor], [0, may.incomeMinor]);
      assert.equal(may.previousIncomeMinor, 0);
      assert.deepEqual(may.trend.map((row: any) => row.month), ['2023-12', '2024-01', '2024-02', '2024-03', '2024-04', '2024-05']);
      assert.deepEqual(may.trend.map((row: any) => row.incomeMinor), [0, 0, 0, 400_000, 0, may.incomeMinor]);
      assert.deepEqual(may.visits, { done: 4, cancelled: 1, noShow: 1, averageMinor: 525_000, noShowLossMinor: 300_000 });
      assert.deepEqual(may.load.weekdays, [3, 0, 1, 0, 0, 0, 0]); // May 1, 2024 is a Wednesday.
      assert.deepEqual(may.load.busiest, { weekday: 0, startHour: 16, endHour: 19 });
      assert.deepEqual(may.clients, { new: 1, returning: 1, lapsed: null }); // Not the current month.
      assert.deepEqual(may.topServices.map((row: any) => [row.name, row.count, row.totalMinor, row.color]), [['Маникюр', 4, 2_200_000, '#BE185D']]);
      assert.equal((await report('2024-03')).clients.new, 1);
      // A completed visit's amount set by the master replaces services minus discount (600 000 → 450 000).
      await admin.query(`UPDATE ${schema}.calendar_events SET final_minor=450000 WHERE id=$1`, [eventIds[1]]);
      assert.equal((await report('2024-05')).incomeMinor, may.incomeMinor - 150_000);
      await admin.query(`UPDATE ${schema}.calendar_events SET final_minor=NULL WHERE id=$1`, [eventIds[1]]);
      const strangers = await report('2024-05', second.token);
      assert.deepEqual([strangers.incomeMinor, strangers.visits.done, strangers.clients.new], [9_900_000, 1, 1]);
      assert.equal(strangers.topServices[0].count, 1);
      await call('/expenses', 'POST', { amountMinor: 250_000, category: 'tools', spentOn: '2024-05-10', note: '', repeat: 'none' }, first.token).then(result => assert.equal(result.status, 201));
      const spent = await report('2024-05');
      assert.deepEqual([spent.expensesMinor, spent.profitMinor], [250_000, may.incomeMinor - 250_000]);
      const expense = (await call('/expenses?month=2024-05', 'GET', undefined, first.token)).body.items[0];
      assert.equal((await call(`/expenses/${expense.id}`, 'DELETE', undefined, first.token)).status, 200);
      const now = (await report(DateTime.now().setZone('Asia/Almaty').toFormat('yyyy-MM')));
      assert.equal(typeof now.clients.lapsed, 'number');
      assert.equal((await call('/reports/month', 'GET', undefined, first.token)).body.month, now.month);
      assert.equal((await call('/reports/month?month=2024-13', 'GET', undefined, first.token)).status, 400);
      assert.equal((await call('/reports/month')).status, 401);
      await admin.query(`DELETE FROM ${schema}.calendar_events WHERE id=ANY($1)`, [eventIds]); // Later checks count events.
      await admin.query(`DELETE FROM ${schema}.clients WHERE id=ANY($1)`, [[...clientIds, strangerClient]]);
    });
    await t.test('expenses: month totals, monthly repeats, stopping, editing and deleting', async () => {
      const expense = { amountMinor: 1_850_000, category: 'materials', spentOn: '2025-03-10', note: '  Гель-лаки, 5 шт.  ', repeat: 'none' };
      for (const bad of [{ ...expense, amountMinor: 0 }, { ...expense, amountMinor: 1_850_050 }, { ...expense, amountMinor: 1_000_000_100 },
        { ...expense, category: 'food' }, { ...expense, spentOn: '2025-02-30' }, { ...expense, note: 'x'.repeat(201) }, { ...expense, repeat: 'stopped' },
        { ...expense, spentOn: DateTime.now().setZone('Asia/Almaty').plus({ days: 2 }).toISODate() }, { ...expense, extra: 1 }])
        assert.equal((await call('/expenses', 'POST', bad, first.token)).status, 400, JSON.stringify(bad));
      const created = await call('/expenses', 'POST', expense, first.token);
      assert.equal(created.status, 201);
      assert.deepEqual({ ...created.body, id: undefined }, { id: undefined, amountMinor: 1_850_000, category: 'materials', note: 'Гель-лаки, 5 шт.', spentOn: '2025-03-10', repeatMonthly: false, stoppedOn: null });
      // Rent on the 31st: February gets the 28th, and months before it started get nothing.
      const rent = (await call('/expenses', 'POST', { amountMinor: 12_000_000, category: 'rent', spentOn: '2025-01-31', note: 'Аренда кресла', repeat: 'monthly' }, first.token)).body;
      await call('/expenses', 'POST', { amountMinor: 240_000, category: 'transport', spentOn: '2025-03-10', note: '', repeat: 'none' }, first.token);
      const month = async (value: string, token = first.token) => (await call(`/expenses?month=${value}`, 'GET', undefined, token)).body;
      assert.deepEqual((await month('2024-12')).items, []);
      assert.deepEqual((await month('2025-02')).items.map((item: any) => [item.category, item.occursOn]), [['rent', '2025-02-28']]);
      const march = await month('2025-03');
      assert.equal(march.month, '2025-03');
      assert.ok(march.today);
      assert.equal(march.totalMinor, 12_000_000 + 1_850_000 + 240_000);
      assert.deepEqual(march.categories, [{ category: 'rent', totalMinor: 12_000_000 }, { category: 'materials', totalMinor: 1_850_000 }, { category: 'transport', totalMinor: 240_000 }]);
      // Newest day first; within a day, the one added last first.
      assert.deepEqual(march.items.map((item: any) => [item.category, item.occursOn]), [['rent', '2025-03-31'], ['transport', '2025-03-10'], ['materials', '2025-03-10']]);
      assert.equal((await call('/expenses?month=2025-13', 'GET', undefined, first.token)).status, 400);
      assert.equal((await month('2025-03', second.token)).items.length, 0); // Its own expenses only.
      const missing = await call(`/expenses/${rent.id}`, 'PUT', { ...expense, repeat: 'none' }, second.token);
      assert.deepEqual([missing.status, missing.body.key], [404, 'expenses.errorNotFound']); // The apps show it in the master's language.
      const future = await call('/expenses', 'POST', { ...expense, spentOn: DateTime.now().setZone('Asia/Almaty').plus({ days: 2 }).toISODate() }, first.token);
      assert.equal(future.body.key, 'expenses.errorFutureDate');
      assert.equal((await call('/expenses', 'POST', { ...expense, repeat: 'stopped' }, first.token)).body.key, 'expenses.errorStopNew');
      assert.equal((await call('/expenses', 'POST', { ...expense, amountMinor: 0 }, first.token)).body.key, undefined);
      assert.equal((await call(`/expenses/${rent.id}/stop`, 'PUT', {}, second.token)).status, 404);
      assert.equal((await call(`/expenses/${rent.id}`, 'DELETE', undefined, second.token)).status, 404);
      assert.equal((await call(`/expenses/${created.body.id}/stop`, 'PUT', {}, first.token)).status, 404); // Not a monthly one.
      assert.equal((await call(`/expenses/${created.body.id}`, 'PUT', { ...expense, repeat: 'stopped' }, first.token)).status, 404);
      // Stopping keeps the current month and every month before it.
      const current = march.today.slice(0, 7);
      const next = DateTime.fromISO(march.today).plus({ months: 1 }).toFormat('yyyy-MM');
      const stopped = await call(`/expenses/${rent.id.toUpperCase()}/stop`, 'PUT', {}, first.token);
      assert.equal(stopped.body.stoppedOn, march.today);
      assert.equal((await month(current)).items.filter((item: any) => item.id === rent.id).length, 1);
      assert.equal((await month(next)).items.length, 0);
      // Editing keeps it stopped; switching repeating back on resumes it; editing changes every month.
      const edit = { amountMinor: 13_000_000, category: 'rent', spentOn: '2025-01-31', note: 'Аренда', repeat: 'stopped' };
      assert.equal((await call(`/expenses/${rent.id}`, 'PUT', edit, first.token)).body.stoppedOn, march.today);
      assert.equal((await month(next)).items.length, 0);
      // Moving the first day past the stop day moves the stop with it, so the expense still has its month.
      const stoppedRent = { ...edit, spentOn: '2025-03-15', repeat: 'stopped' };
      await admin.query(`UPDATE ${schema}.expenses SET stopped_on='2025-02-10' WHERE id=$1`, [rent.id]);
      assert.equal((await call(`/expenses/${rent.id}`, 'PUT', stoppedRent, first.token)).body.stoppedOn, '2025-03-15');
      assert.deepEqual((await month('2025-03')).items.filter((item: any) => item.id === rent.id).map((item: any) => item.occursOn), ['2025-03-15']);
      assert.equal((await month('2025-04')).items.filter((item: any) => item.id === rent.id).length, 0);
      assert.equal((await call(`/expenses/${rent.id}`, 'PUT', { ...edit, repeat: 'monthly' }, first.token)).body.stoppedOn, null);
      assert.equal((await month(next)).items[0].amountMinor, 13_000_000);
      assert.equal((await month('2025-02')).items[0].note, 'Аренда');
      // Deleting a monthly expense removes it from every month.
      assert.equal((await call(`/expenses/${rent.id}`, 'DELETE', undefined, first.token)).status, 200);
      assert.deepEqual((await month('2025-03')).categories.map((item: any) => item.category), ['materials', 'transport']);
      assert.equal((await call(`/expenses/${rent.id}`, 'DELETE', undefined, first.token)).status, 404);
      assert.equal((await month('2025-02')).items.length, 0);
    });
    await t.test('a break after the visit blocks its time and leaves with the booking', async () => {
      const slot = day.set({ hour: 19 });
      const created = await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [slot.toISO()], bufferMinutes: 15 }, first.token);
      assert.equal(created.status, 201);
      const id = created.body.ids[0];
      const events = async () => (await call('/workspace', 'GET', undefined, first.token)).body.events;
      const pause = (await events()).find((e: any) => e.parentId === id);
      assert.equal(pause.kind, 'break');
      assert.equal(Date.parse(pause.start), slot.plus({ minutes: 60 }).toMillis());
      assert.equal(Date.parse(pause.end), slot.plus({ minutes: 75 }).toMillis());
      // Right after the visit is taken by the break; a quarter later is free again.
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [slot.plus({ minutes: 60 }).toISO()] }, first.token)).status, 409);
      const starts = (await call(`/availability?day=${slot.toISODate()}&minutes=60`, 'GET', undefined, first.token)).body.starts.map((s: string) => Date.parse(s));
      assert.ok(!starts.includes(slot.plus({ minutes: 60 }).toMillis()));
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [day.set({ hour: 7 }).toISO()], bufferMinutes: 7 }, first.token)).status, 400);
      assert.equal((await call(`/bookings/${id}/cancel`, 'PUT', {}, first.token)).status, 200);
      assert.equal((await events()).filter((e: any) => e.parentId === id).length, 0);
      // Restoring the booking brings its break back.
      assert.equal((await call(`/bookings/${id}/restore`, 'PUT', {}, first.token)).status, 200);
      const back = (await events()).filter((e: any) => e.parentId === id);
      assert.equal(back.length, 1);
      assert.equal(Date.parse(back[0].end), slot.plus({ minutes: 75 }).toMillis());
      // If the break's time was taken meanwhile, the restore is refused as a whole.
      assert.equal((await call(`/bookings/${id}/cancel`, 'PUT', {}, first.token)).status, 200);
      const taker = randomUUID(); // After working hours, so placed directly.
      await admin.query(`INSERT INTO ${schema}.calendar_events(id,master_id,kind,starts_at,ends_at)
        SELECT $1,master_id,'break',$2,$3 FROM ${schema}.calendar_events WHERE id=$4`, [taker, slot.plus({ minutes: 60 }).toISO(), slot.plus({ minutes: 70 }).toISO(), id]);
      assert.equal((await call(`/bookings/${id}/restore`, 'PUT', {}, first.token)).status, 409);
      assert.equal((await events()).find((e: any) => e.id === id).status, 'cancelled');
      await admin.query(`DELETE FROM ${schema}.calendar_events WHERE id=ANY($1)`, [[id, taker]]); // Later checks count events.
    });
    await t.test('the visit note is edited separately from the client comment, never on cancelled visits', async () => {
      const created = await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [day.set({ hour: 18 }).toISO()], note: 'Стрижка до плеч' }, first.token);
      assert.equal(created.status, 201);
      const id = created.body.ids[0];
      await admin.query(`UPDATE ${schema}.calendar_events SET customer_note='Можно пораньше?' WHERE id=$1`, [id]);
      const event = async () => (await call('/workspace', 'GET', undefined, first.token)).body.events.find((e: any) => e.id === id);
      assert.equal((await event()).note, 'Стрижка до плеч'); // The client's words stay apart.
      assert.equal((await event()).customerNote, 'Можно пораньше?');
      const saved = await call(`/bookings/${id.toUpperCase()}/note`, 'PUT', { note: '  Формула: 7.1 + 8.1\nВ следующий раз: чёлку короче ' }, first.token);
      assert.equal(saved.status, 200);
      assert.equal((await event()).note, 'Формула: 7.1 + 8.1\nВ следующий раз: чёлку короче');
      assert.equal((await call(`/bookings/${id}/note`, 'PUT', { note: 'x' }, second.token)).status, 404);
      assert.equal((await call(`/bookings/${id}/note`, 'PUT', { note: 'x'.repeat(4001) }, first.token)).status, 400);
      assert.equal((await call(`/bookings/${id}/note`, 'PUT', { note: '' }, first.token)).status, 200);
      assert.equal((await event()).note, '');
      assert.equal((await call(`/bookings/${id}/cancel`, 'PUT', {}, first.token)).status, 200);
      assert.equal((await call(`/bookings/${id}/note`, 'PUT', { note: 'x' }, first.token)).status, 409);
      await admin.query(`DELETE FROM ${schema}.calendar_events WHERE id=$1`, [id]); // Later checks count events.
    });
    await t.test('a cancelled future booking is restored only while its time is free', async () => {
      const slot = day.set({ hour: 17 }).toISO();
      const created = await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [slot] }, first.token);
      assert.equal(created.status, 201);
      const id = created.body.ids[0];
      assert.equal((await call(`/bookings/${id}/restore`, 'PUT', {}, first.token)).status, 200); // Already active: no-op.
      assert.equal((await call(`/bookings/${id}/cancel`, 'PUT', {}, first.token)).status, 200);
      assert.equal((await call(`/bookings/${id}/restore`, 'PUT', {}, second.token)).status, 404);
      const taken = await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [slot] }, first.token);
      assert.equal(taken.status, 201);
      assert.equal((await call(`/bookings/${id}/restore`, 'PUT', {}, first.token)).status, 409);
      assert.equal((await call(`/bookings/${taken.body.ids[0]}/cancel`, 'PUT', {}, first.token)).status, 200);
      assert.equal((await call(`/bookings/${id}/restore`, 'PUT', {}, first.token)).status, 200);
      const status = (await call('/workspace', 'GET', undefined, first.token)).body.events.find((e: any) => e.id === id).status;
      assert.equal(status, 'scheduled');
      await admin.query(`UPDATE ${schema}.calendar_events SET status='cancelled',starts_at=now()-interval '2 hours',ends_at=now()-interval '1 hour' WHERE id=$1`, [id]);
      assert.equal((await call(`/bookings/${id}/restore`, 'PUT', {}, first.token)).status, 409); // Past.
      await admin.query(`DELETE FROM ${schema}.calendar_events WHERE id = ANY($1)`, [[id, taken.body.ids[0]]]); // Later checks count events.
    });
    await t.test('closed days block new visits without deleting existing visits', async () => {
      assert.equal((await call(`/closed-days/${day.toISODate()}`, 'PUT', { closed: true }, first.token)).status, 200);
      assert.equal((await call(`/availability?day=${day.toISODate()}&minutes=60`, 'GET', undefined, first.token)).body.starts.length, 0);
      const state = (await call('/workspace', 'GET', undefined, first.token)).body;
      assert.equal(state.events.filter((e: any) => e.status === 'scheduled').length, 3);
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [day.set({ hour: 16 }).toISO()] }, first.token)).status, 409);
      await call(`/closed-days/${day.toISODate()}`, 'PUT', { closed: false }, first.token);
      const availability = (await call(`/availability?day=${day.toISODate()}&minutes=60`, 'GET', undefined, first.token)).body.starts;
      assert.ok(availability.includes(day.set({ hour: 16 }).toISO()));
    });
    await t.test('per-weekday hours override the default range', async () => {
      const weekday = day.weekday - 1;
      const custom = { ...profile, photos: { avatar: { id: photoId } }, hours: { ...profile.hours, days: [{ weekday, start: 720, end: 1080 }] } };
      assert.equal((await call('/profile', 'PUT', custom, first.token)).status, 200);
      const starts = (await call(`/availability?day=${day.toISODate()}&minutes=60`, 'GET', undefined, first.token)).body.starts;
      assert.ok(!starts.includes(day.set({ hour: 11 }).toISO()) && starts.includes(day.set({ hour: 16 }).toISO()));
      assert.ok(!starts.includes(day.set({ hour: 17, minute: 30 }).toISO()));
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [day.set({ hour: 18 }).toISO()] }, first.token)).status, 409);
      const otherDay = day.plus({ days: 1 });
      assert.ok((await call(`/availability?day=${otherDay.toISODate()}&minutes=60`, 'GET', undefined, first.token)).body.starts.includes(otherDay.set({ hour: 10 }).toISO()));
      const duplicate = { ...custom, hours: { ...custom.hours, days: [{ weekday, start: 720, end: 1080 }, { weekday, start: 600, end: 700 }] } };
      assert.equal((await call('/profile', 'PUT', duplicate, first.token)).status, 400);
      assert.equal((await call('/profile', 'PUT', { ...custom, hours: { ...custom.hours, days: [{ weekday, start: 900, end: 800 }] } }, first.token)).status, 400);
      assert.equal((await call('/profile', 'PUT', { ...profile, photos: { avatar: { id: photoId } } }, first.token)).status, 200);
    });
    await t.test('notification pages are client actions, newest first, and stay private', async () => {
      const customerId = randomUUID();
      const pendingId = randomUUID();
      const cancelled = [randomUUID(), randomUUID(), randomUUID()];
      const silentId = randomUUID();
      const eventIds = [pendingId, ...cancelled, silentId];
      const notes = [randomUUID(), randomUUID(), randomUUID(), randomUUID()];
      try {
        await admin.query(`INSERT INTO ${schema}.customers(id,phone) VALUES($1,$2)`, [customerId, '+77009990001']);
        await admin.query(`INSERT INTO ${schema}.calendar_events(id,master_id,kind,client_id,starts_at,ends_at,status,booked_by_customer_id)
          VALUES($1,$2,'booking',$3,'2031-04-04T10:00:00+05',$4,'pending',$5),
                 ($6,$2,'booking',$3,'2031-04-03T10:00:00+05',$4,'cancelled',$5),
                 ($7,$2,'booking',$3,'2031-04-02T10:00:00+05',$4,'cancelled',$5),
                 ($8,$2,'booking',$3,'2031-04-01T10:00:00+05',$4,'cancelled',$5),
                 ($9,$2,'booking',$3,'2031-04-05T10:00:00+05','2031-04-05T11:00:00+05','cancelled',NULL)`,
          [pendingId, first.master.id, contact.id, '2031-04-04T11:00:00+05', customerId, cancelled[0], cancelled[1], cancelled[2], silentId]);
        await admin.query(`INSERT INTO ${schema}.notifications(id,master_id,event_id,kind,created_at) VALUES
          ($1,$2,$3,'booking_request','2031-05-04T10:00:00Z'),
          ($4,$2,$5,'request_cancelled','2031-05-03T10:00:00Z'),
          ($6,$2,$7,'booking_cancelled','2031-05-02T10:00:00Z'),
          ($8,$2,$9,'booking_cancelled','2031-05-02T10:00:00Z')`,
          [notes[0], first.master.id, pendingId, notes[1], cancelled[0], notes[2], cancelled[1], notes[3], cancelled[2]]);
        assert.equal((await call('/notifications')).status, 401);
        assert.equal((await call('/notifications?limit=0', 'GET', undefined, first.token)).status, 400);
        assert.equal((await call('/notifications?limit=51', 'GET', undefined, first.token)).status, 400);
        assert.equal((await call('/notifications?filter=other', 'GET', undefined, first.token)).status, 400);
        assert.equal((await call('/notifications?cursor=not-a-cursor', 'GET', undefined, first.token)).status, 400);
        const collected: Array<{ id: string; kind: string; readAt: string | null; event: { id: string; status: string; clientName: string } }> = [];
        const cursors = new Set<string>();
        let cursor: string | null = null;
        for (let page = 0; page < 10; page++) {
          const path = '/notifications?limit=2' + (cursor ? `&cursor=${encodeURIComponent(cursor)}` : '');
          const response = await call(path, 'GET', undefined, first.token);
          assert.equal(response.status, 200);
          assert.equal(response.body.unreadCount, 4 - page * 2);
          assert.ok(response.body.items.every((item: { readAt: string | null }) => item.readAt == null));
          assert.ok(response.body.pendingCount >= 1);
          assert.ok(response.body.items.length <= 2);
          collected.push(...response.body.items);
          if (!response.body.nextCursor) { cursor = null; break; }
          assert.equal(cursors.has(response.body.nextCursor), false);
          cursors.add(response.body.nextCursor);
          cursor = response.body.nextCursor;
        }
        assert.equal(cursor, null);
        const firstItem = collected[0];
        assert.ok(firstItem);
        assert.equal(firstItem.id, notes[0]);
        assert.equal(firstItem.kind, 'booking_request');
        assert.equal(firstItem.event.id, pendingId);
        assert.equal(firstItem.event.status, 'pending');
        assert.equal(firstItem.event.clientName, contact.name);
        assert.equal(firstItem.readAt, null);
        assert.equal(new Set(collected.map(item => item.id)).size, 4);
        assert.equal(collected.some(item => item.event.id === silentId), false);
        assert.deepEqual(collected.map(item => item.kind + ':' + item.event.id).sort(), [
          'booking_request:' + pendingId, 'request_cancelled:' + cancelled[0], 'booking_cancelled:' + cancelled[1], 'booking_cancelled:' + cancelled[2],
        ].sort());
        const repeated = await call('/notifications?limit=2', 'GET', undefined, first.token);
        assert.deepEqual(repeated.body.items.map((item: { id: string }) => item.id), collected.slice(0, 2).map(item => item.id));
        assert.ok(repeated.body.items.every((item: { readAt: string | null }) => item.readAt));
        assert.equal(repeated.body.unreadCount, 0);
        const requests = await call('/notifications?filter=requests', 'GET', undefined, first.token);
        assert.deepEqual(requests.body.items.map((item: { id: string }) => item.id), [notes[0]]);
        assert.equal(requests.body.nextCursor, null);
        const cancellations = await call('/notifications?filter=cancellations&limit=2', 'GET', undefined, first.token);
        assert.equal(cancellations.body.items.length, 2);
        assert.ok(cancellations.body.items.every((item: { kind: string }) => item.kind !== 'booking_request'));
        assert.equal((await call('/notifications', 'GET', undefined, second.token)).body.items.length, 0);
        assert.equal((await call('/notifications', 'GET', undefined, second.token)).body.unreadCount, 0);
      } finally {
        await admin.query(`DELETE FROM ${schema}.notifications WHERE id = ANY($1)`, [notes]);
        await admin.query(`DELETE FROM ${schema}.calendar_events WHERE id = ANY($1)`, [eventIds]);
        await admin.query(`DELETE FROM ${schema}.customers WHERE id=$1`, [customerId]);
      }
    });
    await t.test('history pages preserve ties, filters and totals', async () => {
      const ids = Array.from({ length: 45 }, () => randomUUID());
      try {
        for (const [i, id] of ids.entries()) {
          await admin.query(`INSERT INTO ${schema}.calendar_events(id,master_id,kind,client_id,starts_at,ends_at,status,services)
            VALUES($1,$2,'booking',$3,date_trunc('day',now())-interval '3 days'+$6::int*interval '1 hour',date_trunc('day',now())-interval '3 days'+($6::int+1)*interval '1 hour',$4,$5)`,
            [id, first.master.id, contact.id, i < 40 ? 'scheduled' : 'cancelled', JSON.stringify([{ id: randomUUID(), name: 'History', minutes: 60, priceMinor: 12300 }]), i < 40 ? i : 0]);
        }
        const firstPage = await call('/history?period=week&limit=20', 'GET', undefined, first.token);
        assert.equal(firstPage.status, 200);
        assert.equal(firstPage.body.items.length, 20);
        assert.ok(firstPage.body.nextCursor);
        assert.ok(firstPage.body.stats.done >= 40);
        assert.ok(firstPage.body.stats.revenue >= 40 * 12300);
        const found = new Set<string>();
        let cursor: string | null = null;
        do {
          const page = await call('/history?period=week&limit=20' + (cursor ? '&cursor=' + cursor : ''), 'GET', undefined, first.token);
          for (const item of page.body.items) { assert.ok(!found.has(item.id)); found.add(item.id); }
          assert.deepEqual(page.body.stats, firstPage.body.stats);
          cursor = page.body.nextCursor;
        } while (cursor);
        assert.ok(ids.every(id => found.has(id)));
        const cancelled = await call('/history?period=week&filter=cancelled', 'GET', undefined, first.token);
        assert.ok(cancelled.body.items.every((item: { status: string }) => item.status === 'cancelled'));
        assert.deepEqual(cancelled.body.stats, firstPage.body.stats);
        assert.equal((await call('/history', 'GET', undefined, second.token)).body.items.length, 0);
        for (const query of ['limit=0', 'limit=51', 'cursor=bad', 'period=bad', 'filter=bad']) {
          assert.equal((await call('/history?' + query, 'GET', undefined, first.token)).status, 400);
        }
      } finally {
        await admin.query(`DELETE FROM ${schema}.calendar_events WHERE master_id=$1 AND id=ANY($2::uuid[])`, [first.master.id, ids]);
      }
    });
    await t.test('opening the app reads today, dots and one day instead of the whole calendar', async () => {
      const visitDay = day.plus({ days: 12 });
      const visitStart = visitDay.set({ hour: 10 }).toISO()!;
      const created = await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), starts: [visitStart] }, first.token);
      assert.equal(created.status, 201);
      const visitId = created.body.ids[0];
      const home = await call('/home', 'GET', undefined, first.token);
      assert.equal(home.status, 200);
      assert.equal(home.body.master.profile.firstName, 'Тест');
      assert.equal(home.body.events.some((event: { id: string }) => event.id === visitId), false);
      const marks = await call('/marked-days', 'GET', undefined, first.token);
      assert.equal(marks.status, 200);
      assert.ok(marks.body.days.includes(visitDay.toISODate()));
      const one = await call(`/days/${visitDay.toISODate()}`, 'GET', undefined, first.token);
      assert.ok(one.body.events.some((event: { id: string }) => event.id === visitId));
      const people = await call('/clients', 'GET', undefined, first.token);
      assert.equal(people.body.items.length >= 1, true);
      assert.equal(typeof people.body.items[0].visitCount, 'number');
      const slots = await call(`/availability?day=${visitDay.toISODate()}&minutes=60`, 'GET', undefined, first.token);
      assert.equal(slots.body.starts.some((value: string) => Date.parse(value) === Date.parse(visitStart)), false);
    });
    await t.test('client groups follow completed visits and the master\'s thresholds', async () => {
      const ids: string[] = [randomUUID(), randomUUID(), randomUUID(), randomUUID()];
      const visit = (id: string, daysAgo: number, status = 'scheduled') => admin.query(
        `INSERT INTO ${schema}.calendar_events(id,master_id,kind,client_id,starts_at,ends_at,status,services)
         VALUES($1,$2,'booking',$3,now()-$4::int*interval '1 day'-interval '2 hours',now()-$4::int*interval '1 day'-interval '1 hour',$5,'[]')`,
        [id, first.master.id, contact.id, daysAgo, status]);
      try {
        const initial = await call('/client-groups', 'GET', undefined, first.token);
        assert.equal(initial.status, 200);
        assert.deepEqual(initial.body.settings, { newDays: 30, regularVisits: 3, regularDays: 90, lapsedDays: 60 });
        assert.deepEqual(initial.body.defaults, initial.body.settings);
        // A cancellation and a no-show do not count; three completed visits in 90 days make a regular.
        await visit(ids[0]!, 10); await visit(ids[1]!, 40); await visit(ids[2]!, 70, 'cancelled'); await visit(ids[3]!, 80, 'no_show');
        let people = await call('/clients', 'GET', undefined, first.token);
        let row = people.body.items.find((item: { id: string }) => item.id === contact.id);
        assert.equal(row.visitCount, 2);
        assert.equal(row.group, null); // Two visits: neither new (first 40 days ago) nor regular.
        await admin.query(`UPDATE ${schema}.calendar_events SET status='scheduled' WHERE id=$1`, [ids[2]]);
        people = await call('/clients', 'GET', undefined, first.token);
        row = people.body.items.find((item: { id: string }) => item.id === contact.id);
        assert.equal(row.group, 'regular');
        assert.equal(people.body.counts.regular, 1);
        assert.ok(row.firstVisitAt && row.lastVisitAt);
        // Previews count with unsaved values and ignore invalid ones.
        const preview = await call('/client-groups?regularVisits=4', 'GET', undefined, first.token);
        assert.equal(preview.body.counts.regular, 0);
        assert.equal(preview.body.settings.regularVisits, 3);
        assert.equal((await call('/client-groups?newDays=80&lapsedDays=70', 'GET', undefined, first.token)).body.counts.regular, 1);
        // Long ago must be longer than new; values stay within their ranges.
        assert.equal((await call('/client-groups', 'PUT', { newDays: 60, regularVisits: 3, regularDays: 90, lapsedDays: 60 }, first.token)).status, 400);
        assert.equal((await call('/client-groups', 'PUT', { newDays: 30, regularVisits: 1, regularDays: 90, lapsedDays: 60 }, first.token)).status, 400);
        const saved = await call('/client-groups', 'PUT', { newDays: 14, regularVisits: 4, regularDays: 120, lapsedDays: 7 + 1 }, first.token);
        assert.equal(saved.status, 400);
        const ok = await call('/client-groups', 'PUT', { newDays: 14, regularVisits: 4, regularDays: 120, lapsedDays: 8 * 7 }, first.token);
        assert.equal(ok.status, 200);
        assert.deepEqual(ok.body.settings, { newDays: 14, regularVisits: 4, regularDays: 120, lapsedDays: 56 });
        assert.equal(ok.body.counts.regular, 0);
        // Another master keeps the defaults.
        assert.equal((await call('/client-groups', 'GET', undefined, second.token)).body.settings.newDays, 30);
        // Blocked clients count only as blocked.
        await call(`/clients/${contact.id}/block`, 'PUT', { blocked: true }, first.token);
        people = await call('/clients', 'GET', undefined, first.token);
        assert.equal(people.body.counts.blocked, 1);
        assert.equal(people.body.counts.all, people.body.items.length - 1);
        await call(`/clients/${contact.id}/block`, 'PUT', { blocked: false }, first.token);
      } finally {
        await admin.query(`DELETE FROM ${schema}.calendar_events WHERE master_id=$1 AND id=ANY($2::uuid[])`, [first.master.id, ids]);
        await admin.query(`DELETE FROM ${schema}.client_group_settings WHERE master_id=$1`, [first.master.id]);
      }
    });
    await t.test('client card totals completed visits; client details can be edited', async () => {
      const ids: string[] = [randomUUID(), randomUUID(), randomUUID(), randomUUID(), randomUUID()];
      const visit = (id: string, daysAgo: number, status: string, price: number, name: string) => admin.query(
        `INSERT INTO ${schema}.calendar_events(id,master_id,kind,client_id,starts_at,ends_at,status,services)
         VALUES($1,$2,'booking',$3,now()-$4::int*interval '1 day'-interval '2 hours',now()-$4::int*interval '1 day'-interval '1 hour',$5,$6)`,
        [id, first.master.id, contact.id, daysAgo, status, JSON.stringify([{ id: randomUUID(), name, minutes: 60, priceMinor: price }])]);
      try {
        await visit(ids[0]!, 56, 'scheduled', 500_000, 'Стрижка');
        await visit(ids[1]!, 28, 'scheduled', 700_000, 'Окрашивание');
        await visit(ids[2]!, 0, 'scheduled', 500_000, 'Стрижка');
        await visit(ids[3]!, 14, 'cancelled', 900_000, 'Укладка');
        await visit(ids[4]!, 7, 'no_show', 900_000, 'Укладка');
        const card = await call(`/clients/${contact.id.toUpperCase()}`, 'GET', undefined, first.token);
        assert.equal(card.status, 200);
        assert.equal(card.body.client.name, contact.name);
        assert.equal(card.body.stats.visitCount, 3);
        assert.equal(card.body.stats.totalMinor, 1_700_000);
        assert.equal(card.body.stats.averageMinor, 566_667);
        assert.equal(card.body.stats.intervalWeeks, 4);
        assert.equal(card.body.stats.topService, 'Стрижка');
        assert.equal((await call(`/clients/${randomUUID()}`, 'GET', undefined, first.token)).status, 404);
        // Editing: the note and name change; another client's phone is refused.
        const other = { id: randomUUID(), name: 'Другой', phone: '+77000000009', note: '' };
        assert.equal((await call('/clients', 'POST', { requestId: randomUUID(), client: other }, first.token)).status, 201);
        assert.equal((await call(`/clients/${contact.id}`, 'PUT', { name: contact.name, phone: other.phone, note: '' }, first.token)).status, 409);
        assert.equal((await call(`/clients/${contact.id}`, 'PUT', { name: 'Новое имя', phone: contact.phone, note: 'Аллергия на аммиак' }, first.token)).status, 200);
        const edited = await call(`/clients/${contact.id}`, 'GET', undefined, first.token);
        assert.equal(edited.body.client.name, 'Новое имя');
        assert.equal(edited.body.client.note, 'Аллергия на аммиак');
        await call(`/clients/${contact.id}`, 'PUT', { name: contact.name, phone: contact.phone, note: contact.note }, first.token);
        await admin.query(`DELETE FROM ${schema}.clients WHERE master_id=$1 AND id=$2`, [first.master.id, other.id]);
      } finally {
        await admin.query(`DELETE FROM ${schema}.calendar_events WHERE master_id=$1 AND id=ANY($2::uuid[])`, [first.master.id, ids]);
      }
    });
    await t.test('a deleted client leaves the base, keeps past visits, and gets them back with the number', async () => {
      const gone = { id: randomUUID(), name: 'Удаляемый', phone: '+77000000011', note: 'Аллергия' };
      assert.equal((await call('/clients', 'POST', { requestId: randomUUID(), client: gone }, first.token)).status, 201);
      assert.equal((await call(`/clients/${gone.id}/discount`, 'PUT', { kind: 'percent', value: 10, note: '' }, first.token)).status, 200);
      const upcoming = await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), client: gone, starts: [day.plus({ days: 1 }).set({ hour: 10 }).toISO()] }, first.token);
      assert.equal(upcoming.status, 201);
      const past = randomUUID();
      await admin.query(`INSERT INTO ${schema}.calendar_events(id,master_id,kind,client_id,starts_at,ends_at,status,services)
        VALUES($1,$2,'booking',$3,now()-interval '3 days',now()-interval '3 days'+interval '1 hour','scheduled','[]')`, [past, first.master.id, gone.id]);
      // Another master cannot delete it; an unknown id is not found.
      assert.equal((await call(`/clients/${gone.id}`, 'DELETE', undefined, second.token)).status, 404);
      assert.equal((await call(`/clients/${randomUUID()}`, 'DELETE', undefined, first.token)).status, 404);
      assert.equal((await call('/clients/not-an-id', 'DELETE', undefined, first.token)).status, 400);
      // An upcoming visit blocks the deletion until it is cancelled.
      assert.equal((await call(`/clients/${gone.id}`, 'DELETE', undefined, first.token)).status, 409);
      assert.equal((await call(`/bookings/${upcoming.body.ids[0]}/cancel`, 'PUT', {}, first.token)).status, 200);
      assert.equal((await call(`/clients/${gone.id}`, 'DELETE', undefined, first.token)).status, 200);
      assert.equal((await call(`/clients/${gone.id}`, 'DELETE', undefined, first.token)).status, 404);
      // Gone from the base and the card; edits, blocking and bookings for the old id are refused.
      assert.ok(!(await call('/clients', 'GET', undefined, first.token)).body.items.some((item: { id: string }) => item.id === gone.id));
      assert.ok(!(await call('/workspace', 'GET', undefined, first.token)).body.clients.some((item: { id: string }) => item.id === gone.id));
      assert.equal((await call(`/clients/${gone.id}`, 'GET', undefined, first.token)).status, 404);
      assert.equal((await call(`/clients/${gone.id}`, 'PUT', { name: 'X', phone: gone.phone, note: '' }, first.token)).status, 404);
      assert.equal((await call(`/clients/${gone.id}/block`, 'PUT', { blocked: true }, first.token)).status, 404);
      assert.equal((await call('/bookings', 'POST', { ...booking, requestId: randomUUID(), client: gone, starts: [day.plus({ days: 1 }).set({ hour: 11 }).toISO()] }, first.token)).status, 409);
      // The cancelled future visit cannot be restored for a deleted client.
      assert.equal((await call(`/bookings/${upcoming.body.ids[0]}/restore`, 'PUT', {}, first.token)).status, 409);
      // Past visits stay in the schedule under the kept name; the note and discount are gone.
      const kept = (await admin.query(`SELECT name,note,discount_kind,deleted_at FROM ${schema}.clients WHERE id=$1`, [gone.id])).rows[0];
      assert.equal(kept.name, gone.name); assert.equal(kept.note, ''); assert.equal(kept.discount_kind, null); assert.ok(kept.deleted_at);
      const workspace = (await call('/workspace', 'GET', undefined, first.token)).body;
      assert.ok(workspace.events.some((event: { id: string }) => event.id === past));
      // The same number added again is a new client with the old visits.
      const again = { ...gone, id: randomUUID(), note: '' };
      assert.equal((await call('/clients', 'POST', { requestId: randomUUID(), client: again }, first.token)).status, 201);
      const card = await call(`/clients/${again.id}`, 'GET', undefined, first.token);
      assert.equal(card.status, 200);
      assert.equal(card.body.stats.visitCount, 1);
      assert.equal(card.body.client.discount, null);
      assert.equal((await admin.query(`SELECT 1 FROM ${schema}.clients WHERE id=$1`, [gone.id])).rowCount, 0);
      // Cleanup: no visits left, so the row is removed for the next tests.
      await admin.query(`DELETE FROM ${schema}.calendar_events WHERE master_id=$1 AND client_id=$2`, [first.master.id, again.id]);
      await admin.query(`DELETE FROM ${schema}.clients WHERE master_id=$1 AND id=$2`, [first.master.id, again.id]);
    });
    await t.test('saved data and session survive an API restart; logout revokes access', async () => {
      await app!.close(); await startServer();
      const state = (await call('/workspace', 'GET', undefined, first.token)).body;
      assert.equal(state.master.profile.firstName, 'Тест'); assert.equal(state.clients.length, 1); assert.equal(state.events.length, 5);
      assert.deepEqual(state.master.profile.photos, { avatar: { id: photoId }, portfolio: [] });
      assert.equal((await getPhoto(photoId, first.token)).status, 200);
      assert.equal(state.events[0].services[0].priceMinor, 700_000);
      assert.equal(state.events[0].services[0].color, service.color);
      assert.equal(state.master.profile.services[0].color, service.color);
      assert.equal((await call('/auth/request-code', 'POST', { phone: '+77000000001' })).status, 429);
      assert.equal((await call('/auth/session', 'DELETE', undefined, first.token)).status, 200);
      assert.equal((await call('/workspace', 'GET', undefined, first.token)).status, 401);
    });
    await t.test('incorrect attempts are committed; five failures invalidate a code', async () => {
      await database!.pool.query("UPDATE auth_challenges SET created_at=now()-interval '61 seconds' WHERE phone=$1", ['+77000000001']);
      const requested = await call('/auth/request-code', 'POST', { phone: '+77000000001' });
      assert.equal(requested.status, 200);
      const challenge = requested.body;
      const correct = codes.get('+77000000001')!;
      const wrong = correct === '000000' ? '111111' : '000000';
      for (let i = 0; i < 5; i++) assert.equal((await call('/auth/verify', 'POST', { challengeId: challenge.challengeId, code: wrong })).status, 401);
      assert.equal((await call('/auth/verify', 'POST', { challengeId: challenge.challengeId, code: correct })).status, 401);
      assert.equal((await database!.pool.query('SELECT attempts FROM auth_challenges WHERE id=$1', [challenge.challengeId])).rows[0].attempts, 5);
    });
    await t.test('production rejects the local GoTrue test configuration', () => {
      process.env.NODE_ENV = 'production';
      assert.throws(configuration, /local-only/);
      process.env.NODE_ENV = 'test';
    });
    await t.test('expired codes and sessions cannot authenticate', async () => {
      await database!.pool.query("UPDATE auth_challenges SET attempts=0,expires_at=now()-interval '1 second' WHERE phone=$1 AND consumed_at IS NULL", ['+77000000001']);
      const challenge = (await database!.pool.query('SELECT id FROM auth_challenges WHERE phone=$1 ORDER BY created_at DESC LIMIT 1', ['+77000000001'])).rows[0];
      assert.equal((await call('/auth/verify', 'POST', { challengeId: challenge.id, code: codes.get('+77000000001') })).status, 401);
      await database!.pool.query("UPDATE sessions SET expires_at=now()-interval '1 second' WHERE master_id=$1", [second.master.id]);
      assert.equal((await call('/workspace', 'GET', undefined, second.token)).status, 401);
    });
  } finally {
    if (app) await app.close();
    // Only the random schema created by this test is removed; user tables are never cleared.
    await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`);
    await admin.end();
    await gotrue.close();
  }
});
