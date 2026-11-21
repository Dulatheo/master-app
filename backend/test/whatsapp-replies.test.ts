import 'dotenv/config';
import assert from 'node:assert/strict';
import { createHmac, randomUUID } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { test } from 'node:test';
import { INestApplication } from '@nestjs/common';
import { Pool } from 'pg';
import { createApp } from '../src/app';
import { ClientRemindersService, ReminderParams, ReminderSender } from '../src/client-reminders';
import { configuration } from '../src/config';
import { Database } from '../src/database';
import { NotificationsService } from '../src/notifications';
import { ClientContactService } from '../src/client-contact';
import { replyLanguage, replyText, TextSender, WhatsAppRepliesService } from '../src/whatsapp-replies';
import { WhatsAppWebhookConfig } from '../src/whatsapp-webhook';
import { WorkspaceService } from '../src/workspace';

const webhook: WhatsAppWebhookConfig = { verifyToken: 'a'.repeat(64), appSecret: 'test'.repeat(8) };

class FakeSender implements ReminderSender {
  readonly language = 'ru';
  readonly sent: Array<{ phone: string; params: ReminderParams; token: string; contact?: string | null }> = [];
  async send(phone: string, params: ReminderParams, token: string, contact?: string | null) {
    this.sent.push({ phone, params, token, contact });
    return { outcome: 'sent' as const, messageId: 'wamid.TEST' };
  }
}

class FakeTexts implements TextSender {
  readonly language = 'ru';
  readonly texts: Array<{ phone: string; text: string }> = [];
  async sendText(phone: string, text: string) { this.texts.push({ phone, text }); return true; }
  get last() { return this.texts.at(-1)?.text; }
}

test('answers come from localization/strings.json in the template\'s language', () => {
  const visit = { starts_at: new Date('2026-11-18T11:00:00Z'), timezone: 'Asia/Almaty' };
  assert.equal(replyText('ru', 'confirmed', visit), 'Спасибо! Запись подтверждена, мастер ждёт вас 18 ноября в 16:00.');
  assert.equal(replyText('en', 'cancelled', visit), 'Your visit on 18 November at 16:00 is cancelled. The master has been notified.');
  assert.match(replyText('kk_KZ', 'confirmed', visit), /^Рақмет! .*16:00\.$/);
  assert.equal(replyLanguage('ru_RU'), 'ru');
  assert.equal(replyLanguage('de'), 'ru');
  for (const language of ['ru', 'kk', 'en']) assert.doesNotMatch(replyText(language, 'cancelled', visit), /%\d\$@/);
});

