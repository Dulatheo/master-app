import 'dotenv/config';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { test } from 'node:test';
import { INestApplication } from '@nestjs/common';
import { DateTime } from 'luxon';
import { Pool } from 'pg';
import { createApp } from '../src/app';
import { ClientRemindersService, ReminderParams, ReminderSender, reminderConfiguration, reminderMessage, reminderParams, SendResult, templateText } from '../src/client-reminders';
import { configuration } from '../src/config';
import { Database } from '../src/database';
import { testGoTrue } from './gotrue';
import { grantPremium } from './premium';

const whatsappEnv = { WHATSAPP_PHONE_NUMBER_ID: '123456789012345', WHATSAPP_ACCESS_TOKEN: 'EAAG' + 'x'.repeat(40) };

test('reminder configuration: off without a template, complete otherwise', () => {
  assert.equal(reminderConfiguration({}), null);
  assert.equal(reminderConfiguration(whatsappEnv), null);
  const config = reminderConfiguration({ ...whatsappEnv, WHATSAPP_REMINDER_TEMPLATE: 'jazu_visit_reminder' });
  assert.deepEqual(config, { ...{ phoneNumberId: whatsappEnv.WHATSAPP_PHONE_NUMBER_ID, accessToken: whatsappEnv.WHATSAPP_ACCESS_TOKEN },
    template: 'jazu_visit_reminder', language: 'ru', graphVersion: 'v23.0', buttons: false, contactTemplate: null });
  assert.equal(reminderConfiguration({ ...whatsappEnv, WHATSAPP_REMINDER_TEMPLATE: 'jazu_visit_reminder', WHATSAPP_REMINDER_TEMPLATE_LANGUAGE: 'kk' })?.language, 'kk');
  for (const [key, value] of Object.entries({ WHATSAPP_REMINDER_TEMPLATE: 'Bad Name', WHATSAPP_PHONE_NUMBER_ID: '', WHATSAPP_ACCESS_TOKEN: 'short',
    WHATSAPP_REMINDER_TEMPLATE_LANGUAGE: 'russian', WHATSAPP_GRAPH_VERSION: 'latest' })) {
    assert.throws(() => reminderConfiguration({ ...whatsappEnv, WHATSAPP_REMINDER_TEMPLATE: 'jazu_visit_reminder', [key]: value }), new RegExp(key));
  }
  // Buttons need the webhook that receives their taps.
  const withTemplate = { ...whatsappEnv, WHATSAPP_REMINDER_TEMPLATE: 'jazu_visit_reminder_2' };
  assert.equal(reminderConfiguration({ ...withTemplate, WHATSAPP_REMINDER_BUTTONS: 'true', WHATSAPP_APP_SECRET: 'test'.repeat(8) })?.buttons, true);
  assert.equal(reminderConfiguration({ ...withTemplate, WHATSAPP_REMINDER_BUTTONS: 'false' })?.buttons, false);
  assert.throws(() => reminderConfiguration({ ...withTemplate, WHATSAPP_REMINDER_BUTTONS: 'true' }), /WHATSAPP_APP_SECRET/);
  assert.throws(() => reminderConfiguration({ ...withTemplate, WHATSAPP_REMINDER_BUTTONS: 'yes' }), /WHATSAPP_REMINDER_BUTTONS/);
  // The contact template has the same two buttons and a link: buttons must be on.
  const withButtons = { ...withTemplate, WHATSAPP_REMINDER_BUTTONS: 'true', WHATSAPP_APP_SECRET: 'test'.repeat(8) };
  assert.equal(reminderConfiguration({ ...withButtons, WHATSAPP_REMINDER_CONTACT_TEMPLATE: 'jazu_visit_reminder_2_contact' })?.contactTemplate, 'jazu_visit_reminder_2_contact');
  assert.equal(reminderConfiguration(withButtons)?.contactTemplate, null);
  assert.throws(() => reminderConfiguration({ ...withTemplate, WHATSAPP_REMINDER_CONTACT_TEMPLATE: 'jazu_visit_reminder_2_contact' }), /WHATSAPP_REMINDER_BUTTONS=true/);
  assert.throws(() => reminderConfiguration({ ...withButtons, WHATSAPP_REMINDER_CONTACT_TEMPLATE: 'Bad Name' }), /WHATSAPP_REMINDER_CONTACT_TEMPLATE/);
});

test('reminder message with buttons: "Confirm" then "Cancel", each with the reminder\'s token', () => {
  const params = { clientName: 'Асем', masterName: 'Дулат Есилбаев', date: '18 ноября', time: '16:00', address: 'Алматы, Сатпаева 55' };
  const token = 'a'.repeat(32);
  const message = reminderMessage({ template: 'jazu_visit_reminder_2', language: 'ru', buttons: true }, '+77000000002', params, token);
  assert.deepEqual(message.template.components.slice(1), [
    { type: 'button', sub_type: 'quick_reply', index: '0', parameters: [{ type: 'payload', payload: `confirm:${token}` }] },
    { type: 'button', sub_type: 'quick_reply', index: '1', parameters: [{ type: 'payload', payload: `cancel:${token}` }] },
  ]);
  assert.equal(reminderMessage({ template: 'jazu_visit_reminder', language: 'ru', buttons: false }, '+77000000002', params, token).template.components.length, 1);
  // A master with "Write to the master" on: the contact template and its link button with the master's code.
  const config = { template: 'jazu_visit_reminder_2', contactTemplate: 'jazu_visit_reminder_2_contact', language: 'ru', buttons: true };
  const contact = reminderMessage(config, '+77000000002', params, token, 'AbCdEf123456');
  assert.equal(contact.template.name, 'jazu_visit_reminder_2_contact');
  assert.deepEqual(contact.template.components.at(-1), { type: 'button', sub_type: 'url', index: '2', parameters: [{ type: 'text', text: 'AbCdEf123456' }] });
  // Without the master's code, or without a contact template: the plain buttons template.
  assert.equal(reminderMessage(config, '+77000000002', params, token, null).template.name, 'jazu_visit_reminder_2');
  assert.equal(reminderMessage({ ...config, contactTemplate: null }, '+77000000002', params, token, 'AbCdEf123456').template.components.length, 3);
});

