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

    // Chains: visits of one client card back to back, one reminder for all. Each test has its own days, so the job's window never reaches the next.
    let slot = 0;
    const chain = async (phone: string, offsets: number[]) => {
      const base = 100 + 48 * slot++, client = randomUUID();
      await db.pool.query("INSERT INTO clients(id,master_id,name,phone) VALUES($1,$2,'Асем',$3)", [client, master, phone]);
      const visits = [];
      for (const offset of offsets) {
        const id = randomUUID(), at = new Date(start.getTime() + (base + offset) * 3_600_000);
        await db.pool.query(`INSERT INTO calendar_events(id,master_id,kind,client_id,starts_at,ends_at,remind_client,created_at)
          VALUES($1,$2,'booking',$3,$4,$5,true,now()-interval '1 day')`, [id, master, client, at, new Date(at.getTime() + 3_600_000)]);
        visits.push({ id, at });
      }
      return { base, visits };
    };
    /** Runs the job as it would a hundred minutes before hour [base + offset]. */
    const remind = (base: number, offset = 0, minutes = 100) => reminders.runOnce(new Date(start.getTime() + (base + offset) * 3_600_000 - minutes * 60_000));
    const move = (id: string, base: number, offset: number) => db.pool.query('UPDATE calendar_events SET starts_at=$2, ends_at=$2::timestamptz+interval \'1 hour\' WHERE id=$1',
      [id, new Date(start.getTime() + (base + offset) * 3_600_000)]);
    const replyAt = (key: 'confirmed' | 'cancelled', at: Date) => replyText('ru', key, { starts_at: at, timezone: 'Asia/Almaty' });
    const kinds = async (ids: string[]) => (await db.pool.query('SELECT kind, count(*)::int AS n FROM notifications WHERE master_id=$1 AND event_id=ANY($2) GROUP BY kind', [master, ids])).rows;
    const replyRows = async (ids: string[]) => (await db.pool.query('SELECT event_id, client_reply FROM client_reminders WHERE event_id=ANY($1) AND client_reply IS NOT NULL ORDER BY starts_at', [ids])).rows;
    const confirmedAt = async (ids: string[]) => (await app!.get(NotificationsService).feed(master, { confirmations: '1' })).items
      .filter(item => item.kind === 'booking_confirmed' && ids.includes((item.event as { id: string }).id))
      .map(item => [(item.event as { id: string }).id, (item.event as { clientConfirmedAt: unknown }).clientConfirmedAt instanceof Date]);

    await t.test('"Confirm" on a chain confirms every visit of it, once', async () => {
      const { base, visits } = await chain('+77100000001', [0, 1, 2]);
      const ids = visits.map(v => v.id);
      const before = sender.sent.length;
      await remind(base);
      assert.equal(sender.sent.length, before + 1);
      const first = sender.sent.at(-1)!.token;
      await tap('77100000001', `confirm:${first}`);
      assert.equal(texts.last, replyAt('confirmed', visits[0]!.at));
      assert.deepEqual((await replyRows(ids)).map(r => r.client_reply), ['confirmed', 'confirmed', 'confirmed']);
      assert.deepEqual(await kinds(ids), [{ kind: 'booking_confirmed', n: 3 }]);
      assert.deepEqual((await confirmedAt(ids)).map(row => row[1]), [true, true, true]);
      await tap('77100000001', `confirm:${first}`);
      assert.deepEqual(await kinds(ids), [{ kind: 'booking_confirmed', n: 3 }]);
    });

    await t.test('the answer shows the visit in the master\'s zone: a US master without one is in New York', async () => {
      const saved = (await db.pool.query('SELECT country, profile FROM masters WHERE id=$1', [master])).rows[0];
      await db.pool.query("UPDATE masters SET country='US', profile=profile-'timezone' WHERE id=$1", [master]);
      try {
        const { base, visits } = await chain('+77100000009', [0]);
        await remind(base);
        await tap('77100000009', `confirm:${sender.sent.at(-1)!.token}`);
        assert.equal(texts.last, replyText('ru', 'confirmed', { starts_at: visits[0]!.at, timezone: 'America/New_York' }));
        assert.notEqual(texts.last, replyAt('confirmed', visits[0]!.at));
      } finally {
        await db.pool.query('UPDATE masters SET country=$2, profile=$3 WHERE id=$1', [master, saved.country, saved.profile]);
      }
    });

    await t.test('"Cancel" on a chain cancels every visit and the master\'s breaks after them', async () => {
      const { base, visits } = await chain('+77100000002', [0, 1, 2]);
      const ids = visits.map(v => v.id);
      await db.pool.query("INSERT INTO calendar_events(id,master_id,kind,starts_at,ends_at,parent_id) VALUES($1,$2,'break',$3,$4,$5)",
        [randomUUID(), master, new Date(visits[2]!.at.getTime() + 3_600_000), new Date(visits[2]!.at.getTime() + 4_200_000), visits[2]!.id]);
      await remind(base);
      await tap('77100000002', `cancel:${sender.sent.at(-1)!.token}`);
      assert.equal(texts.last, replyAt('cancelled', visits[0]!.at));
      for (const id of ids) assert.equal(await status(id), 'cancelled');
      assert.equal((await db.pool.query('SELECT count(*)::int AS n FROM calendar_events WHERE parent_id=ANY($1)', [ids])).rows[0].n, 0);
      assert.deepEqual(await kinds(ids), [{ kind: 'booking_cancelled', n: 3 }]);
      assert.deepEqual((await replyRows(ids)).map(r => r.client_reply), ['cancelled', 'cancelled', 'cancelled']);
    });

    for (const button of ['confirm', 'cancel'] as const) {
      await t.test(`"${button}" after the first visit was moved behind the others acts on both visits`, async () => {
        const phone = `+7711000001${button === 'confirm' ? 1 : 2}`;
        const { base, visits: [a, b] } = await chain(phone, [0, 1]);
        await remind(base);
        const token = sender.sent.at(-1)!.token;
        await move(a!.id, base, 2);
        // No job pass in between: the tap itself restores the cover.
        await tap(phone.slice(1), `${button}:${token}`);
        // The second visit is the first now.
        assert.equal(texts.last, replyAt(button === 'confirm' ? 'confirmed' : 'cancelled', b!.at));
        const expected = button === 'confirm' ? 'scheduled' : 'cancelled';
        assert.equal(await status(a!.id), expected);
        assert.equal(await status(b!.id), expected);
        assert.deepEqual((await replyRows([a!.id, b!.id])).map(r => r.client_reply), [button === 'confirm' ? 'confirmed' : 'cancelled', button === 'confirm' ? 'confirmed' : 'cancelled']);
        if (button === 'confirm') assert.deepEqual((await confirmedAt([a!.id, b!.id])).map(row => row[1]), [true, true]);
      });

      await t.test(`"${button}" after a covered visit became the first acts on both visits`, async () => {
        const phone = `+7712000001${button === 'confirm' ? 1 : 2}`;
        const { base, visits: [a, b] } = await chain(phone, [1, 2]);
        await remind(base, 1);
        const token = sender.sent.at(-1)!.token;
        await move(b!.id, base, 0);
        // No job pass in between.
        await tap(phone.slice(1), `${button}:${token}`);
        // The moved visit is the first now.
        assert.equal(texts.last, replyAt(button === 'confirm' ? 'confirmed' : 'cancelled', new Date(start.getTime() + base * 3_600_000)));
        const expected = button === 'confirm' ? 'scheduled' : 'cancelled';
        assert.equal(await status(a!.id), expected);
        assert.equal(await status(b!.id), expected);
        assert.equal((await replyRows([a!.id, b!.id])).length, 2);
      });
    }

    for (const button of ['confirm', 'cancel'] as const) {
      await t.test(`"${button}" still acts on the whole chain after Premium ran out and a visit was moved inside it`, async () => {
        const phone = `+7716000001${button === 'confirm' ? 1 : 2}`;
        const { base, visits: [a, b] } = await chain(phone, [0, 1]);
        await remind(base);
        const token = sender.sent.at(-1)!.token;
        await db.pool.query("UPDATE subscriptions SET expires_at=now()-interval '1 minute' WHERE master_id=$1", [master]);
        try {
          await move(a!.id, base, 2);
          await tap(phone.slice(1), `${button}:${token}`);
        } finally { await db.pool.query("UPDATE subscriptions SET expires_at=now()+interval '1 year' WHERE master_id=$1", [master]); }
        const expected = button === 'confirm' ? 'scheduled' : 'cancelled';
        assert.equal(await status(a!.id), expected);
        assert.equal(await status(b!.id), expected);
        assert.equal((await replyRows([a!.id, b!.id])).length, 2);
      });
    }

    await t.test('visits changed before the tap are left alone: the tap acts on the rest', async () => {
      const { base, visits: [a, b, c] } = await chain('+77130000001', [0, 1, 2]);
      await remind(base);
      const token = sender.sent.at(-1)!.token;
      await db.pool.query("UPDATE calendar_events SET status='cancelled' WHERE id=$1", [b!.id]);
      await move(c!.id, base, 20); // Out of the chain.
      await tap('77130000001', `cancel:${token}`);
      assert.equal(await status(a!.id), 'cancelled');
      assert.equal(await status(c!.id), 'scheduled');
      assert.deepEqual(await kinds([a!.id, b!.id, c!.id]), [{ kind: 'booking_cancelled', n: 1 }]);
      assert.equal(texts.last, replyAt('cancelled', a!.at));
    });

    await t.test('when no visit of the chain can take the tap the answer is the one for a single visit', async () => {
      const cancelled = await chain('+77140000001', [0, 1]);
      await remind(cancelled.base);
      const cancelledToken = sender.sent.at(-1)!.token;
      await db.pool.query("UPDATE calendar_events SET status='cancelled' WHERE id=ANY($1)", [cancelled.visits.map(v => v.id)]);
      await tap('77140000001', `confirm:${cancelledToken}`);
      assert.equal(texts.last, replyText('ru', 'alreadyCancelled'));
      const moved = await chain('+77140000002', [0, 1]);
      await remind(moved.base);
      const movedToken = sender.sent.at(-1)!.token;
      await move(moved.visits[0]!.id, moved.base, 20); await move(moved.visits[1]!.id, moved.base, 30);
      await tap('77140000002', `cancel:${movedToken}`);
      assert.equal(texts.last, replyText('ru', 'changed'));
      const started = await chain('+77140000003', [0, 1]);
      await remind(started.base);
      const startedToken = sender.sent.at(-1)!.token;
      await replies.handle([{ field: 'messages', value: { messages: [{ from: '77140000003', id: 'wamid.chain-late', type: 'button',
        button: { payload: `cancel:${startedToken}` } }] } }], new Date(started.visits[1]!.at.getTime() + 60_000));
      assert.equal(texts.last, replyText('ru', 'started'));
      for (const v of [...moved.visits, ...started.visits]) assert.equal(await status(v.id), 'scheduled');
    });

    await t.test('a covered visit has no token of its own; another number cannot tap a chain\'s buttons', async () => {
      const { base, visits } = await chain('+77150000001', [0, 1]);
      await remind(base);
      const token = sender.sent.at(-1)!.token;
      assert.equal((await db.pool.query("SELECT count(*)::int AS n FROM client_reminders WHERE event_id=$1 AND status='covered'", [visits[1]!.id])).rows[0].n, 1);
      await tap('77150000001', `cancel:${'1'.repeat(32)}`);
      assert.equal(texts.last, replyText('ru', 'notFound'));
      await tap('77099999998', `cancel:${token}`);
      assert.equal(texts.last, replyText('ru', 'notFound'));
      for (const v of visits) assert.equal(await status(v.id), 'scheduled');
      // The covered row's own token, even if someone knew it, opens nothing.
      const covered = (await db.pool.query("SELECT button_token FROM client_reminders WHERE event_id=$1 AND status='covered'", [visits[1]!.id])).rows[0].button_token;
      await tap('77150000001', `cancel:${covered}`);
      assert.equal(texts.last, replyText('ru', 'notFound'));
      assert.equal(await status(visits[1]!.id), 'scheduled');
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
