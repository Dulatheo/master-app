import { ConflictException, Injectable, NotFoundException, BadRequestException } from '@nestjs/common';
import { randomUUID } from 'node:crypto';
import { DateTime } from 'luxon';
import { PoolClient } from 'pg';
import { z } from 'zod';
import { digest } from './auth';
import { Database } from './database';
import { PhotoService } from './photos';
import { bookingSchema, breakSchema, clientSchema, customServiceSchema, dayRange, daySchema, Profile, profileSchema } from './schemas';

const eventColumns = `e.id,e.kind,e.client_id AS "clientId",c.name AS "clientName",c.phone AS "clientPhone",
  e.starts_at AS start,e.ends_at AS end,e.services,concat_ws(E'\n',nullif(e.note,''),nullif(e.customer_note,'')) AS note,e.remind_client AS "remindClient",e.status,e.series_id AS "seriesId"`;

@Injectable()
export class WorkspaceService {
  constructor(private readonly db: Database, private readonly photos: PhotoService) {}
  async snapshot(masterId: string) {
    return this.db.transaction(async client => {
      await client.query('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY');
      const master = (await client.query('SELECT id,phone,profile,profile_complete AS "profileComplete" FROM masters WHERE id=$1', [masterId])).rows[0];
      const clients = (await client.query('SELECT id,name,phone,note,blocked FROM clients WHERE master_id=$1 ORDER BY created_at DESC,id', [masterId])).rows;
      const events = (await client.query(`SELECT ${eventColumns} FROM calendar_events e LEFT JOIN clients c ON c.master_id=e.master_id AND c.id=e.client_id WHERE e.master_id=$1 ORDER BY e.starts_at,e.id`, [masterId])).rows;
      const closedDays = (await client.query("SELECT to_char(day,'YYYY-MM-DD') AS day FROM closed_days WHERE master_id=$1 ORDER BY day", [masterId])).rows.map(row => row.day);
      const bookingPage = (await client.query('SELECT slug,enabled,auto_confirm AS "autoConfirm" FROM booking_pages WHERE master_id=$1', [masterId])).rows[0] ?? null;
      const customServices = (await client.query('SELECT id,name FROM custom_services WHERE master_id=$1 ORDER BY created_at,id', [masterId])).rows;
      return { master, clients, events, closedDays, bookingPage, customServices };
    });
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
    const master = (await client.query('SELECT profile FROM masters WHERE id=$1 FOR UPDATE', [masterId])).rows[0];
    if (!master) throw new NotFoundException();
    return master.profile;
  }
  async saveProfile(masterId: string, body: unknown) {
    const profile = profileSchema.parse(body);
    if (profile.photos) profile.photos.portfolio = [];
    const prepared = profile.photos ? await this.photos.prepare(profile.photos) : undefined;
    await this.db.transaction(async client => {
      const previous = await this.lock(client, masterId);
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
    return { profile, profileComplete: true };
  }
  async idempotent<T>(masterId: string, route: string, requestId: string, body: unknown, work: (client: PoolClient, profile: Profile) => Promise<T>, authorize?: (client: PoolClient) => Promise<void>): Promise<T> {
    return this.db.transaction(async client => {
      const profile = await this.lock(client, masterId);
      await authorize?.(client);
      const hash = digest(JSON.stringify(body));
      const previous = (await client.query('SELECT payload_hash,response FROM request_results WHERE master_id=$1 AND route=$2 AND request_id=$3', [masterId, route, requestId])).rows[0];
      if (previous) {
        if (previous.payload_hash !== hash) throw new ConflictException('Этот идентификатор запроса уже использован с другими данными.');
        return previous.response;
      }
      const result = await work(client, profile);
      await client.query('INSERT INTO request_results(master_id,route,request_id,payload_hash,response) VALUES($1,$2,$3,$4,$5)', [masterId, route, requestId, hash, JSON.stringify(result)]);
      return result;
    });
  }
  private async ensureClient(client: PoolClient, masterId: string, contact: z.infer<typeof clientSchema>) {
    const existing = (await client.query('SELECT id,phone FROM clients WHERE master_id=$1 AND id=$2', [masterId, contact.id])).rows[0];
    if (existing) {
      if (existing.phone !== contact.phone) throw new ConflictException('Телефон клиента изменился. Обновите список клиентов.');
      return;
    }
    await client.query('INSERT INTO clients(id,master_id,name,phone,note) VALUES($1,$2,$3,$4,$5)', [contact.id, masterId, contact.name, contact.phone, contact.note]);
  }
  async setClientBlocked(masterId: string, id: string, body: unknown) {
    z.string().uuid().parse(id);
    const { blocked } = z.object({ blocked: z.boolean() }).strict().parse(body);
    return this.db.transaction(async client => {
      await this.lock(client, masterId);
      const updated = await client.query('UPDATE clients SET blocked=$3 WHERE master_id=$1 AND id=$2 RETURNING id', [masterId, id, blocked]);
      if (!updated.rowCount) throw new NotFoundException();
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
    return this.idempotent(masterId, 'bookings', input.requestId, input, async (client, profile) => {
      const minutes = input.services.reduce((total, item) => total + item.minutes, 0);
      const seriesId = input.starts.length > 1 ? randomUUID() : null;
      await this.ensureClient(client, masterId, input.client);
      const ids: string[] = [];
      for (const raw of input.starts) {
        const start = DateTime.fromISO(raw, { setZone: true });
        await this.checkSlot(client, masterId, profile, start, minutes, 'booking');
        const id = randomUUID();
        await client.query(`INSERT INTO calendar_events(id,master_id,kind,client_id,starts_at,ends_at,services,note,remind_client,series_id)
          VALUES($1,$2,'booking',$3,$4,$5,$6,$7,$8,$9)`, [id, masterId, input.client.id, start.toISO(), start.plus({ minutes }).toISO(), JSON.stringify(input.services), input.note, input.remindClient, seriesId]);
        ids.push(id);
      }
      return { ids, seriesId };
    });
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
    });
    return { ok: true };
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
  async availability(masterId: string, day: string, rawMinutes: string) {
    daySchema.parse(day);
    const minutes = z.coerce.number().int().min(5).max(720).parse(rawMinutes);
    const snapshot = await this.snapshot(masterId);
    const profile = profileSchema.parse(snapshot.master.profile);
    if (snapshot.closedDays.includes(day)) return { starts: [] };
    const starts: string[] = [];
    const midnight = DateTime.fromISO(day, { zone: profile.timezone });
    const range = dayRange(profile.hours, midnight.weekday - 1);
    for (let minute = range.start; minute + minutes <= range.end; minute += 15) {
      const start = midnight.plus({ minutes: minute });
      const end = start.plus({ minutes });
      if (start.toMillis() <= Date.now() || !this.inHours(profile, start, minutes, 'booking')) continue;
      if (snapshot.events.some(e => ['scheduled', 'pending'].includes(e.status) && new Date(e.start).getTime() < end.toMillis() && new Date(e.end).getTime() > start.toMillis())) continue;
      starts.push(start.toISO()!);
    }
    return { starts };
  }
}
