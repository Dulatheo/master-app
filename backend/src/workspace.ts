import { colorServices } from './service-colors';
import { ClientGroupSettings, clientGroupCounts, clientGroupOf, clientGroupSettingsSchema, defaultClientGroups } from './client-groups';
import { intervalsOn, workplaceAt, addressKey } from './workplaces';
import { ConflictException, Injectable, NotFoundException, BadRequestException } from '@nestjs/common';
import { randomUUID } from 'node:crypto';
import { DateTime } from 'luxon';
import { Pool, PoolClient } from 'pg';
import { z } from 'zod';
import { digest } from './auth';
import { Database } from './database';
import { PhotoService } from './photos';
import { bookingDiscountSchema, clientDiscountSchema, Discount, DiscountOption, discountMinor, promotionSchema, visitAmountSchema, visitNetMinor } from './discounts';
import { SubscriptionsService } from './subscriptions';
import { countries, Country, countryOf, defaultCountry, timezoneFor } from './countries';
import { bookingSchema, breakSchema, clientSchema, customServiceSchema, dayRange, daySchema, Profile, profileSchema } from './schemas';

export const eventColumns = `e.id,e.kind,e.client_id AS "clientId",c.name AS "clientName",c.phone AS "clientPhone",
  e.starts_at AS start,e.ends_at AS end,e.services,e.note,e.remind_client AS "remindClient",e.reminder_lead AS "reminderLead",e.status,e.series_id AS "seriesId",e.workplace,
  e.created_at AS "createdAt",nullif(e.customer_note,'') AS "customerNote",e.parent_id AS "parentId",
  (SELECT r.client_replied_at FROM client_reminders r WHERE r.master_id=e.master_id AND r.event_id=e.id AND r.starts_at=e.starts_at
    AND r.client_reply='confirmed') AS "clientConfirmedAt",
  CASE WHEN e.discount_minor>0 THEN json_strip_nulls(json_build_object('kind',e.discount_kind,'value',e.discount_value,'source',e.discount_source,
    'amountMinor',e.discount_minor,'label',e.discount_label)) END AS discount,e.final_minor::int AS "finalMinor"`;

const promotionColumns = `id,name,kind,value,to_char(starts_on,'YYYY-MM-DD') AS "startsOn",to_char(ends_on,'YYYY-MM-DD') AS "endsOn",stopped_at IS NOT NULL AS stopped`;

/** A client's "Персональная скидка" as JSON, or null. */
export const clientDiscountColumn = `CASE WHEN c.discount_kind IS NOT NULL THEN json_build_object('kind',c.discount_kind,'value',c.discount_value,'note',c.discount_note) END AS discount`;