test('reminder message: five body parameters in order, Kazakhstan time, flat text', () => {
  const params = reminderParams({ starts_at: new Date('2026-11-14T10:00:00Z'), client_name: ' Айгерим\n', first_name: 'Дана', last_name: '', timezone: 'Asia/Almaty',
    workplace: { city: 'Алматы', address: 'Абая 10' }, city: 'Астана', address: 'Профиль 1' }, 'ru');
  assert.deepEqual(params, { clientName: 'Айгерим', masterName: 'Дана', date: '14 ноября', time: '15:00', address: 'Алматы, Абая 10' });
  // No workplace on the visit: the profile's address; nothing at all: a dash (Meta refuses empty parameters).
  assert.equal(reminderParams({ starts_at: new Date(), client_name: '', first_name: null, last_name: null, timezone: null, workplace: null, city: 'Астана', address: 'Профиль 1' }, 'ru').address, 'Астана, Профиль 1');
  const empty = reminderParams({ starts_at: new Date(), client_name: '', first_name: null, last_name: null, timezone: null, workplace: null, city: '', address: '' }, 'ru');
  assert.deepEqual([empty.clientName, empty.masterName, empty.address], ['—', '—', '—']);
  assert.equal(templateText('a\t\tb     c'), 'a b c');
  assert.equal(templateText('💅'.repeat(300)), '💅'.repeat(199) + '…');
  // The master's links never reach the client; ordinary addresses stay as they are.
  assert.equal(templateText('Айгерим https://evil.example/pay?x=1 скидка'), 'Айгерим скидка');
  assert.equal(templateText('Перейдите на pay.kz/abc или t.me/promo, www.x.com'), 'Перейдите на или');
  assert.equal(templateText('HTTP://EVIL.KZ'), '—');
  assert.equal(templateText('Алматы, ул. Абая 10, кв. 5, мкр.Самал-2, д.5'), 'Алматы, ул. Абая 10, кв. 5, мкр.Самал-2, д.5');
  const message = reminderMessage({ template: 'jazu_visit_reminder', language: 'ru' }, '+77000000002', params);
  assert.equal(message.to, '77000000002');
  assert.deepEqual(message.template, { name: 'jazu_visit_reminder', language: { code: 'ru' }, components: [{ type: 'body',
    parameters: ['Айгерим', 'Дана', '14 ноября', '15:00', 'Алматы, Абая 10'].map(text => ({ type: 'text', text })) }] });
});

class FakeSender implements ReminderSender {
  readonly language = 'ru';
  readonly sent: Array<{ phone: string; params: ReminderParams }> = [];
  result: SendResult = { outcome: 'sent', messageId: 'wamid.TEST' };
  delayMs = 0;
  onSend: (() => Promise<void>) | null = null;
  async send(phone: string, params: ReminderParams) {
    this.sent.push({ phone, params });
    await this.onSend?.();
    if (this.delayMs) await new Promise(resolve => setTimeout(resolve, this.delayMs));
    return this.result;
  }
}

