import 'dotenv/config';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { test } from 'node:test';
import { INestApplication } from '@nestjs/common';
import { DateTime } from 'luxon';
import { Pool } from 'pg';
import { createApp } from '../src/app';
import { ClientRemindersService, ReminderParams, ReminderSender, SendResult } from '../src/client-reminders';
import { configuration } from '../src/config';
import { masterTimezone, masterTimezoneSql } from '../src/countries';
import { Database } from '../src/database';
import { ExpensesService } from '../src/expenses';
import { PushService } from '../src/push';
import { DeliveryResult, PushDevice, PushMessage, PushTransport } from '../src/push-delivery';
import { AuthGateway, AuthUser } from '../src/supabase-auth';
import { grantPremium } from './premium';

test('a master\'s zone: the profile\'s, else the country\'s default', () => {
  // Kazakhstan exactly as before: the stored zone, else Asia/Almaty.
  assert.equal(masterTimezone('KZ', undefined), 'Asia/Almaty');
  assert.equal(masterTimezone('KZ', ''), 'Asia/Almaty');
  assert.equal(masterTimezone('KZ', 'Asia/Almaty'), 'Asia/Almaty');
  assert.equal(masterTimezone('KZ', 'Not/AZone'), 'Asia/Almaty');
  assert.equal(masterTimezone(undefined, null), 'Asia/Almaty');
  assert.equal(masterTimezone('US', undefined), 'America/New_York');
  assert.equal(masterTimezone('CA', null), 'America/Toronto');
  assert.equal(masterTimezone('US', 'America/Los_Angeles'), 'America/Los_Angeles');
  assert.equal(masterTimezone('US', 'Not/AZone'), 'America/New_York');
  // Only zones countries.ts knows are used; PostgreSQL would read "UTC+5" as UTC-5, luxon as UTC+5.
  assert.equal(masterTimezone('KZ', 'UTC+5'), 'Asia/Almaty');
  assert.equal(masterTimezone('US', 'UTC+5'), 'America/New_York');
  assert.equal(masterTimezone('US', 'Europe/London'), 'America/New_York');
  assert.equal(masterTimezone('US', 'America/Chicago'), 'America/Chicago');
  assert.throws(() => masterTimezoneSql("m'; --"), /bad alias/);
});

class FakeSender implements ReminderSender {
  readonly language = 'en';
  readonly sent: Array<{ phone: string; params: ReminderParams }> = [];
  async send(phone: string, params: ReminderParams): Promise<SendResult> {
    this.sent.push({ phone, params });
    return { outcome: 'sent', messageId: 'wamid.TEST' };
  }
}

class FakeTransport implements PushTransport {
  readonly platforms: PushDevice['platform'][] = ['android'];
  readonly sent: Array<{ device: PushDevice; message: PushMessage }> = [];
  async send(device: PushDevice, message: PushMessage): Promise<DeliveryResult> { this.sent.push({ device: { ...device }, message }); return { outcome: 'sent' }; }
}