@Injectable()
export class WorkspaceService {
  constructor(private readonly db: Database, private readonly photos: PhotoService, private readonly subscriptions: SubscriptionsService) {}
  async snapshot(masterId: string) {
    return this.db.transaction(async client => {
      await client.query('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY');
      const master = (await client.query('SELECT id,phone,country,profile,profile_complete AS "profileComplete" FROM masters WHERE id=$1', [masterId])).rows[0];
      const clients = (await client.query(`SELECT c.id,c.name,c.phone,c.note,c.blocked,${clientDiscountColumn} FROM clients c WHERE c.master_id=$1 AND c.deleted_at IS NULL ORDER BY c.created_at DESC,c.id`, [masterId])).rows;
      const events = (await client.query(`SELECT ${eventColumns} FROM calendar_events e LEFT JOIN clients c ON c.master_id=e.master_id AND c.id=e.client_id WHERE e.master_id=$1 ORDER BY e.starts_at,e.id`, [masterId])).rows;
      const closedDays = (await client.query("SELECT to_char(day,'YYYY-MM-DD') AS day FROM closed_days WHERE master_id=$1 ORDER BY day", [masterId])).rows.map(row => row.day);
      const bookingPage = (await client.query('SELECT slug,enabled,auto_confirm AS "autoConfirm",clients_only AS "clientsOnly" FROM booking_pages WHERE master_id=$1', [masterId])).rows[0] ?? null;
      const customServices = (await client.query('SELECT id,name FROM custom_services WHERE master_id=$1 ORDER BY created_at,id', [masterId])).rows;
      const plan = await this.subscriptions.plan(masterId, client);
      return { master, clients, events, closedDays, bookingPage, customServices, plan };
    });
  }
  /** Bookings still waiting for the master. Home loads this on its own, apart from the full snapshot. */
  async pendingRequests(masterId: string) {
    const items = (await this.db.pool.query(
      `SELECT ${eventColumns} FROM calendar_events e LEFT JOIN clients c ON c.master_id=e.master_id AND c.id=e.client_id
       WHERE e.master_id=$1 AND e.kind='booking' AND e.status='pending' ORDER BY e.starts_at,e.id`, [masterId])).rows;
    return { items };
  }
  /** First screen: the master and today's scheduled visits and breaks. */
  async home(masterId: string) {
    const master = await this.readMaster(masterId);
    const zone = this.zoneOf(master);
    const start = DateTime.now().setZone(zone).startOf('day');
    const events = await this.eventsBetween(masterId, start.toJSDate(), start.plus({ days: 1 }).toJSDate(),
      `AND ((e.kind='booking' AND e.status='scheduled') OR (e.kind='break' AND e.status='scheduled'))`);
    const day = start.toISODate()!;
    return { master, events, closed: await this.isClosed(masterId, day), day };
  }
  /** Dates that have a scheduled booking. The calendar draws dots from this list. */
  async markedDays(masterId: string) {
    const master = await this.readMaster(masterId);
    const zone = this.zoneOf(master);
    const days = (await this.db.pool.query(
      `SELECT DISTINCT to_char(starts_at AT TIME ZONE $2, 'YYYY-MM-DD') AS day
       FROM calendar_events WHERE master_id=$1 AND kind='booking' AND status='scheduled' ORDER BY 1`,
      [masterId, zone])).rows.map(row => row.day as string);
    return { days };
  }
  /** One calendar day: bookings, requests still waiting, and breaks. */
  async day(masterId: string, day: string) {
    daySchema.parse(day);
    const master = await this.readMaster(masterId);
    const start = DateTime.fromISO(day, { zone: this.zoneOf(master) });
    const events = await this.eventsBetween(masterId, start.toJSDate(), start.plus({ days: 1 }).toJSDate(),
      `AND e.status NOT IN ('cancelled','no_show')`);
    return { day, events, closed: await this.isClosed(masterId, day) };
  }
  /**
   * One visit by id, in any status (a cancelled one too), in the same shape as the day's events.
   * The apps open the visit sheet with it from a push, whatever day the visit is on.
   */
  async booking(masterId: string, id: string) {
    z.string().uuid().parse(id);
    const row = (await this.db.pool.query(
      `SELECT ${eventColumns} FROM calendar_events e LEFT JOIN clients c ON c.master_id=e.master_id AND c.id=e.client_id
       WHERE e.master_id=$1 AND e.id=$2 AND e.kind='booking'`, [masterId, id.toLowerCase()])).rows[0];
    if (!row) throw new NotFoundException('Запись не найдена.');
    return row;
  }
  /**
   * Client list with each client's group ("new" / "regular" / "lapsed" / null)
   * from the master's thresholds, plus the chip counts. Blocked clients keep
   * their group but are listed and counted only under "blocked".
   */
  async clients(masterId: string) {
    const { rows, today, settings } = await this.clientVisitRows(masterId);
    const items = rows.map(({ visitDays, ...client }) => ({ ...client, group: clientGroupOf(visitDays, today, settings) }));
    return { items, groups: settings, counts: clientGroupCounts(rows, today, settings) };
  }
  /** The thresholds and how many clients each group holds with them. Query values preview unsaved changes. */
  async clientGroups(masterId: string, preview: Record<string, string | undefined> = {}) {
    const { rows, today, settings } = await this.clientVisitRows(masterId);
    const keys = ['newDays', 'regularVisits', 'regularDays', 'lapsedDays'] as const;
    const draft = Object.fromEntries(keys.map(key => [key, preview[key] === undefined ? settings[key] : Number(preview[key])]));
    const parsed = clientGroupSettingsSchema.safeParse(draft);
    const used = parsed.success ? parsed.data : settings;
    return { settings, defaults: defaultClientGroups, counts: clientGroupCounts(rows, today, used) };
  }
  async saveClientGroups(masterId: string, body: unknown) {
    const settings = clientGroupSettingsSchema.parse(body);
    await this.readMaster(masterId);
    await this.subscriptions.requirePremium(masterId);
    await this.db.pool.query(
      `INSERT INTO client_group_settings(master_id,new_days,regular_visits,regular_days,lapsed_days) VALUES($1,$2,$3,$4,$5)
       ON CONFLICT (master_id) DO UPDATE SET new_days=EXCLUDED.new_days,regular_visits=EXCLUDED.regular_visits,
         regular_days=EXCLUDED.regular_days,lapsed_days=EXCLUDED.lapsed_days,updated_at=now()`,
      [masterId, settings.newDays, settings.regularVisits, settings.regularDays, settings.lapsedDays]);
    return this.clientGroups(masterId);
  }
  private async groupSettings(masterId: string): Promise<ClientGroupSettings> {
    const row = (await this.db.pool.query(
      `SELECT new_days AS "newDays",regular_visits AS "regularVisits",regular_days AS "regularDays",lapsed_days AS "lapsedDays"
       FROM client_group_settings WHERE master_id=$1`, [masterId])).rows[0];
    return row ?? { ...defaultClientGroups };
  }
  /** Completed visits are past bookings still scheduled; their days are taken in the master's time zone. */
  private async clientVisitRows(masterId: string) {
    const master = await this.readMaster(masterId);
    const zone = this.zoneOf(master);
    const today = DateTime.now().setZone(zone).toISODate()!;
    const done = `e.kind='booking' AND e.status='scheduled' AND e.ends_at<=now()`;
    const rows = (await this.db.pool.query(
      `SELECT c.id,c.name,c.phone,c.note,c.blocked,${clientDiscountColumn},
         COUNT(e.id) FILTER (WHERE ${done})::int AS "visitCount",
         MIN(e.ends_at) FILTER (WHERE ${done}) AS "firstVisitAt",
         MAX(e.ends_at) FILTER (WHERE ${done}) AS "lastVisitAt",
         COALESCE(array_agg(to_char(e.ends_at AT TIME ZONE $2,'YYYY-MM-DD')) FILTER (WHERE ${done}),'{}') AS "visitDays"
       FROM clients c LEFT JOIN calendar_events e ON e.master_id=c.master_id AND e.client_id=c.id
       WHERE c.master_id=$1 AND c.deleted_at IS NULL GROUP BY c.master_id,c.id ORDER BY c.created_at DESC,c.id`, [masterId, zone])).rows as
      { id: string; name: string; phone: string; note: string; blocked: boolean; discount: unknown; visitCount: number; firstVisitAt: Date | null; lastVisitAt: Date | null; visitDays: string[] }[];
    return { rows, today, settings: await this.groupSettings(masterId) };
  }
  /**
   * One client's card: contact and group, totals over completed visits, the usual
   * interval and most frequent service, and the next upcoming visit. The visit list
   * itself comes from `clientVisits`.
   */
  async clientCard(masterId: string, id: string) {
    z.string().uuid().parse(id);
    const { rows, today, settings } = await this.clientVisitRows(masterId);
    // iOS sends UUIDs in upper case; the database returns them in lower case.
    const row = rows.find(item => item.id === id.toLowerCase());
    if (!row) throw new NotFoundException();
    const { visitDays, ...client } = row;
    const done = (await this.db.pool.query(
      // nosemgrep: masterapp-sql-interpolated-value, masterapp-sql-interpolated-identifier -- visitNetMinor is a fixed SQL fragment from discounts.ts, no request data
      `SELECT e.ends_at AS "end",e.services,${visitNetMinor}::text AS "netMinor" FROM calendar_events e
       WHERE e.master_id=$1 AND e.client_id=$2 AND e.kind='booking' AND e.status='scheduled' AND e.ends_at<=now() ORDER BY e.starts_at`,
      [masterId, id])).rows as { end: Date; services: { name: string; priceMinor: number }[]; netMinor: string }[];
    // What the client actually paid: the amount the master set, else services minus the discount.
    // A bigint sum can pass the int range, so it comes as text, as in the reports.
    const totalMinor = done.reduce((sum, visit) => sum + Number(visit.netMinor), 0);
    const counts = new Map<string, number>();
    for (const visit of done) for (const service of visit.services) counts.set(service.name, (counts.get(service.name) ?? 0) + 1);
    const top = [...counts.entries()].sort((a, b) => b[1] - a[1])[0]?.[0] ?? null;
    // The usual interval: first to last visit spread over the gaps, in whole weeks.
    const intervalWeeks = done.length >= 3
      ? Math.max(1, Math.round((done[done.length - 1]!.end.getTime() - done[0]!.end.getTime()) / (done.length - 1) / (7 * 86_400_000)))
      : null;
    const next = (await this.db.pool.query(
      `SELECT ${eventColumns} FROM calendar_events e LEFT JOIN clients c ON c.master_id=e.master_id AND c.id=e.client_id
       WHERE e.master_id=$1 AND e.client_id=$2 AND e.kind='booking' AND e.status IN ('scheduled','pending') AND e.ends_at>now()
       ORDER BY e.starts_at,e.id LIMIT 1`, [masterId, id])).rows[0] ?? null;
    return {
      client: { ...client, group: client.blocked ? null : clientGroupOf(visitDays, today, settings) },
      stats: { visitCount: done.length, totalMinor, averageMinor: done.length ? Math.round(totalMinor / done.length) : 0,
        intervalWeeks, topService: done.length >= 3 ? top : null, firstVisitAt: client.firstVisitAt, lastVisitAt: client.lastVisitAt },
      next,
    };
  }
  /** Edits a client's name, phone and note; a phone already used by another client is a conflict. */
  async updateClient(masterId: string, id: string, body: unknown) {
    z.string().uuid().parse(id);
    const input = clientSchema.omit({ id: true }).parse(body);
    return this.db.transaction(async client => {
      await this.lock(client, masterId);
      const taken = (await client.query('SELECT 1 FROM clients WHERE master_id=$1 AND phone=$2 AND id<>$3 AND deleted_at IS NULL', [masterId, input.phone, id])).rowCount;
      if (taken) throw new ConflictException('Клиент с таким номером уже есть.');
      const updated = await client.query('UPDATE clients SET name=$3,phone=$4,note=$5 WHERE master_id=$1 AND id=$2 AND deleted_at IS NULL RETURNING id', [masterId, id, input.name, input.phone, input.note]);
      if (!updated.rowCount) throw new NotFoundException();
      await this.takeOverDeleted(client, masterId, id, input.phone);
      return { ok: true };
    });
  }
  async clientVisits(masterId: string, id: string) {
    z.string().uuid().parse(id);
    const items = (await this.db.pool.query(
      `SELECT ${eventColumns} FROM calendar_events e LEFT JOIN clients c ON c.master_id=e.master_id AND c.id=e.client_id
       WHERE e.master_id=$1 AND e.client_id=$2 AND e.kind='booking' ORDER BY e.starts_at DESC,e.id`, [masterId, id])).rows;
    return { items };
  }
  /** Cursor pages; totals cover the whole selected period, independently of the status filter. */
  async history(masterId: string, raw: { period?: string; filter?: string; limit?: string; cursor?: string } = {}) {
    const period = z.enum(['week', 'month', 'all']).parse(raw.period ?? 'all');
    const filter = z.enum(['all', 'done', 'cancelled', 'no_show']).parse(raw.filter ?? 'all');
    const limit = z.coerce.number().int().min(1).max(50).parse(raw.limit ?? 20);
    let cursor: { start: string; id: string } | null = null;
    if (raw.cursor) {
      try { cursor = z.object({ start: z.string().datetime({ offset: true }), id: z.string().uuid() }).parse(JSON.parse(Buffer.from(raw.cursor, 'base64url').toString())); }
      catch { throw new BadRequestException('Invalid history cursor'); }
    }
    const master = await this.readMaster(masterId);
    const today = DateTime.now().setZone(this.zoneOf(master)).startOf('day');
    const from = period === 'all' ? null : (period === 'week' ? today.minus({ days: 6 }) : today.minus({ months: 1 })).toISO();
    const where = `e.master_id=$1 AND e.kind='booking' AND (
      (e.status='cancelled' AND e.starts_at<=now()) OR (e.status IN ('scheduled','no_show') AND e.ends_at<=now()))
      AND ($2::timestamptz IS NULL OR e.starts_at >= $2::timestamptz)`;
    const status = filter === 'all' ? null : filter === 'done' ? 'scheduled' : filter;
    const rows = (await this.db.pool.query(
      `SELECT ${eventColumns}, to_char(e.starts_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') AS "cursorStart"
       FROM calendar_events e LEFT JOIN clients c ON c.master_id=e.master_id AND c.id=e.client_id
       WHERE ${where} AND ($3::text IS NULL OR e.status=$3)
       AND ($4::timestamptz IS NULL OR (e.starts_at,e.id)<($4::timestamptz,$5::uuid))
       ORDER BY e.starts_at DESC,e.id DESC LIMIT $6`, [masterId, from, status, cursor?.start ?? null, cursor?.id ?? null, limit + 1])).rows;
    const totals = (await this.db.pool.query(
      // nosemgrep: masterapp-sql-interpolated-value, masterapp-sql-interpolated-identifier -- visitNetMinor is a fixed SQL fragment from discounts.ts, no request data
      `SELECT count(*) FILTER (WHERE e.status='scheduled')::int AS done,
       count(*) FILTER (WHERE e.status!='scheduled')::int AS cancelled,
       COALESCE(sum(CASE WHEN e.status='scheduled' THEN ${visitNetMinor} ELSE 0 END),0)::text AS revenue FROM calendar_events e WHERE ${where}`, [masterId, from])).rows[0];
    const page = rows.slice(0, limit);
    const last = page.at(-1);
    return { items: page.map(({ cursorStart, ...event }) => event),
      nextCursor: rows.length > limit && last ? Buffer.from(JSON.stringify({ start: last.cursorStart, id: last.id })).toString('base64url') : null,
      stats: { done: totals.done, cancelled: totals.cancelled, revenue: Number(totals.revenue) },
      monthDone: await this.monthDone(masterId) };
  }
  async bookingPageView(masterId: string) {
    const page = (await this.db.pool.query(
      'SELECT slug,enabled,auto_confirm AS "autoConfirm",clients_only AS "clientsOnly" FROM booking_pages WHERE master_id=$1', [masterId])).rows[0] ?? null;
    return { bookingPage: page, monthDone: await this.monthDone(masterId) };
  }
  private async monthDone(masterId: string) {
    const master = await this.readMaster(masterId);
    const month = DateTime.now().setZone(this.zoneOf(master)).startOf('month');
    const count = (await this.db.pool.query(
      `SELECT count(*) FROM calendar_events WHERE master_id=$1 AND kind='booking' AND status='scheduled'
       AND ends_at<=now() AND starts_at>=$2 AND starts_at<$3`,
      [masterId, month.toJSDate(), month.plus({ months: 1 }).toJSDate()])).rows[0]?.count;
    return Number(count ?? 0);
  }
  async listCustomServices(masterId: string) {
    const items = (await this.db.pool.query('SELECT id,name FROM custom_services WHERE master_id=$1 ORDER BY created_at,id', [masterId])).rows;
    return { items };
  }
  async listClosedDays(masterId: string) {
    const days = (await this.db.pool.query("SELECT to_char(day,'YYYY-MM-DD') AS day FROM closed_days WHERE master_id=$1 ORDER BY day", [masterId])).rows.map(row => row.day as string);
    return { days };
  }
  private async readMaster(masterId: string) {
    const master = (await this.db.pool.query('SELECT id,phone,country,profile,profile_complete AS "profileComplete" FROM masters WHERE id=$1', [masterId])).rows[0];
    if (!master) throw new NotFoundException();
    return master as { id: string; phone: string; country: Country; profile: { timezone?: string }; profileComplete: boolean };
  }
  /** The master's country, which decides the currency (Kazakhstan for an unknown id, as `countryOf`). */
  async country(masterId: string, query: Pool | PoolClient = this.db.pool): Promise<Country> {
    return countryOf((await query.query('SELECT country FROM masters WHERE id=$1', [masterId])).rows[0]?.country);
  }
  /** The master's zone; before the first profile save, the country's default. */
  private zoneOf(master: { country: Country; profile: { timezone?: string } }) {
    return timezoneFor(countryOf(master.country), master.profile?.timezone, undefined);
  }
  private async lockMaster(client: PoolClient, masterId: string): Promise<{ profile: Profile; country: Country }> {
    const master = (await client.query('SELECT profile,country FROM masters WHERE id=$1 FOR UPDATE', [masterId])).rows[0];
    if (!master) throw new NotFoundException();
    return { profile: master.profile, country: countryOf(master.country) };
  }
  /**
   * Currency and time zone follow the master's country, whatever the client sent (released apps always
   * send Asia/Almaty and KZT). Applied before the confirmation token is computed, so preview and save agree.
   */
  private applyCountry(profile: Profile, previous: Profile, country: Country) {
    profile.currency = countries[country].currency;
    profile.timezone = timezoneFor(country, profile.timezone, previous?.timezone);
  }
  private async isClosed(masterId: string, day: string) {
    return Boolean((await this.db.pool.query('SELECT 1 FROM closed_days WHERE master_id=$1 AND day=$2', [masterId, day])).rowCount);
  }
  private async eventsBetween(masterId: string, start: Date, end: Date, extra: string) {
    return (await this.db.pool.query(
      `SELECT ${eventColumns} FROM calendar_events e LEFT JOIN clients c ON c.master_id=e.master_id AND c.id=e.client_id
       WHERE e.master_id=$1 AND e.starts_at<$3 AND e.ends_at>$2 ${extra} ORDER BY e.starts_at,e.id`,
      [masterId, start, end])).rows;
  }
  async addCustomService(masterId: string, body: unknown) {
    const input = customServiceSchema.parse(body);
    return this.idempotent(masterId, 'custom-services', input.requestId, input, async client => {
      const key = input.name.toLowerCase().replace(/\s+/g, ' ');
      const existing = (await client.query('SELECT id,name FROM custom_services WHERE master_id=$1 AND name_key=$2', [masterId, key])).rows[0];
      if (existing) return existing as { id: string; name: string };
      if (Number((await client.query('SELECT count(*) FROM custom_services WHERE master_id=$1', [masterId])).rows[0].count) >= 100) {
        throw new BadRequestException('Можно сохранить не больше 100 своих услуг.');
      }
      // The server issues the ID; every lookup is scoped to the owning master.
      return (await client.query('INSERT INTO custom_services(master_id,id,name,name_key) VALUES($1,$2,$3,$4) RETURNING id,name', [masterId, randomUUID(), input.name, key])).rows[0] as { id: string; name: string };
    });
  }
  async deleteCustomService(masterId: string, id: string) {
    z.string().uuid().parse(id);
    const result = await this.db.pool.query('DELETE FROM custom_services WHERE master_id=$1 AND id=$2', [masterId, id]);
    if (!result.rowCount) throw new NotFoundException('Услуга не найдена.');
    return { ok: true };
  }
  private async lock(client: PoolClient, masterId: string): Promise<Profile> {
    return (await this.lockMaster(client, masterId)).profile;
  }
  private preservePlaces(profile: Profile, previous: Profile) {
    if (previous.workplaces && profile.workplaces === undefined) {
      if (JSON.stringify(profile.hours) !== JSON.stringify(previous.hours) || profile.address !== previous.address)
        throw new ConflictException('Обновите приложение для изменения адресов и графика.');
      profile.workplaces = previous.workplaces; profile.defaultWorkplaceId = previous.defaultWorkplaceId;
      profile.workIntervals = previous.workIntervals;
    }
    if (previous.workplaces?.length && profile.workplaces?.length === 0)
      throw new BadRequestException('Нельзя удалить единственный адрес.');
    const main = profile.workplaces?.find(p => p.id === profile.defaultWorkplaceId);
    if (main) for (const key of ['city','region','address','apartment','floor','entrance','additionalInfo'] as const) profile[key] = main[key];
  }
  private async addressImpact(client: PoolClient, masterId: string, previous: Profile, profile: Profile) {
    const events = (await client.query(`SELECT e.id,e.client_id AS "clientId",c.name AS "clientName",e.starts_at AS start,e.ends_at AS end,e.workplace
      FROM calendar_events e JOIN clients c ON c.id=e.client_id AND c.master_id=e.master_id
      WHERE e.master_id=$1 AND e.kind='booking' AND e.status IN ('scheduled','pending') AND e.ends_at>now() ORDER BY e.starts_at,e.id`, [masterId])).rows;
    const affected = [];
    for (const event of events) {
      const start = DateTime.fromJSDate(event.start);
      const minutes = (event.end.getTime()-event.start.getTime())/60000;
      const oldPlace = event.workplace ?? workplaceAt(previous, start, minutes);
      const newPlace = workplaceAt(profile, start, minutes);
      if (profile.workplaces?.length && !newPlace) {
        // Only reject a newly introduced gap; unrelated profile edits remain possible.
        if (workplaceAt(previous, start, minutes)) throw new ConflictException('В новом графике есть запись без рабочего интервала. Сначала перенесите запись или сохраните интервал для неё.');
      }
      if (oldPlace && !newPlace && previous.workplaces?.length) {
        // Legacy visits outside the current hours keep their saved address on unrelated edits.
        const retained = profile.workplaces?.find(place => place.id === oldPlace.id);
        if (retained && addressKey(retained) === addressKey(oldPlace)) continue;
        throw new ConflictException('Нельзя оставить существующую запись без адреса. Добавьте рабочий интервал для этой записи.');
      }
      if (addressKey(oldPlace) !== addressKey(newPlace)) affected.push({ id: event.id, clientId: event.clientId,
        clientName: event.clientName, start: event.start, oldWorkplace: oldPlace, newWorkplace: newPlace });
    }
    const token = digest(JSON.stringify({ previous, profile, affected }));
    return { token, affected };
  }
  async previewProfile(masterId: string, body: unknown) {
    const profile = profileSchema.parse(body);
    if (profile.photos) profile.photos.portfolio = [];
    return this.db.transaction(async client => {
      const { profile: previous, country } = await this.lockMaster(client, masterId);
      this.applyCountry(profile, previous, country);
      this.preservePlaces(profile, previous);
      profile.services = colorServices(profile.services, previous.services);
      return this.addressImpact(client, masterId, previous, profile);
    });
  }
  /**
   * Free has one workplace. A master back on Free keeps the ones they had and may edit or remove them,
   * but cannot add more while there are more than one.
   */
  private async checkWorkplaceLimit(client: PoolClient, masterId: string, previous: Profile, profile: Profile) {
    const count = profile.workplaces?.length ?? 0;
    if (count > Math.max(1, previous.workplaces?.length ?? 0)) await this.subscriptions.requirePremium(masterId, client);
  }
  async saveProfile(masterId: string, body: unknown, confirmationToken?: string) {
    const profile = profileSchema.parse(body);
    if (profile.photos) profile.photos.portfolio = [];
    const prepared = profile.photos ? await this.photos.prepare(profile.photos) : undefined;
    let country: Country = defaultCountry;
    await this.db.transaction(async client => {
      const { profile: previous, country: saved } = await this.lockMaster(client, masterId);
      country = saved;
      this.applyCountry(profile, previous, country);
      this.preservePlaces(profile, previous);
      await this.checkWorkplaceLimit(client, masterId, previous, profile);
      profile.services = colorServices(profile.services, previous.services);
      const impact = await this.addressImpact(client, masterId, previous, profile);
      if (impact.affected.length && confirmationToken !== impact.token)
        throw new ConflictException('Адреса существующих записей изменятся. Проверьте список клиентов и подтвердите уведомление.');
      for (const item of impact.affected) await client.query('UPDATE calendar_events SET workplace=$3 WHERE master_id=$1 AND id=$2', [masterId, item.id, JSON.stringify(item.newWorkplace)]);
      if (JSON.stringify([previous.workplaces,previous.workIntervals]) !== JSON.stringify([profile.workplaces,profile.workIntervals])) {
        await client.query('INSERT INTO workplace_changes(master_id,before_profile,after_profile) VALUES($1,$2,$3)', [masterId, JSON.stringify({ workplaces: previous.workplaces, workIntervals: previous.workIntervals, timezone: previous.timezone }), JSON.stringify({ workplaces: profile.workplaces, workIntervals: profile.workIntervals, timezone: profile.timezone })]);
      }
      if (profile.photos && prepared) profile.photos = await this.photos.save(client, masterId, profile.photos, prepared);
      else if (previous.photos) {
        // Clients that omit photos keep the avatar; stored portfolio images are deleted.
        const kept = { avatar: previous.photos.avatar ?? null, portfolio: [] };
        profile.photos = await this.photos.save(client, masterId, kept, kept.avatar ? [{ id: kept.avatar.id }] : []);
      }
      await client.query('UPDATE masters SET profile=$2,profile_complete=true WHERE id=$1', [masterId, JSON.stringify(profile)]);
      // Online booking starts enabled once there is something to book. An existing
      // page keeps the master's own choice.
      if (profile.services.length) {
        await client.query('INSERT INTO booking_pages(master_id,slug,enabled) VALUES($1,$2,true) ON CONFLICT(master_id) DO NOTHING', [masterId, 'm-' + randomUUID().replaceAll('-', '')]);
      }
    });
    return { profile, profileComplete: true, country };
  }
  async idempotent<T>(masterId: string, route: string, requestId: string, body: unknown, work: (client: PoolClient, profile: Profile, country: Country) => Promise<T>, authorize?: (client: PoolClient) => Promise<void>): Promise<T> {
    return this.db.transaction(async client => {
      const { profile, country } = await this.lockMaster(client, masterId);
      await authorize?.(client);
      const hash = digest(JSON.stringify(body));
      const previous = (await client.query('SELECT payload_hash,response FROM request_results WHERE master_id=$1 AND route=$2 AND request_id=$3', [masterId, route, requestId])).rows[0];
      if (previous) {
        if (previous.payload_hash !== hash) throw new ConflictException('Этот идентификатор запроса уже использован с другими данными.');
        return previous.response;
      }
      const result = await work(client, profile, country);
      await client.query('INSERT INTO request_results(master_id,route,request_id,payload_hash,response) VALUES($1,$2,$3,$4,$5)', [masterId, route, requestId, hash, JSON.stringify(result)]);
      return result;
    });
  }
  /** The discount for a new booking: the client's own (it must still be set) or a one-off one. */
  private async bookingDiscount(client: PoolClient, masterId: string, clientId: string, input: z.infer<typeof bookingSchema>['discount'], days: string[]): Promise<DiscountOption | null> {
    if (!input) return null;
    if (input.source === 'custom') return { kind: input.kind, value: input.value, source: 'custom' as const };
    // Promotions and personal discounts are Premium; a one-off discount is free.
    await this.subscriptions.requirePremium(masterId, client);
    if (input.source === 'promotion') {
      // Every visit of the series has to fall within the promotion.
      const row = (await client.query(`SELECT ${promotionColumns} FROM promotions WHERE master_id=$1 AND id=$2`, [masterId, input.id.toLowerCase()])).rows[0];
      if (!row || row.stopped || days.some(day => day < row.startsOn || day > row.endsOn)) throw new ConflictException('Акция не действует в дату визита. Проверьте стоимость и повторите.');
      return { kind: row.kind, value: row.value, source: 'promotion' as const, label: row.name, promotionId: row.id };
    }
    const row = (await client.query('SELECT discount_kind AS kind,discount_value AS value FROM clients WHERE master_id=$1 AND id=$2', [masterId, clientId])).rows[0];
    if (!row?.kind) throw new ConflictException('Персональная скидка клиента изменилась. Проверьте стоимость и повторите.');
    return { kind: row.kind as Discount['kind'], value: row.value as number, source: 'personal' as const };
  }
  /** Promotions in effect on [day] (the master's calendar day), oldest first: the tie order of `bestDiscount`. */
  async promotionsOn(client: PoolClient | Database['pool'], masterId: string, day: string): Promise<DiscountOption[]> {
    return (await client.query(`SELECT id,name,kind,value FROM promotions WHERE master_id=$1 AND stopped_at IS NULL AND starts_on<=$2 AND ends_on>=$2
      ORDER BY starts_on,id`, [masterId, day])).rows.map(row => ({ kind: row.kind, value: row.value, source: 'promotion' as const, label: row.name, promotionId: row.id }));
  }
  /** "Акции": every promotion with the master's today, so the apps sort them into running, planned and finished. */
  async promotions(masterId: string) {
    const master = await this.readMaster(masterId);
    const items = (await this.db.pool.query(`SELECT ${promotionColumns} FROM promotions WHERE master_id=$1 ORDER BY starts_on DESC,id`, [masterId])).rows;
    return { items, today: DateTime.now().setZone(this.zoneOf(master)).toISODate() };
  }
  /** Creates ([id] absent) or edits a promotion. Existing bookings keep the discount they were given. */
  async savePromotion(masterId: string, body: unknown, id?: string) {
    if (id) z.string().uuid().parse(id);
    const input = promotionSchema(countries[await this.country(masterId)].moneyStep).parse(body);
    return this.db.transaction(async client => {
      await this.lock(client, masterId);
      await this.subscriptions.requirePremium(masterId, client);
      const row = id
        ? (await client.query(`UPDATE promotions SET name=$3,kind=$4,value=$5,starts_on=$6,ends_on=$7 WHERE master_id=$1 AND id=$2 RETURNING ${promotionColumns}`,
            [masterId, id.toLowerCase(), input.name, input.kind, input.value, input.startsOn, input.endsOn])).rows[0]
        : (await client.query(`INSERT INTO promotions(id,master_id,name,kind,value,starts_on,ends_on) VALUES($2,$1,$3,$4,$5,$6,$7) RETURNING ${promotionColumns}`,
            [masterId, randomUUID(), input.name, input.kind, input.value, input.startsOn, input.endsOn])).rows[0];
      if (!row) throw new NotFoundException('Акция не найдена.');
      return row;
    });
  }
  /** "Завершить акцию": stops applying to new bookings from now on. */
  async stopPromotion(masterId: string, id: string) {
    z.string().uuid().parse(id);
    return this.db.transaction(async client => {
      await this.lock(client, masterId);
      const row = (await client.query(`UPDATE promotions SET stopped_at=COALESCE(stopped_at,now()) WHERE master_id=$1 AND id=$2 RETURNING ${promotionColumns}`,
        [masterId, id.toLowerCase()])).rows[0];
      if (!row) throw new NotFoundException('Акция не найдена.');
      return row;
    });
  }
  /** Deletes a promotion; bookings keep its discount and name. */
  async deletePromotion(masterId: string, id: string) {
    z.string().uuid().parse(id);
    return this.db.transaction(async client => {
      await this.lock(client, masterId);
      const result = await client.query('DELETE FROM promotions WHERE master_id=$1 AND id=$2', [masterId, id.toLowerCase()]);
      if (!result.rowCount) throw new NotFoundException('Акция не найдена.');
      return { ok: true };
    });
  }
  /** Sets or removes ([body] null) the client's "Персональная скидка". Existing bookings keep theirs. */
  async setClientDiscount(masterId: string, id: string, body: unknown) {
    z.string().uuid().parse(id);
    const input = body === null ? null : clientDiscountSchema(countries[await this.country(masterId)].moneyStep).parse(body);
    // Same lock as booking creation: a booking sees either the old discount or the new one, never a mix.
    return this.db.transaction(async client => {
      await this.lock(client, masterId);
      // Removing a discount stays free, so a master back on Free can still clear old ones.
      if (input) await this.subscriptions.requirePremium(masterId, client);
      const result = await client.query(
        'UPDATE clients SET discount_kind=$3,discount_value=$4,discount_note=$5 WHERE master_id=$1 AND id=$2 AND deleted_at IS NULL RETURNING id',
        [masterId, id.toLowerCase(), input?.kind ?? null, input?.value ?? null, input?.note ?? '']);
      if (!result.rowCount) throw new NotFoundException('Клиент не найден.');
      return { discount: input };
    });
  }
  private async ensureClient(client: PoolClient, masterId: string, contact: z.infer<typeof clientSchema>) {
    const existing = (await client.query('SELECT id,phone,deleted_at FROM clients WHERE master_id=$1 AND id=$2', [masterId, contact.id])).rows[0];
    if (existing) {
      if (existing.deleted_at) throw new ConflictException('Клиент удалён. Обновите список клиентов.');
      if (existing.phone !== contact.phone) throw new ConflictException('Телефон клиента изменился. Обновите список клиентов.');
      return;
    }
    await client.query('INSERT INTO clients(id,master_id,name,phone,note) VALUES($1,$2,$3,$4,$5)', [contact.id, masterId, contact.name, contact.phone, contact.note]);
    await this.takeOverDeleted(client, masterId, contact.id, contact.phone);
  }
  /**
   * A number that comes back brings its history: the current client [id] with [phone] takes over the
   * visits of deleted clients with that phone, and those rows go. Called under the master lock.
   */
  async takeOverDeleted(client: PoolClient, masterId: string, id: string, phone: string) {
    const gone = (await client.query('SELECT id FROM clients WHERE master_id=$1 AND phone=$2 AND deleted_at IS NOT NULL', [masterId, phone])).rows.map(row => row.id as string);
    if (!gone.length) return;
    await client.query('UPDATE calendar_events SET client_id=$2 WHERE master_id=$1 AND client_id=ANY($3::uuid[])', [masterId, id, gone]);
    await client.query('DELETE FROM clients WHERE master_id=$1 AND id=ANY($2::uuid[])', [masterId, gone]);
  }
  async setClientBlocked(masterId: string, id: string, body: unknown) {
    z.string().uuid().parse(id);
    const { blocked } = z.object({ blocked: z.boolean() }).strict().parse(body);
    return this.db.transaction(async client => {
      await this.lock(client, masterId);
      const updated = await client.query('UPDATE clients SET blocked=$3 WHERE master_id=$1 AND id=$2 AND deleted_at IS NULL RETURNING id', [masterId, id, blocked]);
      if (!updated.rowCount) throw new NotFoundException();
      return { ok: true };
    });
  }
  /**
   * Removes a client from the master's base. Their past visits stay in the schedule and the reports
   * under the kept name; the note, discount and block go. Refused while the client has an upcoming
   * visit or request: the master cancels those first, so no booking the client expects stays orphaned.
   */
  async deleteClient(masterId: string, id: string) {
    z.string().uuid().parse(id);
    return this.db.transaction(async client => {
      await this.lock(client, masterId);
      const found = await client.query('SELECT 1 FROM clients WHERE master_id=$1 AND id=$2 AND deleted_at IS NULL', [masterId, id]);
      if (!found.rowCount) throw new NotFoundException();
      const upcoming = await client.query(`SELECT 1 FROM calendar_events WHERE master_id=$1 AND client_id=$2
        AND status IN ('pending','scheduled') AND ends_at>now() LIMIT 1`, [masterId, id]);
      if (upcoming.rowCount) throw new ConflictException('У клиента есть предстоящие записи. Сначала отмените их.');
      await client.query(`UPDATE clients SET deleted_at=now(),note='',blocked=false,discount_kind=NULL,discount_value=NULL,discount_note=''
        WHERE master_id=$1 AND id=$2`, [masterId, id]);
      return { ok: true };
    });
  }
  async addClient(masterId: string, body: unknown) {
    const input = z.object({ requestId: z.string().uuid(), client: clientSchema }).strict().parse(body);
    return this.idempotent(masterId, 'clients', input.requestId, input, async client => {
      await this.ensureClient(client, masterId, input.client);
      return { id: input.client.id };
    });
  }
  private inHours(profile: Profile, start: DateTime, minutes: number, kind: 'booking' | 'break') {
    if (profile.workplaces !== undefined) {
      const local = start.setZone(profile.timezone), minute = local.hour * 60 + local.minute;
      const interval = intervalsOn(profile, local).find(i => minute >= i.start && minute + minutes <= i.end);
      return !!interval && !!workplaceAt(profile, start, minutes) && local.second === 0 && local.millisecond === 0 && (minute - interval.start) % 15 === 0;
    }
    if (!profile.hours) throw new BadRequestException('Сначала заполните профиль и рабочий график.');
    const local = start.setZone(profile.timezone);
    const h = profile.hours;
    const minute = local.hour * 60 + local.minute;
    const range = dayRange(h, local.weekday - 1);
    if (!local.isValid || !h.weekdays.includes(local.weekday - 1) || minute < range.start || minute + minutes > range.end || local.second !== 0 || local.millisecond !== 0 || (minute - range.start) % 15 !== 0) return false;
    if (kind === 'booking' && h.breakEnd > h.breakStart && minute < h.breakEnd && minute + minutes > h.breakStart) return false;
    return true;
  }
  async checkSlot(client: PoolClient, masterId: string, profile: Profile, start: DateTime, minutes: number, kind: 'booking' | 'break') {
    if (start.toMillis() < Date.now() || !this.inHours(profile, start, minutes, kind)) throw new ConflictException('Время не соответствует рабочему графику или уже прошло.');
    const day = start.setZone(profile.timezone).toISODate();
    if ((await client.query('SELECT 1 FROM closed_days WHERE master_id=$1 AND day=$2', [masterId, day])).rowCount) throw new ConflictException('Этот день закрыт для новых записей.');
  }
  async createBookings(masterId: string, body: unknown) {
    const input = bookingSchema.parse(body);
    const country = await this.country(masterId);
    // bookingSchema accepts any whole number of minor units; a one-off discount also follows the master's money step.
    if (input.discount) z.object({ discount: bookingDiscountSchema(countries[country].moneyStep) }).parse({ discount: input.discount });
    return this.idempotent(masterId, 'bookings', input.requestId, input, async (client, profile) => {
      const minutes = input.services.reduce((total, item) => total + item.minutes, 0);
      const seriesId = input.starts.length > 1 ? randomUUID() : null;
      await this.ensureClient(client, masterId, input.client);
      const services = colorServices(input.services, profile.services);
      const days = input.starts.map(raw => DateTime.fromISO(raw, { setZone: true }).setZone(profile.timezone).toISODate()!);
      const discount = await this.bookingDiscount(client, masterId, input.client.id, input.discount, days);
      const off = discountMinor(services.reduce((sum, item) => sum + item.priceMinor, 0), discount, country);
      const ids: string[] = [];
      for (const [index, raw] of input.starts.entries()) {
        const start = DateTime.fromISO(raw, { setZone: true });
        if (input.expectedWorkplaces && addressKey(input.expectedWorkplaces[index] ?? null) !== addressKey(workplaceAt(profile, start, minutes))) {
          throw new ConflictException('Адрес приёма изменился. Обновите расписание и проверьте адрес перед созданием записи.');
        }
        await this.checkSlot(client, masterId, profile, start, minutes, 'booking');
        const id = randomUUID();
        await client.query(`INSERT INTO calendar_events(id,master_id,kind,client_id,starts_at,ends_at,services,note,remind_client,series_id,workplace,buffer_minutes,
            discount_kind,discount_value,discount_source,discount_minor,discount_label,reminder_lead)
          VALUES($1,$2,'booking',$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17)`, [id, masterId, input.client.id, start.toISO(), start.plus({ minutes }).toISO(), JSON.stringify(services), input.note, input.remindClient, seriesId, JSON.stringify(workplaceAt(profile, start, minutes)), input.bufferMinutes ?? 0,
            off ? discount!.kind : null, off ? discount!.value : null, off ? discount!.source : null, off, off ? discount!.label ?? null : null,
            input.reminderLead ?? null]);
        // The break after the visit may run past working hours; it only has to be free (409 otherwise).
        if (input.bufferMinutes) await this.addBuffer(client, masterId, id);
        ids.push(id);
      }
      return { ids, seriesId };
    });
  }
  /** Puts back a booking's "Перерыв после услуги" right after it; the no-overlap constraint rejects a taken slot (409). */
  private async addBuffer(client: PoolClient, masterId: string, id: string) {
    await client.query(`INSERT INTO calendar_events(id,master_id,kind,starts_at,ends_at,parent_id)
      SELECT $3,master_id,'break',ends_at,ends_at+make_interval(mins=>buffer_minutes),id FROM calendar_events
      WHERE master_id=$1 AND id=$2 AND kind='booking' AND buffer_minutes>0
        AND NOT EXISTS (SELECT 1 FROM calendar_events c WHERE c.master_id=$1 AND c.parent_id=$2)`, [masterId, id, randomUUID()]);
  }
  async addBreak(masterId: string, body: unknown) {
    const input = breakSchema.parse(body);
    return this.idempotent(masterId, 'breaks', input.requestId, input, async (client, profile) => {
      const start = DateTime.fromISO(input.start, { setZone: true });
      await this.checkSlot(client, masterId, profile, start, input.minutes, 'break');
      const id = randomUUID();
      await client.query("INSERT INTO calendar_events(id,master_id,kind,starts_at,ends_at) VALUES($1,$2,'break',$3,$4)", [id, masterId, start.toISO(), start.plus({ minutes: input.minutes }).toISO()]);
      return { id };
    });
  }
  async confirm(masterId: string, id: string) {
    z.string().uuid().parse(id);
    return this.db.transaction(async client => {
      await this.lock(client, masterId);
      const event = (await client.query("SELECT status,starts_at FROM calendar_events WHERE master_id=$1 AND id=$2 AND kind='booking'", [masterId, id])).rows[0];
      if (!event) throw new NotFoundException('Запись не найдена.');
      if (event.status === 'scheduled') return { ok: true };
      if (event.status !== 'pending') throw new ConflictException('Заявка уже отменена. Обновите расписание.');
      if (new Date(event.starts_at).getTime() <= Date.now()) throw new ConflictException('Время заявки уже прошло. Отмените её и согласуйте другое время.');
      await client.query("UPDATE calendar_events SET status='scheduled' WHERE master_id=$1 AND id=$2", [masterId, id]);
      return { ok: true };
    });
  }
  async cancel(masterId: string, id: string) {
    z.string().uuid().parse(id);
    await this.db.transaction(async client => {
      await this.lock(client, masterId);
      const result = await client.query("UPDATE calendar_events SET status='cancelled' WHERE master_id=$1 AND id=$2 AND kind='booking' RETURNING id", [masterId, id]);
      if (!result.rowCount) throw new NotFoundException('Запись не найдена.');
      await client.query('DELETE FROM calendar_events WHERE master_id=$1 AND parent_id=$2', [masterId, id]); // Its break frees up too.
    });
    return { ok: true };
  }
  /** Brings back a cancelled booking that has not started yet, if its time is still free. */
  async restore(masterId: string, id: string) {
    z.string().uuid().parse(id);
    return this.db.transaction(async client => {
      await this.lock(client, masterId);
      const event = (await client.query(`SELECT e.status,e.starts_at,c.deleted_at FROM calendar_events e JOIN clients c ON c.master_id=e.master_id AND c.id=e.client_id
        WHERE e.master_id=$1 AND e.id=$2 AND e.kind='booking'`, [masterId, id])).rows[0];
      if (!event) throw new NotFoundException('Запись не найдена.');
      if (event.status === 'scheduled') return { ok: true };
      if (event.deleted_at) throw new ConflictException('Клиент удалён. Добавьте его снова, чтобы записать.');
      if (event.status !== 'cancelled') throw new ConflictException('Восстановить можно только отменённую запись.');
      if (new Date(event.starts_at).getTime() <= Date.now()) throw new ConflictException('Время записи уже прошло.');
      // The no-overlap constraint rejects the update if the slot was taken meanwhile (409).
      await client.query("UPDATE calendar_events SET status='scheduled' WHERE master_id=$1 AND id=$2", [masterId, id]);
      await this.addBuffer(client, masterId, id); // Its break comes back too, and must still be free.
      return { ok: true };
    });
  }
  /** Marks a finished confirmed visit as a no-show, or restores it as completed. */
  async setAttendance(masterId: string, id: string, body: unknown) {
    z.string().uuid().parse(id);
    const { noShow } = z.object({ noShow: z.boolean() }).strict().parse(body);
    return this.db.transaction(async client => {
      await this.lock(client, masterId);
      const event = (await client.query("SELECT status,ends_at FROM calendar_events WHERE master_id=$1 AND id=$2 AND kind='booking'", [masterId, id])).rows[0];
      if (!event) throw new NotFoundException('Запись не найдена.');
      if (!['scheduled', 'no_show'].includes(event.status)) throw new ConflictException('Отметить неявку можно только у подтверждённой записи.');
      if (new Date(event.ends_at).getTime() > Date.now()) throw new ConflictException('Приём ещё не завершился.');
      await client.query('UPDATE calendar_events SET status=$3 WHERE master_id=$1 AND id=$2', [masterId, id, noShow ? 'no_show' : 'scheduled']);
      return { ok: true };
    });
  }
  /**
   * What a completed visit came to, when it differs from the booked services minus the discount;
   * null goes back to that. Only a visit that took place: confirmed and over. Private to the master.
   */
  async setAmount(masterId: string, id: string, body: unknown) {
    z.string().uuid().parse(id);
    const { amountMinor } = visitAmountSchema(countries[await this.country(masterId)].moneyStep).parse(body);
    // One conditional statement, so a no-show or cancellation committed meanwhile can't be written over.
    const updated = await this.db.pool.query(
      `UPDATE calendar_events SET final_minor=$3 WHERE master_id=$1 AND id=$2 AND kind='booking' AND status='scheduled' AND ends_at<=now() RETURNING id`,
      [masterId, id, amountMinor]);
    if (updated.rowCount) return { amountMinor };
    const exists = (await this.db.pool.query("SELECT 1 FROM calendar_events WHERE master_id=$1 AND id=$2 AND kind='booking'", [masterId, id])).rowCount;
    if (!exists) throw new NotFoundException('Запись не найдена.');
    throw new ConflictException('Сумму можно изменить только у состоявшегося визита.');
  }
  /** The master's note on one visit: wishes before it, what was done after. Private to the master. */
  async setNote(masterId: string, id: string, body: unknown) {
    z.string().uuid().parse(id);
    const { note } = z.object({ note: z.string().trim().max(4000) }).strict().parse(body);
    // One conditional statement, so a cancellation committed meanwhile can't be written over.
    const updated = await this.db.pool.query(
      "UPDATE calendar_events SET note=$3 WHERE master_id=$1 AND id=$2 AND kind='booking' AND status<>'cancelled' RETURNING id", [masterId, id, note]);
    if (updated.rowCount) return { note };
    const exists = (await this.db.pool.query("SELECT 1 FROM calendar_events WHERE master_id=$1 AND id=$2 AND kind='booking'", [masterId, id])).rowCount;
    if (!exists) throw new NotFoundException('Запись не найдена.');
    throw new ConflictException('У отменённой записи заметку изменить нельзя.');
  }
  async closeDay(masterId: string, day: string, body: unknown) {
    daySchema.parse(day);
    const { closed } = z.object({ closed: z.boolean() }).strict().parse(body);
    await this.db.transaction(async client => {
      await this.lock(client, masterId);
      if (closed) await client.query('INSERT INTO closed_days(master_id,day) VALUES($1,$2) ON CONFLICT DO NOTHING', [masterId, day]);
      else await client.query('DELETE FROM closed_days WHERE master_id=$1 AND day=$2', [masterId, day]);
    });
    return { day, closed };
  }
  /** Free starts for a visit of [rawMinutes]; with [rawBuffer], the break after it must be free too. */
  async availability(masterId: string, day: string, rawMinutes: string, rawBuffer?: string) {
    daySchema.parse(day);
    const minutes = z.coerce.number().int().min(5).max(720).parse(rawMinutes);
    const buffer = z.coerce.number().int().min(0).max(120).parse(rawBuffer ?? 0);
    const master = await this.readMaster(masterId);
    const profile = profileSchema.parse(master.profile);
    if (await this.isClosed(masterId, day)) return { starts: [] };
    const starts: string[] = [];
    const midnight = DateTime.fromISO(day, { zone: profile.timezone });
    const intervals = intervalsOn(profile, midnight);
    const range = profile.workplaces !== undefined
      ? { start: Math.min(...intervals.map(i => i.start)), end: Math.max(...intervals.map(i => i.end)) }
      : dayRange(profile.hours, midnight.weekday - 1);
    const busy = (await this.db.pool.query(
      `SELECT starts_at AS start, ends_at AS end FROM calendar_events
       WHERE master_id=$1 AND starts_at<$3 AND ends_at>$2 AND status IN ('scheduled','pending')`,
      [masterId, midnight.toJSDate(), midnight.plus({ days: 1, minutes: buffer }).toJSDate()])).rows as { start: Date; end: Date }[];
    const locations: Record<string, unknown> = {};
    for (let minute = range.start; minute + minutes <= range.end; minute += profile.workplaces !== undefined ? 1 : 15) {
      const start = midnight.plus({ minutes: minute });
      const end = start.plus({ minutes });
      if (start.toMillis() <= Date.now() || !this.inHours(profile, start, minutes, 'booking')) continue;
      const free = end.plus({ minutes: buffer }).toMillis();
      if (busy.some(e => e.start.getTime() < free && e.end.getTime() > start.toMillis())) continue;
      starts.push(start.toISO()!);
      locations[start.toISO()!] = workplaceAt(profile, start, minutes);
    }
    return profile.workplaces !== undefined ? { starts, locations } : { starts };
  }
}