test('reminder buttons and answers against an isolated PostgreSQL schema', async t => {
  process.env.NODE_ENV = 'test';
  const schema = `test_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: configuration().databaseUrl });
  let app: INestApplication | undefined;
  const sender = new FakeSender();
  const texts = new FakeTexts();
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await admin.connect();
    try {
      await setup.query(`SET search_path=${schema},public`);
      for (const file of (await readdir('migrations')).filter(f => f.endsWith('.sql')).sort()) await setup.query(await readFile(`migrations/${file}`, 'utf8'));
    } finally { setup.release(); }
    const db = new Database({ options: `-c search_path=${schema},public` });
    app = await createApp({ database: db, quiet: true, pushTransports: [], reminderSender: sender, whatsappWebhook: webhook, whatsappTextSender: texts });
    await app.listen(0, '127.0.0.1');
    const url = `${await app.getUrl()}/v1/whatsapp/webhook`;
    const reminders = app.get(ClientRemindersService);
    const replies = app.get(WhatsAppRepliesService);

    // A Premium master with three reminded visits, three days ahead, one hour apart or more.
    const master = randomUUID();
    await db.pool.query('INSERT INTO masters(id,phone,profile) VALUES($1,$2,$3)', [master, '+77000000001',
      JSON.stringify({ firstName: 'Дулат', lastName: 'Тест', timezone: 'Asia/Almaty', city: 'Алматы', address: 'Сатпаева 55' })]);
    await db.pool.query(`INSERT INTO subscriptions(master_id,store,product_id,store_subscription_id,expires_at)
      VALUES($1,'apple','me.jazu.app.premium.monthly','test',now()+interval '1 year')`, [master]);
    const start = new Date(Date.now() + 3 * 86_400_000); start.setUTCMinutes(0, 0, 0);
    const visit = async (phone: string, hours: number) => {
      const client = randomUUID(), id = randomUUID(), at = new Date(start.getTime() + hours * 3_600_000);
      await db.pool.query("INSERT INTO clients(id,master_id,name,phone) VALUES($1,$2,'Асем',$3)", [client, master, phone]);
      await db.pool.query(`INSERT INTO calendar_events(id,master_id,kind,client_id,starts_at,ends_at,remind_client,created_at)
        VALUES($1,$2,'booking',$3,$4,$5,true,now()-interval '1 day')`, [id, master, client, at, new Date(at.getTime() + 3_600_000)]);
      return { id, at };
    };
    const a = await visit('+77011111111', 0), b = await visit('+77022222222', 2), c = await visit('+77033333333', 4);
    // The master's break after visit b goes with its cancellation.
    await db.pool.query("INSERT INTO calendar_events(id,master_id,kind,starts_at,ends_at,parent_id) VALUES($1,$2,'break',$3,$4,$5)",
      [randomUUID(), master, new Date(b.at.getTime() + 3_600_000), new Date(b.at.getTime() + 4_200_000), b.id]);
    for (const v of [a, b, c]) await reminders.runOnce(new Date(v.at.getTime() - 100 * 60_000));
    const token = (phone: string) => sender.sent.find(s => s.phone === phone)!.token;

    let ids = 0;
    /** A webhook update as Meta posts it, signed with the app secret. */
    const post = async (from: string, message: Record<string, unknown>) => {
      const body = JSON.stringify({ object: 'whatsapp_business_account', entry: [{ id: '1', changes: [{ field: 'messages',
        value: { messaging_product: 'whatsapp', messages: [{ from, id: `wamid.${ids++}`, timestamp: '1', ...message }] } }] }] });
      const response = await fetch(url, { method: 'POST', body, headers: { 'Content-Type': 'application/json',
        'X-Hub-Signature-256': 'sha256=' + createHmac('sha256', webhook.appSecret).update(body).digest('hex') } });
      assert.equal(response.status, 200);
    };
    const tap = (from: string, payload: string) => post(from, { type: 'button', button: { payload, text: 'x' } });
    const reminder = async (event: string) => (await db.pool.query('SELECT client_reply, client_replied_at FROM client_reminders WHERE event_id=$1', [event])).rows[0];
    const status = async (event: string) => (await db.pool.query('SELECT status FROM calendar_events WHERE id=$1', [event])).rows[0].status;

    await t.test('each reminder carries its own random token', () => {
      assert.equal(sender.sent.length, 3);
      for (const sent of sender.sent) assert.match(sent.token, /^[a-f0-9]{32}$/);
      assert.equal(new Set(sender.sent.map(s => s.token)).size, 3);
    });

    await t.test('"Confirm" records the answer once and thanks the client', async () => {
      await tap('77011111111', `confirm:${token('+77011111111')}`);
      const first = await reminder(a.id);
      assert.equal(first.client_reply, 'confirmed');
      assert.match(texts.last ?? '', /^Спасибо! Запись подтверждена, мастер ждёт вас \d+ \S+ в \d\d:00\.$/);
      assert.equal(texts.texts.at(-1)!.phone, '77011111111');
      await tap('77011111111', `confirm:${token('+77011111111')}`);
      assert.deepEqual((await reminder(a.id)).client_replied_at, first.client_replied_at);
      // One notification for the master, shown only to apps that know the kind.
      assert.deepEqual((await db.pool.query('SELECT kind FROM notifications WHERE master_id=$1 AND event_id=$2', [master, a.id])).rows, [{ kind: 'booking_confirmed' }]);
      const feed = app!.get(NotificationsService);
      const legacy = await feed.feed(master, {});
      assert.deepEqual([legacy.items.length, legacy.unreadCount], [0, 0]);
      const current = await feed.feed(master, { confirmations: '1' });
      assert.deepEqual(current.items.map(item => item.kind), ['booking_confirmed']);
      assert.ok((current.items[0]!.event as { clientConfirmedAt: unknown }).clientConfirmedAt instanceof Date);
    });

    await t.test('a token from another number does nothing', async () => {
      await tap('77099999999', `cancel:${token('+77022222222')}`);
      assert.equal(texts.last, replyText('ru', 'notFound'));
      assert.equal(await status(b.id), 'scheduled');
      await tap('77033333333', `confirm:${'0'.repeat(32)}`);
      assert.equal(texts.last, replyText('ru', 'notFound'));
    });

    await t.test('"Cancel" frees the slot and tells the master, as a web cancellation does', async () => {
      await tap('77022222222', `cancel:${token('+77022222222')}`);
      assert.equal(await status(b.id), 'cancelled');
      assert.equal((await reminder(b.id)).client_reply, 'cancelled');
      assert.equal((await db.pool.query('SELECT count(*)::int AS n FROM calendar_events WHERE parent_id=$1', [b.id])).rows[0].n, 0);
      assert.deepEqual((await db.pool.query('SELECT kind FROM notifications WHERE master_id=$1 AND event_id=$2', [master, b.id])).rows, [{ kind: 'booking_cancelled' }]);
      assert.match(texts.last ?? '', /^Запись на \d+ \S+ в \d\d:00 отменена\. Мастер получил уведомление\.$/);
      await tap('77022222222', `confirm:${token('+77022222222')}`);
      assert.equal(texts.last, replyText('ru', 'alreadyCancelled'));
      // A confirmed visit can still be cancelled.
      await tap('77011111111', `cancel:${token('+77011111111')}`);
      assert.equal(await status(a.id), 'cancelled');
    });

    await t.test('a visit cancelled by the client and restored by the master can be confirmed again', async () => {
      assert.equal((await reminder(b.id)).client_reply, 'cancelled');
      await app!.get(WorkspaceService).restore(master, b.id);
      assert.equal(await status(b.id), 'scheduled');
      await tap('77022222222', `confirm:${token('+77022222222')}`);
      assert.match(texts.last ?? '', /^Спасибо! Запись подтверждена/);
      assert.equal((await reminder(b.id)).client_reply, 'confirmed');
      assert.deepEqual((await db.pool.query('SELECT kind FROM notifications WHERE master_id=$1 AND event_id=$2 ORDER BY created_at', [master, b.id])).rows,
        [{ kind: 'booking_cancelled' }, { kind: 'booking_confirmed' }]);
      const event = (await app!.get(NotificationsService).feed(master, { confirmations: '1' })).items.find(item => item.kind === 'booking_confirmed' && (item.event as { id: string }).id === b.id);
      assert.ok((event!.event as { clientConfirmedAt: unknown }).clientConfirmedAt instanceof Date);
    });

    await t.test('a moved or started visit does not take the tap', async () => {
      await db.pool.query("UPDATE calendar_events SET starts_at=starts_at+interval '30 minutes', ends_at=ends_at+interval '30 minutes' WHERE id=$1", [c.id]);
      await tap('77033333333', `confirm:${token('+77033333333')}`);
      assert.equal(texts.last, replyText('ru', 'changed'));
      assert.equal((await reminder(c.id)).client_reply, null);
      await db.pool.query("UPDATE calendar_events SET starts_at=starts_at-interval '30 minutes', ends_at=ends_at-interval '30 minutes' WHERE id=$1", [c.id]);
      await replies.handle([{ field: 'messages', value: { messages: [{ from: '77033333333', id: 'wamid.late', type: 'button',
        button: { payload: `cancel:${token('+77033333333')}` } }] } }], new Date(c.at.getTime() + 60_000));
      assert.equal(texts.last, replyText('ru', 'started'));
      assert.equal(await status(c.id), 'scheduled');
    });

    await t.test('a visit the master cancels between the first check and the lock is not confirmed', async () => {
      const raced = await visit('+77066666666', 8);
      await reminders.runOnce(new Date(raced.at.getTime() - 100 * 60_000));
      const service = replies as unknown as { tapped: (...args: unknown[]) => Promise<unknown> };
      const original = service.tapped.bind(replies);
      service.tapped = async (...args: unknown[]) => {
        const row = await original(...args);
        // The first, unlocked read: the master cancels right after it.
        if (args.length === 2) await db.pool.query("UPDATE calendar_events SET status='cancelled' WHERE master_id=$1 AND id=$2", [master, raced.id]);
        return row;
      };
      try { await tap('77066666666', `confirm:${token('+77066666666')}`); } finally { service.tapped = original; }
      assert.equal(texts.last, replyText('ru', 'alreadyCancelled'));
      assert.equal((await reminder(raced.id)).client_reply, null);
      assert.equal((await db.pool.query('SELECT count(*)::int AS n FROM notifications WHERE master_id=$1 AND event_id=$2', [master, raced.id])).rows[0].n, 0);
    });

    await t.test('"Write to the master": the link follows the master\'s switch and number; reminders carry the code only while it is on', async () => {
      const contacts = app!.get(ClientContactService);
      assert.deepEqual(await contacts.get(master), { enabled: false, phone: '+77000000001' });
      await contacts.save(master, { enabled: true, phone: '+77017778899' });
      const code = (await db.pool.query('SELECT code FROM client_contact WHERE master_id=$1', [master])).rows[0].code as string;
      const site = await app!.getUrl();
      const open = (path: string) => fetch(`${site}/c/${path}`, { redirect: 'manual' });
      const opened = await open(code);
      assert.equal(opened.status, 302);
      assert.equal(opened.headers.get('location'), 'https://wa.me/77017778899');
      const later = await visit('+77077777777', 10);
      await reminders.runOnce(new Date(later.at.getTime() - 100 * 60_000));
      assert.equal(sender.sent.at(-1)!.contact, code);
      await contacts.save(master, { enabled: false, phone: '+77017778899' });
      const off = await open(code);
      assert.equal(off.status, 404);
      assert.match(await off.text(), /не принимает сообщения/);
      assert.equal((await open('not-a-code')).status, 404);
      await assert.rejects(contacts.save(master, { enabled: true, phone: '87017778899' }));
    });

    await t.test('free text gets the automatic answer once per number; duplicates and reactions get nothing', async () => {
      const before = texts.texts.length;
      const update = (id: string, type: string, now?: Date) => replies.handle([{ field: 'messages',
        value: { messages: [{ from: '77044444444', id, type, text: { body: 'Опоздаю на 10 минут' } }] } }], now);
      await update('wamid.t1', 'text');
      await update('wamid.t1', 'text');
      await update('wamid.t2', 'text');
      await update('wamid.t3', 'reaction');
      assert.equal(texts.texts.length, before + 1);
      assert.equal(texts.last, replyText('ru', 'automatic'));
      await update('wamid.t4', 'text', new Date(Date.now() + 7 * 3_600_000));
      assert.equal(texts.texts.length, before + 2);
      // Delivery statuses and malformed messages are ignored.
      await replies.handle([{ field: 'messages', value: { statuses: [{ id: 'x' }] } }, { field: 'messages', value: { messages: [{ from: 'abc' }] } }]);
      assert.equal(texts.texts.length, before + 2);
    });
  } finally {
    await app?.close();
    await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`);
    await admin.end();
  }
});