test('days, months and times in each master\'s own zone', async t => {
  const phones = ['+77000000031', '+77000000032', '+15550000033', '+15550000034', '+15550000035'];
  const saved = { ...process.env };
  Object.assign(process.env, { NODE_ENV: 'test', DEV_PHONE_ALLOWLIST: phones.join(',') });
  const schema = `test_zone_${randomUUID().replaceAll('-', '')}`;
  const admin = new Pool({ connectionString: configuration().databaseUrl });
  const users = new Map<string, AuthUser>();
  const userFor = (phone: string) => { if (!users.has(phone)) users.set(phone, { id: randomUUID(), phone }); return users.get(phone)!; };
  const provider: AuthGateway = {
    health: async () => {}, requestCode: async () => {}, logout: async () => {},
    verify: async phone => ({ accessToken: `access:${phone}`, refreshToken: `refresh:${phone}`, expiresAt: Date.now() + 3_600_000, user: userFor(phone) }),
    refresh: async () => { throw new Error('not used'); },
    user: async token => userFor(token.slice('access:'.length)),
  };
  const sender = new FakeSender();
  const android = new FakeTransport();
  let app: INestApplication | undefined;
  try {
    await admin.query(`CREATE SCHEMA ${schema}`);
    const setup = await admin.connect();
    try {
      await setup.query(`SET search_path=${schema},public`);
      for (const name of (await readdir('migrations')).filter(n => n.endsWith('.sql')).sort()) await setup.query(await readFile(`migrations/${name}`, 'utf8'));
    } finally { setup.release(); }
    const db = new Database({ options: `-c search_path=${schema},public` });
    app = await createApp({ database: db, auth: provider, quiet: true, pushTransports: [android], reminderSender: sender });
    await app.listen(0, '127.0.0.1');
    const base = `${await app.getUrl()}/v1`;
    const reminders = app.get(ClientRemindersService);
    const push = app.get(PushService);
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
      return { token: verified.body.token as string, id: verified.body.master.id as string };
    };
    const profile = (timezone: string, currency: string) => ({ firstName: 'Test', lastName: 'Master', email: '', dateOfBirth: null, specialization: null,
      experienceIndex: null, city: 'City', region: '', address: 'Street 1', apartment: '', floor: '', entrance: '', additionalInfo: '', timezone, currency,
      services: [{ id: randomUUID(), name: 'Manicure', minutes: 60, priceMinor: 10_000 }],
      hours: { weekdays: [0, 1, 2, 3, 4, 5, 6], start: 480, end: 1320, breakStart: 840, breakEnd: 840 } });
    // A Kazakhstan master with the zone in the profile, and one without; a US master without a zone (New York, the
    // country's default), one in Los Angeles (not the default) and a Canadian one without a zone (Toronto).
    const kz = await login(phones[0]!);
    assert.equal((await call('/profile', 'PUT', profile('Asia/Almaty', 'KZT'), kz.token)).status, 200);
    const kzBare = await login(phones[1]!);
    const usBare = await login(phones[2]!, { country: 'US' });
    const la = await login(phones[3]!, { country: 'US' });
    assert.equal((await call('/profile', 'PUT', profile('America/Los_Angeles', 'USD'), la.token)).status, 200);
    const caBare = await login(phones[4]!, { country: 'CA' });
    await db.pool.query("UPDATE masters SET profile=profile-'timezone' WHERE id=ANY($1)", [[kzBare.id, usBare.id, caBare.id]]);
    const zones: Array<[{ token: string; id: string }, string]> = [[kz, 'Asia/Almaty'], [kzBare, 'Asia/Almaty'], [usBare, 'America/New_York'],
      [la, 'America/Los_Angeles'], [caBare, 'America/Toronto']];

    let phoneNumber = 1000;
    const card = async (masterId: string) => {
      const id = randomUUID();
      await db.pool.query("INSERT INTO clients(id,master_id,name,phone) VALUES($1,$2,'Client',$3)", [id, masterId, `+7702000${phoneNumber++}`]);
      return id;
    };
    /** A visit of an hour at [start] (an instant), reminded with [lead] (null: the master's default, two hours before). */
    const visit = async (masterId: string, start: DateTime, lead: string | null = null) => {
      const id = randomUUID();
      await db.pool.query(`INSERT INTO calendar_events(id,master_id,kind,client_id,starts_at,ends_at,remind_client,reminder_lead,services,created_at)
        VALUES($1,$2,'booking',$3,$4,$5,true,$6,$7,now()-interval '1 day')`, [id, masterId, await card(masterId), start.toJSDate(),
        start.plus({ hours: 1 }).toJSDate(), lead, JSON.stringify([{ name: 'Manicure', priceMinor: 10_000 }])]);
      return id;
    };

    await t.test('the SQL zone of a master matches the TypeScript one', async () => {
      const zoneOfM = masterTimezoneSql('m');
      for (const [master, zone] of zones) {
        const row = (await db.pool.query(`SELECT ${zoneOfM} AS zone, m.country, m.profile->>'timezone' AS stored FROM masters m WHERE m.id=$1`, [master.id])).rows[0];
        assert.equal(row.zone, zone);
        assert.equal(masterTimezone(row.country, row.stored), zone);
      }
    });

    // 03:00 UTC on 1 January 2026 is 31 December 2025 in North America, 1 January in Almaty.
    await t.test('a report\'s month is the master\'s month; the expenses screen\'s today is the master\'s day', async () => {
      for (const [master, zone] of zones) {
        await visit(master.id, DateTime.fromISO('2026-01-01T03:00:00Z'));
        const income = async (month: string) => (await call(`/reports/month?month=${month}`, 'GET', undefined, master.token)).body.incomeMinor;
        const december = zone === 'Asia/Almaty' ? 0 : 10_000;
        assert.deepEqual([await income('2025-12'), await income('2026-01')], [december, 10_000 - december], zone);
        assert.equal((await call('/expenses', 'GET', undefined, master.token)).status, 200);
      }
      // Today at fixed instants: 03:00 UTC is still 31 December in North America; 06:00 UTC is 1 January in New York
      // and Toronto but still 31 December in Los Angeles.
      const expenses = app!.get(ExpensesService);
      const today = async (id: string, instant: string) => (await expenses.month(id, undefined, new Date(instant))).today;
      const expected: Record<string, [string, string]> = { 'Asia/Almaty': ['2026-01-01', '2026-01-01'], 'America/New_York': ['2025-12-31', '2026-01-01'],
        'America/Toronto': ['2025-12-31', '2026-01-01'], 'America/Los_Angeles': ['2025-12-31', '2025-12-31'] };
      for (const [master, zone] of zones) {
        assert.deepEqual([await today(master.id, '2026-01-01T03:00:00Z'), await today(master.id, '2026-01-01T06:00:00Z')], expected[zone], zone);
      }
    });

    await grantPremium(db);

    await t.test('"in the morning" and "the evening before" are the master\'s own 9:00 and 19:00; the message shows the master\'s time', async () => {
      // Visits at 15:00 local time on days no other test uses; each run sees only its own visit.
      const cases: Array<[{ id: string }, string, string, string]> = [
        [kzBare, 'Asia/Almaty', '2030-03-05T15:00', 'morning'],
        [kz, 'Asia/Almaty', '2030-03-11T15:00', 'evening'],
        [usBare, 'America/New_York', '2030-03-06T15:00', 'morning'],
        [la, 'America/Los_Angeles', '2030-03-07T15:00', 'morning'],
        [la, 'America/Los_Angeles', '2030-03-09T10:00', 'evening'],
      ];
      for (const [master, zone, local, lead] of cases) {
        const start = DateTime.fromISO(local, { zone });
        await visit(master.id, start, lead);
        const due = lead === 'morning' ? start.set({ hour: 9 }) : start.minus({ days: 1 }).set({ hour: 19 });
        sender.sent.length = 0;
        assert.deepEqual(await reminders.runOnce(due.minus({ minutes: 5 }).toJSDate()), { sent: 0, failed: 0 }, `${zone} ${lead}`);
        assert.deepEqual(await reminders.runOnce(due.plus({ minutes: 5 }).toJSDate()), { sent: 1, failed: 0 }, `${zone} ${lead}`);
        assert.equal(sender.sent[0]!.params.time, start.toFormat('HH:mm'));
        assert.equal(sender.sent[0]!.params.date, start.setLocale('en').toFormat('d MMMM'));
      }
    });

    await t.test('a push shows the visit in the master\'s zone', async () => {
      const at = DateTime.fromISO('2030-03-08T20:00:00Z'); // 15:00 in New York, 12:00 in Los Angeles, 01:00 the next day in Almaty.
      for (const [master, zone] of zones) {
        assert.equal((await call('/push-devices/current', 'PUT', { platform: 'android', token: `zone-${master.id}-${'a'.repeat(20)}` }, master.token)).status, 200);
        const eventId = await visit(master.id, at);
        await db.pool.query("INSERT INTO notifications(id,master_id,event_id,kind) VALUES($1,$2,$3,'booking_cancelled')", [randomUUID(), master.id, eventId]);
        android.sent.length = 0;
        push.dispatch(master.id);
        await push.settled();
        assert.ok(android.sent.length >= 1, zone);
        for (const { message } of android.sent) {
          assert.equal(message.data.eventDateTime, at.setZone(zone).toFormat('dd.MM HH:mm'), zone);
          assert.equal(message.data.timezone, zone);
        }
      }
    });

    await t.test('the monthly reminder limit counts the master\'s own calendar month, and the master sees that count', async () => {
      reminders.dailyLimitPerMaster = 1000; // The fills below may fall into the last 24 hours.
      try {
        for (const [master, zone, local] of [[kz, 'Asia/Almaty', '2030-04-01T15:00'], [la, 'America/Los_Angeles', '2030-04-05T15:00']] as const) {
          // Two reminders a second after the month began in the master's zone, three a second before it.
          const past = await visit(master.id, DateTime.fromISO('2026-02-02T06:00:00Z'));
          const used = (await call('/subscription', 'GET', undefined, master.token)).body.reminders.used as number;
          const monthStart = `date_trunc('month', now() AT TIME ZONE '${zone}') AT TIME ZONE '${zone}'`;
          const fill = (count: number, claimedAt: string) => db.pool.query(`INSERT INTO client_reminders(master_id, event_id, starts_at, status, claimed_at)
            SELECT $1, $2, clock_timestamp() - make_interval(days => 40, mins => n), 'sent', ${claimedAt} FROM generate_series(1, $3) n`,
            [master.id, past, count]);
          await fill(2, `${monthStart} + interval '1 second'`);
          await fill(3, `${monthStart} - interval '1 second'`);
          assert.deepEqual((await call('/subscription', 'GET', undefined, master.token)).body.reminders, { used: used + 2, limit: 150 }, zone);
          // Room for one more this month: the first visit is reminded, the second is not.
          reminders.monthlyLimitPerMaster = used + 3;
          const first = DateTime.fromISO(local, { zone }), second = first.plus({ days: 1 });
          await visit(master.id, first); await visit(master.id, second);
          assert.deepEqual(await reminders.runOnce(first.minus({ minutes: 110 }).toJSDate()), { sent: 1, failed: 0 }, zone);
          assert.deepEqual(await reminders.runOnce(second.minus({ minutes: 110 }).toJSDate()), { sent: 0, failed: 0 }, zone);
          assert.deepEqual((await call('/subscription', 'GET', undefined, master.token)).body.reminders, { used: used + 3, limit: 150 }, zone);
        }
      } finally {
        reminders.dailyLimitPerMaster = 40; reminders.monthlyLimitPerMaster = 150;
      }
    });

    await t.test('a stored zone countries.ts does not know is never used: the country\'s default, and nothing breaks', async () => {
      const zoneOfM = masterTimezoneSql('m');
      for (const [run, stored] of [[0, 'Not/AZone'], [1, 'UTC+5']] as const) {
        const start = DateTime.fromISO('2030-05-10T18:00:00Z').plus({ days: run * 2 });
        for (const [master, fallback] of [[kzBare, 'Asia/Almaty'], [usBare, 'America/New_York']] as const) {
          await db.pool.query("UPDATE masters SET profile=jsonb_set(profile,'{timezone}',to_jsonb($2::text)) WHERE id=$1", [master.id, stored]);
          // A counted reminder this month, so the month boundary is computed for this master.
          const past = await visit(master.id, DateTime.fromISO('2026-03-03T06:00:00Z').plus({ days: run }));
          await db.pool.query("INSERT INTO client_reminders(master_id, event_id, starts_at, status) SELECT $1, $2, starts_at, 'sent' FROM calendar_events WHERE id=$2", [master.id, past]);
          const row = (await db.pool.query(`SELECT ${zoneOfM} AS zone, m.country, m.profile->>'timezone' AS stored FROM masters m WHERE m.id=$1`, [master.id])).rows[0];
          assert.equal(row.stored, stored);
          assert.deepEqual([row.zone, masterTimezone(row.country, row.stored)], [fallback, fallback], `${fallback} ${stored}`);
          assert.equal((await call('/subscription', 'GET', undefined, master.token)).status, 200, `${fallback} ${stored}`);
          assert.equal((await call('/workspace', 'GET', undefined, master.token)).status, 200, `${fallback} ${stored}`);
          await visit(master.id, start);
        }
        // A healthy master's reminder due in the same run is sent, and so are theirs, in the country's default zone.
        await visit(la.id, start);
        sender.sent.length = 0;
        assert.deepEqual(await reminders.runOnce(start.minus({ minutes: 110 }).toJSDate()), { sent: 3, failed: 0 }, stored);
        assert.deepEqual(sender.sent.map(s => s.params.time).sort(), ['America/Los_Angeles', 'America/New_York', 'Asia/Almaty']
          .map(zone => start.setZone(zone).toFormat('HH:mm')).sort(), stored);
      }
    });
  } finally {
    if (app) await app.close();
    await admin.query(`DROP SCHEMA IF EXISTS ${schema} CASCADE`);
    await admin.end();
    for (const key of Object.keys(process.env)) if (!(key in saved)) delete process.env[key];
    Object.assign(process.env, saved);
  }
});