test('WhatsApp reminders against an isolated PostgreSQL schema', async t => {
  process.env.NODE_ENV = 'test';
  const schema = `test_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: configuration().databaseUrl });
  let app: INestApplication | undefined;
  let db: Database;
  let base: string;
  const gotrue = await testGoTrue();
  const sender = new FakeSender();
  type Identity = { cookie?: string; token?: string; csrf?: string };
  async function call(path: string, method = 'GET', body?: unknown, identity: Identity = {}) {
    const response = await fetch(base + path, { method, headers: { ...(body ? { 'Content-Type': 'application/json' } : {}),
      ...(identity.token ? { Authorization: `Bearer ${identity.token}` } : {}), ...(identity.cookie ? { Cookie: identity.cookie } : {}),
      ...(identity.csrf ? { 'X-CSRF-Token': identity.csrf } : {}) }, body: body ? JSON.stringify(body) : undefined });
    return { status: response.status, body: await response.json() as any, cookie: response.headers.get('set-cookie') };
  }
  async function login(phone: string, customer = false): Promise<Identity> {
    const prefix = customer ? '/customer' : '';
    const request = await call(`${prefix}/auth/request-code`, 'POST', { phone });
    assert.equal(request.status, 200);
    const result = await call(`${prefix}/auth/verify`, 'POST', { challengeId: request.body.challengeId, code: gotrue.codes.get(phone) });
    assert.equal(result.status, 200);
    return { token: result.body.token, cookie: result.cookie?.split(';')[0], csrf: result.body.csrfToken };
  }
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await admin.connect();
    try {
      await setup.query(`SET search_path=${schema},public`);
      for (const file of (await readdir('migrations')).filter(f => f.endsWith('.sql')).sort()) await setup.query(await readFile(`migrations/${file}`, 'utf8'));
    } finally { setup.release(); }
    db = new Database({ options: `-c search_path=${schema},public` });
    app = await createApp({ database: db, quiet: true, pushTransports: [], reminderSender: sender });
    await app.listen(0, '127.0.0.1'); base = `${await app.getUrl()}/v1`;
    const reminders = app.get(ClientRemindersService);
    const master = await login('+77000000001');
    const otherMaster = await login('+77000000003');
    await grantPremium(db);
    const service = { id: randomUUID(), name: 'Маникюр', minutes: 60, priceMinor: 700000 };
    const profile = (firstName: string) => ({ firstName, lastName: 'Тест', email: 'private@example.com', dateOfBirth: '1990-01-01', specialization: 'Маникюр', experienceIndex: 1,
      city: 'Алматы', region: '', address: 'Абая 10', apartment: '', floor: '', entrance: '', additionalInfo: '', timezone: 'Asia/Almaty', currency: 'KZT', services: [service],
      hours: { weekdays: [0,1,2,3,4,5,6], start: 480, end: 1320, breakStart: 840, breakEnd: 840 } });
    assert.equal((await call('/profile', 'PUT', profile('Дана'), master)).status, 200);
    assert.equal((await call('/profile', 'PUT', profile('Алия'), otherMaster)).status, 200);
    const slug = (await call('/workspace', 'GET', undefined, master)).body.bookingPage.slug;
    const day = DateTime.now().setZone('Asia/Almaty').plus({ days: 2 }).startOf('day');
    const at = (hour: number) => day.plus({ hours: hour });
    /** The job as it would run two hours minus `minutes` before `hour`. */
    const runBefore = (hour: number, minutes = 110, service = reminders) => service.runOnce(at(hour).minus({ minutes }).toJSDate());
    let phones = 100;
    // Each booking gets a new client: the API refuses a second client with the same number.
    const book = async (identity: Identity, hour: number, remindClient: boolean, phone = `+77000000${phones++}`) => {
      const created = await call('/bookings', 'POST', { requestId: randomUUID(), client: { id: randomUUID(), name: 'Айгерим', phone, note: '' },
        services: [service], starts: [at(hour).toISO()], note: '', remindClient }, identity);
      assert.equal(created.status, 201, JSON.stringify(created.body));
      return created.body.ids[0] as string;
    };
    // The one customer number the test sign-in allows. Signed in once (sign-in codes are rate limited).
    let customer: Identity | undefined;
    const signInCustomer = async () => {
      if (customer) return customer;
      await db.pool.query("UPDATE auth_challenges SET created_at=now()-interval '61 seconds'");
      return customer = await login('+77000000002', true);
    };
    /** A visit the customer books on a master's web page, confirmed by that master. Returns the visit id. */
    const webBook = async (owner: Identity, ownerSlug: string, hour: number) => {
      const created = await call(`/customer/masters/${ownerSlug}/bookings`, 'POST', { requestId: randomUUID(), serviceIds: [service.id], start: at(hour).toISO(),
        name: 'Веб Клиент', note: '', expectedTotalMinor: 700000, expectedMinutes: 60 }, await signInCustomer());
      assert.equal(created.status, 201, JSON.stringify(created.body));
      assert.equal((await call(`/bookings/${created.body.id}/confirm`, 'PUT', undefined, owner)).status, 200);
      return created.body.id as string;
    };
    const statuses = async () => (await db.pool.query('SELECT event_id, status, error_code FROM client_reminders ORDER BY claimed_at')).rows;

    await t.test('the master\'s switch decides; only inside the two-hour window; exactly once', async () => {
      await book(master, 9, false, '+77000000006');
      const id = await book(master, 10, true, '+77000000005');
      assert.deepEqual(await reminders.runOnce(at(10).minus({ hours: 3 }).toJSDate()), { sent: 0, failed: 0 });
      assert.deepEqual(await runBefore(10), { sent: 1, failed: 0 });
      assert.equal(sender.sent.length, 1);
      assert.deepEqual(sender.sent[0], { phone: '+77000000005', params: { clientName: 'Айгерим', masterName: 'Дана Тест', date: at(10).setLocale('ru').toFormat('d MMMM'), time: '10:00', address: 'Алматы, Абая 10' } });
      assert.deepEqual(await runBefore(10, 60), { sent: 0, failed: 0 });
      assert.deepEqual(await statuses(), [{ event_id: id, status: 'sent', error_code: null }]);
      assert.equal((await db.pool.query('SELECT provider_message_id FROM client_reminders')).rows[0].provider_message_id, 'wamid.TEST');
      // The master sees the month's count against the limit; another master's reminders are not theirs.
      assert.deepEqual((await call('/subscription', 'GET', undefined, master)).body.reminders, { used: 1, limit: 150 });
      assert.deepEqual((await call('/subscription', 'GET', undefined, otherMaster)).body.reminders, { used: 0, limit: 150 });
      // A skipped reminder does not count, as it does not count against the limit.
      await db.pool.query("UPDATE client_reminders SET status='skipped' WHERE event_id=$1", [id]);
      assert.deepEqual((await call('/subscription', 'GET', undefined, master)).body.reminders, { used: 0, limit: 150 });
      await db.pool.query("UPDATE client_reminders SET status='sent' WHERE event_id=$1", [id]);
    });

    await t.test('web bookings are always reminded at the verified number, once the master confirms them', async () => {
      const created = await call(`/customer/masters/${slug}/bookings`, 'POST', { requestId: randomUUID(), serviceIds: [service.id], start: at(12).toISO(),
        name: 'Веб Клиент', note: '', expectedTotalMinor: 700000, expectedMinutes: 60 }, await signInCustomer());
      assert.equal(created.status, 201, JSON.stringify(created.body));
      sender.sent.length = 0;
      assert.deepEqual(await runBefore(12), { sent: 0, failed: 0 }); // Still a request.
      assert.equal((await call(`/bookings/${created.body.id}/confirm`, 'PUT', undefined, master)).status, 200);
      assert.deepEqual(await runBefore(12), { sent: 1, failed: 0 });
      assert.equal(sender.sent[0]!.phone, '+77000000002');
    });

    await t.test('cancelled, too close, or booked inside the window: no reminder', async () => {
      const cancelled = await book(master, 14, true);
      assert.equal((await call(`/bookings/${cancelled}/cancel`, 'PUT', undefined, master)).status, 200);
      assert.deepEqual(await runBefore(14), { sent: 0, failed: 0 });
      await book(master, 15, true);
      assert.deepEqual(await runBefore(15, 20), { sent: 0, failed: 0 }); // The API was down until 20 minutes before.
      const late = await book(master, 16, true);
      await db.pool.query("UPDATE calendar_events SET created_at=starts_at-interval '1 hour' WHERE id=$1", [late]);
      assert.deepEqual(await runBefore(16, 50), { sent: 0, failed: 0 });
    });

    await t.test('the reminder goes out at the time chosen for the visit, else at the master\'s default', async () => {
      // Next day, at hours no other test uses. A visit booked with "an hour before".
      const created = await call('/bookings', 'POST', { requestId: randomUUID(), client: { id: randomUUID(), name: 'Айгерим', phone: '+77000000090', note: '' },
        services: [service], starts: [at(36).toISO()], note: '', remindClient: true, reminderLead: 'hours1' }, master);
      assert.equal(created.status, 201, JSON.stringify(created.body));
      assert.deepEqual(await runBefore(36), { sent: 0, failed: 0 }); // 110 minutes before: not yet.
      assert.deepEqual(await runBefore(36, 55), { sent: 1, failed: 0 });
      assert.equal((await call('/bookings', 'POST', { requestId: randomUUID(), client: { id: randomUUID(), name: 'Айгерим', phone: '+77000000091', note: '' },
        services: [service], starts: [at(36).toISO()], note: '', remindClient: true, reminderLead: 'weekly' }, master)).status, 400);
      // The master's default: three hours before, for a visit without its own choice.
      assert.deepEqual((await call('/reminder-settings', 'GET', undefined, master)).body, { lead: 'hours2' });
      assert.deepEqual((await call('/reminder-settings', 'PUT', { lead: 'hours3' }, master)).body, { lead: 'hours3' });
      assert.equal((await call('/reminder-settings', 'PUT', { lead: 'sometimes' }, master)).status, 400);
      assert.deepEqual((await call('/reminder-settings', 'GET', undefined, otherMaster)).body, { lead: 'hours2' });
      await book(master, 43, true);
      assert.deepEqual(await reminders.runOnce(at(43).minus({ minutes: 185 }).toJSDate()), { sent: 0, failed: 0 });
      assert.deepEqual(await reminders.runOnce(at(43).minus({ minutes: 175 }).toJSDate()), { sent: 1, failed: 0 });
      assert.equal((await call('/reminder-settings', 'PUT', { lead: 'hours2' }, master)).status, 200);
    });

    await t.test('a visit moved to another time is reminded again for the new time', async () => {
      const id = await book(master, 18, true);
      assert.deepEqual(await runBefore(18), { sent: 1, failed: 0 });
      await db.pool.query("UPDATE calendar_events SET starts_at=starts_at+interval '1 hour', ends_at=ends_at+interval '1 hour' WHERE id=$1", [id]);
      assert.deepEqual(await runBefore(19), { sent: 1, failed: 0 });
      assert.equal(sender.sent.at(-1)!.params.time, '19:00');
      assert.deepEqual(await runBefore(19, 30), { sent: 0, failed: 0 });
    });

    await t.test('a refused message is recorded with Meta\'s code and not retried', async () => {
      sender.result = { outcome: 'failed', errorCode: '131026' };
      const id = await book(master, 20, true);
      assert.deepEqual(await runBefore(20), { sent: 0, failed: 1 });
      assert.deepEqual(await runBefore(20, 60), { sent: 0, failed: 0 });
      assert.deepEqual((await statuses()).find(row => row.event_id === id), { event_id: id, status: 'failed', error_code: '131026' });
      sender.result = { outcome: 'sent', messageId: 'wamid.TEST' };
    });

    await t.test('two instances at once send each reminder once, with each master\'s own details', async () => {
      await book(master, 8, true, '+77000000007');
      await book(otherMaster, 8, true, '+77000000008');
      sender.sent.length = 0; sender.delayMs = 50;
      const second = new ClientRemindersService(db, sender);
      const results = await Promise.all([runBefore(8, 110), runBefore(8, 110, second), runBefore(8, 100), runBefore(8, 100, second)]);
      sender.delayMs = 0;
      assert.equal(results.reduce((sum, r) => sum + r.sent, 0), 2);
      assert.deepEqual(sender.sent.map(s => [s.phone, s.params.masterName]).sort(), [['+77000000007', 'Дана Тест'], ['+77000000008', 'Алия Тест']]);
    });

    await t.test('a visit cancelled while the batch is sending is skipped, not sent', async () => {
      const first = await book(master, 11, true);
      const second = await book(otherMaster, 12, true, '+77000000009'); // Sent after the first: later start.
      sender.sent.length = 0;
      // The first send takes long enough for the other master to cancel their visit.
      sender.onSend = async () => { sender.onSend = null; assert.equal((await call(`/bookings/${second}/cancel`, 'PUT', undefined, otherMaster)).status, 200); };
      assert.deepEqual(await reminders.runOnce(at(12).minus({ minutes: 105 }).toJSDate()), { sent: 1, failed: 0 });
      assert.equal(sender.sent.length, 1);
      const rows = (await db.pool.query('SELECT event_id, status FROM client_reminders WHERE event_id = ANY($1)', [[first, second]])).rows;
      assert.deepEqual(Object.fromEntries(rows.map(r => [r.event_id, r.status])), { [first]: 'sent', [second]: 'skipped' });
    });

    await t.test('a web booking is reminded at the verified number, not at an edited client card number', async () => {
      const id = await webBook(master, slug, 13);
      const clientId = (await db.pool.query('SELECT client_id FROM calendar_events WHERE id=$1', [id])).rows[0].client_id;
      assert.equal((await call(`/clients/${clientId}`, 'PUT', { name: 'Незнакомец', phone: '+77000000099', note: '' }, master)).status, 200);
      sender.sent.length = 0;
      assert.deepEqual(await runBefore(13), { sent: 1, failed: 0 });
      assert.deepEqual(sender.sent.map(s => s.phone), ['+77000000002']);
    });

    await t.test('a master on Free gets no automatic reminders; Premium brings them back', async () => {
      const id = await book(otherMaster, 20, true);
      sender.sent.length = 0;
      // The subscription ran out after the visit was booked.
      await db.pool.query("UPDATE subscriptions SET expires_at=now()-interval '1 minute' WHERE master_id=(SELECT id FROM masters WHERE phone='+77000000003')");
      assert.deepEqual(await runBefore(20), { sent: 0, failed: 0 });
      assert.equal(Number((await db.pool.query('SELECT count(*) FROM client_reminders WHERE event_id=$1', [id])).rows[0].count), 0);
      await grantPremium(db, ['+77000000003']);
      assert.deepEqual(await runBefore(20, 100), { sent: 1, failed: 0 });
    });

    await t.test('every reminder counts toward one daily cap per master, web bookings included', async () => {
      const otherSlug = (await call('/workspace', 'GET', undefined, otherMaster)).body.bookingPage.slug;
      const masterId = (await db.pool.query("SELECT id FROM masters WHERE profile->>'firstName'='Алия'")).rows[0].id;
      // Fill the last 24 hours up to 38 counted reminders (skipped ones do not count).
      const anyEvent = (await db.pool.query('SELECT event_id FROM client_reminders WHERE master_id=$1 LIMIT 1', [masterId])).rows[0].event_id;
      const used = Number((await db.pool.query(`SELECT count(*) FROM client_reminders WHERE master_id=$1 AND status<>'skipped'`, [masterId])).rows[0].count);
      await db.pool.query(`INSERT INTO client_reminders(master_id, event_id, starts_at, status)
        SELECT $1, $2, now() - make_interval(days => 10, mins => n), 'sent' FROM generate_series(1, $3) n`, [masterId, anyEvent, 38 - used]);
      await db.pool.query(`INSERT INTO client_reminders(master_id, event_id, starts_at, status) VALUES ($1, $2, now() - interval '20 days', 'skipped')`, [masterId, anyEvent]);
      assert.equal(reminders.dailyLimitPerMaster, 40);
      await webBook(otherMaster, otherSlug, 13);
      await book(otherMaster, 15, true);
      await webBook(otherMaster, otherSlug, 17);
      await book(otherMaster, 19, true);
      sender.sent.length = 0;
      for (const hour of [13, 15, 17, 19]) await runBefore(hour);
      assert.deepEqual(sender.sent.filter(s => s.params.masterName === 'Алия Тест').map(s => s.params.time), ['13:00', '15:00']);
      // Over the cap means never: not even when the job gets to the visit again later.
      assert.deepEqual(await runBefore(17, 60), { sent: 0, failed: 0 });
      assert.equal(Number((await db.pool.query(`SELECT count(*) FROM client_reminders WHERE master_id=$1 AND status<>'skipped'`, [masterId])).rows[0].count), 40);
    });

    const danaId = async () => (await db.pool.query("SELECT id FROM masters WHERE profile->>'firstName'='Дана'")).rows[0].id as string;
    /** Inserts `count` counted reminders of `eventId` claimed at `claimedAt` (an SQL expression), for distinct past starts. */
    const fill = (masterId: string, eventId: string, count: number, claimedAt: string) => db.pool.query(`INSERT INTO client_reminders(master_id, event_id, starts_at, status, claimed_at)
      SELECT $1, $2, clock_timestamp() - make_interval(days => 40, mins => n), 'sent', ${claimedAt} FROM generate_series(1, $3) n`, [masterId, eventId, count]);

    // Chains of visits for one client card. Written to the database directly: a test sets any start. Each test uses
    // its own days, two days apart, so the reminder window of one never reaches the visits of the next.
    let chainSlot = 0;
    const nextBase = () => 100 + 48 * chainSlot++;
    const hourAt = (hour: number) => at(0).plus({ minutes: Math.round(hour * 60) });
    const clock = (hour: number) => hourAt(hour).toFormat('HH:mm');
    const runAt = (hour: number, minutesBefore = 110) => reminders.runOnce(hourAt(hour).minus({ minutes: minutesBefore }).toJSDate());
    const newCard = async () => {
      const id = randomUUID();
      await db.pool.query("INSERT INTO clients(id,master_id,name,phone) VALUES($1,$2,'Асем',$3)", [id, await danaId(), `+7702${String(phones++).padStart(7, '0')}`]);
      return id;
    };
    const chainVisit = async (card: string, hour: number, minutes = 60, extra: { buffer?: number; lead?: string } = {}) => {
      const id = randomUUID();
      await db.pool.query(`INSERT INTO calendar_events(id,master_id,kind,client_id,starts_at,ends_at,remind_client,reminder_lead,buffer_minutes,created_at)
        VALUES($1,$2,'booking',$3,$4,$5,true,$6,$7,now()-interval '1 day')`, [id, await danaId(), card, hourAt(hour).toJSDate(),
        hourAt(hour).plus({ minutes }).toJSDate(), extra.lead ?? null, extra.buffer ?? 0]);
      return id;
    };
    const moveVisit = (id: string, hour: number, minutes = 60) => db.pool.query('UPDATE calendar_events SET starts_at=$2, ends_at=$3 WHERE id=$1',
      [id, hourAt(hour).toJSDate(), hourAt(hour).plus({ minutes }).toJSDate()]);
    /** Reminder rows of the visits: [visit, start as hours from the base, status, first visit of the group]. */
    const rowsOf = async (base: number, ids: string[]) => (await db.pool.query(`SELECT event_id, starts_at, status, head_event_id, head_starts_at FROM client_reminders
      WHERE event_id = ANY($1) ORDER BY starts_at, event_id`, [ids])).rows.map(r => [ids.indexOf(r.event_id), (r.starts_at.getTime() - hourAt(base).toMillis()) / 3_600_000, r.status,
      r.head_event_id === null ? null : ids.indexOf(r.head_event_id), r.head_starts_at === null ? null : (r.head_starts_at.getTime() - hourAt(base).toMillis()) / 3_600_000]);

    await t.test('visits back to back are one chain: one message with the first start, the rest covered', async () => {
      const base = nextBase(), card = await newCard();
      const [a, b, c] = [await chainVisit(card, base), await chainVisit(card, base + 1), await chainVisit(card, base + 2)];
      sender.sent.length = 0;
      assert.deepEqual(await runAt(base), { sent: 1, failed: 0 });
      assert.deepEqual(sender.sent.map(s => s.params.time), [clock(base)]);
      assert.deepEqual(await rowsOf(base, [a, b, c]), [[0, 0, 'sent', null, null], [1, 1, 'covered', 0, 0], [2, 2, 'covered', 0, 0]]);
      // Nothing more, not even when the second visit's own reminder time comes.
      assert.deepEqual(await runAt(base + 1), { sent: 0, failed: 0 });
      assert.deepEqual(await runAt(base + 2), { sent: 0, failed: 0 });
      assert.equal(sender.sent.length, 1);
    });

    await t.test('a gap of 15 minutes keeps the chain, 30 minutes breaks it', async () => {
      const base = nextBase(), near = await newCard(), far = await newCard();
      const [a, b] = [await chainVisit(near, base), await chainVisit(near, base + 1.25)];
      const [c, d] = [await chainVisit(far, base + 10), await chainVisit(far, base + 11.5)];
      sender.sent.length = 0;
      assert.deepEqual(await runAt(base), { sent: 1, failed: 0 });
      assert.deepEqual(await rowsOf(base, [a, b]), [[0, 0, 'sent', null, null], [1, 1.25, 'covered', 0, 0]]);
      assert.deepEqual(await runAt(base + 10), { sent: 1, failed: 0 });
      assert.deepEqual(await runAt(base + 11.5), { sent: 1, failed: 0 });
      assert.deepEqual(sender.sent.map(s => s.params.time), [clock(base), clock(base + 10), clock(base + 11.5)]);
      assert.deepEqual((await rowsOf(base, [c, d])).map(row => row[2]), ['sent', 'sent']);
    });

    await t.test('the master\'s break after a visit counts as busy time for the chain', async () => {
      const base = nextBase(), card = await newCard(), other = await newCard();
      const [a, b] = [await chainVisit(card, base, 60, { buffer: 15 }), await chainVisit(card, base + 1.25)];
      const [c, d] = [await chainVisit(other, base + 10, 60, { buffer: 15 }), await chainVisit(other, base + 11.75)]; // 30 minutes after the break.
      sender.sent.length = 0;
      assert.deepEqual(await runAt(base), { sent: 1, failed: 0 });
      assert.deepEqual((await rowsOf(base, [a, b])).map(row => row[2]), ['sent', 'covered']);
      assert.deepEqual(await runAt(base + 10), { sent: 1, failed: 0 });
      assert.deepEqual(await runAt(base + 11.75), { sent: 1, failed: 0 });
      assert.deepEqual((await rowsOf(base, [c, d])).map(row => row[2]), ['sent', 'sent']);
    });

    await t.test('another client card or another recipient is not in the chain', async () => {
      const base = nextBase(), first = await newCard(), second = await newCard(), card = await newCard();
      await chainVisit(first, base); await chainVisit(second, base + 1);
      const own = await chainVisit(card, base + 4), viaWeb = await chainVisit(card, base + 5);
      // The second visit of one card was booked on the web page: the reminder goes to the customer's verified number, not the card's.
      const customerId = (await db.pool.query("SELECT id FROM customers WHERE phone='+77000000002'")).rows[0].id;
      await db.pool.query('UPDATE calendar_events SET booked_by_customer_id=$2 WHERE id=$1', [viaWeb, customerId]);
      sender.sent.length = 0;
      assert.deepEqual(await runAt(base), { sent: 1, failed: 0 });
      assert.deepEqual(await runAt(base + 1), { sent: 1, failed: 0 });
      assert.deepEqual(await runAt(base + 4), { sent: 1, failed: 0 });
      assert.deepEqual(await runAt(base + 5), { sent: 1, failed: 0 });
      assert.deepEqual((await rowsOf(base, [own, viaWeb])).map(row => row[2]), ['sent', 'sent']);
      assert.equal(sender.sent.at(-1)!.phone, '+77000000002');
    });

    await t.test('the first visit sets the time: a later visit with an earlier reminder time does not bring it forward', async () => {
      const base = nextBase(), card = await newCard();
      const a = await chainVisit(card, base, 60, { lead: 'hours1' });
      const b = await chainVisit(card, base + 1, 60, { lead: 'day' });
      sender.sent.length = 0;
      assert.deepEqual(await runAt(base, 110), { sent: 0, failed: 0 }); // The second's day-before time has come; the first's has not.
      assert.deepEqual(await runAt(base, 55), { sent: 1, failed: 0 });
      assert.deepEqual(sender.sent.map(s => s.params.time), [clock(base)]);
      assert.deepEqual((await rowsOf(base, [a, b])).map(row => row[2]), ['sent', 'covered']);
    });

    await t.test('a first visit that is too close gets no reminder, and neither does the rest of its chain', async () => {
      const base = nextBase(), card = await newCard();
      const [a, b] = [await chainVisit(card, base), await chainVisit(card, base + 1)];
      sender.sent.length = 0;
      assert.deepEqual(await runAt(base, 20), { sent: 0, failed: 0 });
      assert.deepEqual(await runAt(base + 0.25, 20), { sent: 0, failed: 0 });
      assert.deepEqual(await rowsOf(base, [a, b]), []);
    });

    await t.test('the first visit cancelled or moved away before the reminder: the next one is reminded on its own', async () => {
      const base = nextBase(), card = await newCard(), otherCard = await newCard();
      const [a, b] = [await chainVisit(card, base), await chainVisit(card, base + 1)];
      const [c, d] = [await chainVisit(otherCard, base + 10), await chainVisit(otherCard, base + 11)];
      await db.pool.query("UPDATE calendar_events SET status='cancelled' WHERE id=$1", [a]);
      await moveVisit(c, base + 20);
      sender.sent.length = 0;
      assert.deepEqual(await runAt(base + 1), { sent: 1, failed: 0 });
      assert.deepEqual(sender.sent.map(s => s.params.time), [clock(base + 1)]);
      assert.deepEqual(await runAt(base + 11), { sent: 1, failed: 0 });
      assert.deepEqual(sender.sent.map(s => s.params.time), [clock(base + 1), clock(base + 11)]);
      assert.deepEqual((await rowsOf(base, [b, d])).map(row => row[2]), ['sent', 'sent']);
      assert.deepEqual(await rowsOf(base, [a, c]), []);
    });

    await t.test('the first visit cancelled between the claim and the send: skipped, and the next visit is reminded later', async () => {
      const base = nextBase(), card = await newCard();
      const [a, b] = [await chainVisit(card, base, 60, { lead: 'day' }), await chainVisit(card, base + 1)];
      sender.sent.length = 0;
      // Cancelled while an earlier reminder of the batch is on its way: the claim is taken, the send is skipped.
      const early = await chainVisit(await newCard(), base - 1.5);
      sender.onSend = async () => { sender.onSend = null; await db.pool.query("UPDATE calendar_events SET status='cancelled' WHERE id=$1", [a]); };
      assert.deepEqual(await runAt(base, 132), { sent: 1, failed: 0 }); // The early visit goes first; the cancelled one is skipped.
      assert.deepEqual((await rowsOf(base, [a, b])).map(row => row[2]), ['skipped']);
      assert.deepEqual(await runAt(base + 1, 100), { sent: 1, failed: 0 });
      assert.equal(sender.sent.at(-1)!.params.time, clock(base + 1));
      assert.deepEqual((await rowsOf(base, [a, b])).map(row => row[2]), ['skipped', 'sent']);
      assert.equal((await rowsOf(base, [early])).length, 1);
    });

    await t.test('the first visit cancelled after the reminder went out: no second reminder', async () => {
      const base = nextBase(), card = await newCard();
      const [a, b] = [await chainVisit(card, base), await chainVisit(card, base + 1)];
      assert.deepEqual(await runAt(base), { sent: 1, failed: 0 });
      await db.pool.query("UPDATE calendar_events SET status='cancelled' WHERE id=$1", [a]);
      assert.deepEqual(await runAt(base + 1), { sent: 0, failed: 0 });
      assert.deepEqual((await rowsOf(base, [b])).map(row => row[2]), ['covered']);
    });

    await t.test('the first visit moved behind the others stays covered, with no second message', async () => {
      const base = nextBase(), card = await newCard();
      const [a, b] = [await chainVisit(card, base), await chainVisit(card, base + 1)];
      assert.deepEqual(await runAt(base), { sent: 1, failed: 0 });
      await moveVisit(a, base + 2);
      assert.deepEqual(await runAt(base + 1), { sent: 0, failed: 0 });
      assert.deepEqual(await runAt(base + 2), { sent: 0, failed: 0 });
      assert.deepEqual(await rowsOf(base, [a, b]), [[0, 0, 'sent', null, null], [1, 1, 'covered', 0, 0], [0, 2, 'covered', 0, 0]]);
    });

    await t.test('a covered visit moved to the front of the chain stays covered', async () => {
      const base = nextBase(), card = await newCard();
      const [a, b] = [await chainVisit(card, base + 1), await chainVisit(card, base + 2)];
      assert.deepEqual(await runAt(base + 1), { sent: 1, failed: 0 });
      await moveVisit(b, base);
      assert.deepEqual(await runAt(base + 1, 100), { sent: 0, failed: 0 });
      assert.deepEqual(await rowsOf(base, [a, b]), [[1, 0, 'covered', 0, 1], [0, 1, 'sent', null, null], [1, 2, 'covered', 0, 1]]);
    });

    await t.test('a covered visit moved inside the chain without changing the order stays covered', async () => {
      const base = nextBase(), card = await newCard();
      const [a, b] = [await chainVisit(card, base), await chainVisit(card, base + 1)];
      assert.deepEqual(await runAt(base), { sent: 1, failed: 0 });
      await moveVisit(b, base + 1.25);
      assert.deepEqual(await runAt(base + 1), { sent: 0, failed: 0 });
      assert.deepEqual((await rowsOf(base, [a, b])).map(row => row[2]), ['sent', 'covered', 'covered']);
    });

    await t.test('a covered visit moved out of the chain is reminded on its own', async () => {
      const base = nextBase(), card = await newCard();
      const [a, b, c] = [await chainVisit(card, base), await chainVisit(card, base + 1), await chainVisit(card, base + 2)];
      assert.deepEqual(await runAt(base), { sent: 1, failed: 0 });
      await moveVisit(b, base + 6); // Hours after the first: not back to back any more.
      await moveVisit(c, base + 24); // Another day.
      sender.sent.length = 0;
      assert.deepEqual(await runAt(base + 6), { sent: 1, failed: 0 });
      assert.deepEqual(await runAt(base + 24), { sent: 1, failed: 0 });
      assert.deepEqual(sender.sent.map(s => s.params.time), [clock(base + 6), clock(base + 24)]);
    });

    await t.test('a whole chain moved to another time is reminded anew; a visit added right after the sent chain gets its own reminder', async () => {
      const base = nextBase(), card = await newCard(), other = await newCard();
      const [a, b] = [await chainVisit(card, base), await chainVisit(card, base + 1)];
      const [c, d] = [await chainVisit(other, base + 10), await chainVisit(other, base + 11)];
      assert.deepEqual(await runAt(base), { sent: 1, failed: 0 });
      assert.deepEqual(await runAt(base + 10), { sent: 1, failed: 0 });
      await moveVisit(a, base + 4); await moveVisit(b, base + 5);
      const added = await chainVisit(other, base + 12);
      sender.sent.length = 0;
      assert.deepEqual(await runAt(base + 4), { sent: 1, failed: 0 });
      assert.deepEqual(sender.sent.map(s => s.params.time), [clock(base + 4)]);
      assert.deepEqual(await runAt(base + 12), { sent: 1, failed: 0 });
      assert.deepEqual(sender.sent.map(s => s.params.time), [clock(base + 4), clock(base + 12)]);
      assert.deepEqual((await rowsOf(base, [c, d, added])).map(row => row[2]), ['sent', 'covered', 'sent']);
    });

    await t.test('a chain counts once in every limit and in the month\'s count', async () => {
      const base = nextBase(), card = await newCard();
      const masterId = await danaId();
      const visits = [await chainVisit(card, base), await chainVisit(card, base + 1), await chainVisit(card, base + 2)];
      const counted = async (where: string) => Number((await db.pool.query(`SELECT count(*) FROM client_reminders WHERE master_id=$1 AND status NOT IN ('skipped','covered') AND ${where}`,
        [masterId])).rows[0].count);
      const day = await counted("claimed_at > now() - interval '24 hours'");
      const month = await counted("claimed_at >= date_trunc('month', now() AT TIME ZONE 'Asia/Almaty') AT TIME ZONE 'Asia/Almaty'");
      const usedBefore = (await call('/subscription', 'GET', undefined, master)).body.reminders.used;
      // The limits leave room for exactly one more reminder: a chain of three must fit.
      [reminders.dailyLimitPerClient, reminders.dailyLimitPerMaster, reminders.monthlyLimitPerMaster] = [1, day + 1, month + 1];
      try {
        sender.sent.length = 0;
        assert.deepEqual(await runAt(base), { sent: 1, failed: 0 });
        assert.deepEqual((await rowsOf(base, visits)).map(row => row[2]), ['sent', 'covered', 'covered']);
        assert.equal((await call('/subscription', 'GET', undefined, master)).body.reminders.used, usedBefore + 1);
        // Moving a visit inside the chain restores a covered row: it counts for nothing either.
        await moveVisit(visits[2]!, base + 2.25);
        assert.deepEqual(await runAt(base + 2), { sent: 0, failed: 0 });
        assert.equal(await counted("claimed_at > now() - interval '24 hours'"), day + 1);
        assert.equal((await call('/subscription', 'GET', undefined, master)).body.reminders.used, usedBefore + 1);
        // The limits are used up: the next chain of this card is not reminded, as before.
        const later = await chainVisit(card, base + 30);
        assert.deepEqual(await runAt(base + 30), { sent: 0, failed: 0 });
        assert.deepEqual(await rowsOf(base, [later]), []);
      } finally {
        [reminders.dailyLimitPerClient, reminders.dailyLimitPerMaster, reminders.monthlyLimitPerMaster] = [5, 40, 150];
      }
    });

    await t.test('one client gets at most five reminders in 24 hours', async () => {
      const id = await book(master, 17, true, '+77000000020');
      await fill(await danaId(), id, 5, 'now()');
      sender.sent.length = 0;
      assert.deepEqual(await runBefore(17), { sent: 0, failed: 0 }); // The master is far from the daily 40.
      assert.deepEqual(await runBefore(17, 60), { sent: 0, failed: 0 });
    });

    await t.test('a master gets at most 150 reminders in a calendar month, Kazakhstan time', async () => {
      const masterId = await danaId();
      // Only the month counts here; the earlier fills also fall into the last 24 hours.
      reminders.dailyLimitPerMaster = 1000;
      const monthStart = "date_trunc('month', now() AT TIME ZONE 'Asia/Almaty') AT TIME ZONE 'Asia/Almaty'";
      const used = Number((await db.pool.query(`SELECT count(*) FROM client_reminders WHERE master_id=$1 AND status NOT IN ('skipped', 'covered') AND claimed_at >= ${monthStart}`, [masterId])).rows[0].count);
      const oldVisit = (await db.pool.query('SELECT id FROM calendar_events WHERE master_id=$1 AND starts_at=$2', [masterId, at(9).toJSDate()])).rows[0].id;
      await fill(masterId, oldVisit, 149 - used, `${monthStart} + interval '1 second'`);
      await fill(masterId, oldVisit, 30, `${monthStart} - interval '1 second'`); // Last month: does not count.
      // Next day, so the hours are free; each visit has its own client.
      await book(master, 24 + 10, true);
      await book(master, 24 + 13, true);
      sender.sent.length = 0;
      await runBefore(24 + 10);
      await runBefore(24 + 13);
      reminders.dailyLimitPerMaster = 40;
      assert.deepEqual(sender.sent.map(s => s.params.time), ['10:00']);
    });

    await t.test('without a sender the job does nothing', async () => {
      const off = new ClientRemindersService(db, null);
      assert.equal(off.enabled, false);
      await book(master, 21, true);
      assert.deepEqual(await off.runOnce(at(21).minus({ minutes: 110 }).toJSDate()), { sent: 0, failed: 0 });
      assert.equal(Number((await db.pool.query('SELECT count(*) FROM client_reminders WHERE starts_at=$1', [at(21).toJSDate()])).rows[0].count), 0);
    });
  } finally { if (app) await app.close(); await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`); await admin.end(); await gotrue.close(); }
});
