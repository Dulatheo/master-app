import { BadRequestException, ConflictException, Injectable, NotFoundException } from '@nestjs/common';
import { randomUUID } from 'node:crypto';
import { DateTime } from 'luxon';
import { z } from 'zod';
import { Database } from './database';
import { WorkspaceService } from './workspace';
import { PhotoService } from './photos';
import { daySchema, Profile, profileSchema } from './schemas';

const idsSchema = z.array(z.string().uuid().transform(id => id.toLowerCase())).min(1).max(20)
  .refine(ids => new Set(ids).size === ids.length, 'Выберите каждую услугу только один раз.');
const bookingInput = z.object({
  requestId: z.string().uuid(), serviceIds: idsSchema, start: z.string().datetime({ offset: true }),
  name: z.string().trim().min(1).max(200), note: z.string().trim().max(4000),
  expectedTotalMinor: z.number().int().min(0).max(20_000_000_000), expectedMinutes: z.number().int().min(5).max(720),
}).strict();

@Injectable()
export class CustomerBookingService {
  constructor(private readonly db: Database, private readonly workspace: WorkspaceService, private readonly photos: PhotoService) {}
  private async page(slug: string) {
    const row = (await this.db.pool.query(`SELECT p.master_id,p.slug,p.enabled,p.auto_confirm,m.profile,m.profile_complete
      FROM booking_pages p JOIN masters m ON m.id=p.master_id WHERE p.slug=$1`, [slug])).rows[0];
    if (!row?.enabled || !row.profile_complete) throw new NotFoundException('Страница записи недоступна. Свяжитесь с мастером.');
    return { autoConfirm: row.auto_confirm as boolean, masterId: row.master_id as string, profile: profileSchema.parse(row.profile) };
  }
  private dates(profile: Profile) {
    const today = DateTime.now().setZone(profile.timezone).startOf('day');
    return { minDay: today.toISODate()!, maxDay: today.plus({ days: 90 }).toISODate()! };
  }
  private checkDay(profile: Profile, day: string) {
    daySchema.parse(day);
    const { minDay, maxDay } = this.dates(profile);
    if (day < minDay || day > maxDay) throw new BadRequestException('Выберите дату в ближайшие 90 дней.');
  }
  private selection(profile: Profile, ids: string[]) {
    const services = ids.map(id => {
      const service = profile.services.find(s => s.id.toLowerCase() === id);
      if (!service) throw new ConflictException('Список услуг изменился. Обновите страницу.');
      return service;
    });
    const minutes = services.reduce((sum, s) => sum + s.minutes, 0);
    const totalMinor = services.reduce((sum, s) => sum + s.priceMinor, 0);
    if (minutes > 720) throw new BadRequestException('Визит не может длиться больше 12 часов.');
    return { services, minutes, totalMinor };
  }
  async publicProfile(slug: string) {
    const { profile, autoConfirm } = await this.page(slug);
    // Only these explicitly published fields may leave the master's workspace.
    return { name: [profile.firstName, profile.lastName].filter(Boolean).join(' '), specialization: profile.specialization,
      autoConfirm, city: profile.city, address: profile.address, apartment: profile.apartment, floor: profile.floor, entrance: profile.entrance, additionalInfo: profile.additionalInfo, timezone: profile.timezone, currency: profile.currency,
      services: profile.services, photos: { avatar: profile.photos?.avatar ? { id: profile.photos.avatar.id } : null,
        portfolio: (profile.photos?.portfolio ?? []).map(p => ({ id: p.id, category: p.category ?? 'work' })) }, ...this.dates(profile) };
  }
  async photo(slug: string, id: string) {
    const { masterId, profile } = await this.page(slug);
    const photos = [...(profile.photos?.avatar ? [profile.photos.avatar] : []), ...(profile.photos?.portfolio ?? [])];
    if (!photos.some(p => p.id === id.toLowerCase())) throw new NotFoundException();
    return this.photos.get(masterId, id);
  }
  async setEnabled(masterId: string, body: unknown) {
    const { enabled, autoConfirm } = z.object({ enabled: z.boolean().optional(), autoConfirm: z.boolean().optional() }).strict().refine(v => v.enabled !== undefined || v.autoConfirm !== undefined).parse(body);
    return this.db.transaction(async client => {
      const row = (await client.query('SELECT profile,profile_complete FROM masters WHERE id=$1 FOR UPDATE', [masterId])).rows[0];
      if (!row) throw new NotFoundException();
      if (enabled && (!row.profile_complete || !row.profile.services?.length)) throw new BadRequestException('Сначала заполните профиль и добавьте услуги.');
      await client.query(`INSERT INTO booking_pages(master_id,slug) VALUES($1,$2) ON CONFLICT(master_id) DO NOTHING`, [masterId, 'm-' + randomUUID().replaceAll('-', '')]);
      return (await client.query(`UPDATE booking_pages SET enabled=COALESCE($2,enabled),auto_confirm=COALESCE($3,auto_confirm)
        WHERE master_id=$1 RETURNING slug,enabled,auto_confirm AS "autoConfirm"`, [masterId, enabled ?? null, autoConfirm ?? null])).rows[0];
    });
  }
  async availability(slug: string, day: string, rawIds: string) {
    const ids = idsSchema.parse(typeof rawIds === 'string' ? rawIds.split(',') : []);
    const { masterId, profile } = await this.page(slug);
    this.checkDay(profile, day);
    const { minutes, totalMinor } = this.selection(profile, ids);
    return { ...await this.workspace.availability(masterId, day, String(minutes)), minutes, totalMinor };
  }
  async create(slug: string, customerId: string, phone: string, body: unknown) {
    const input = bookingInput.parse(body);
    // Lookup permits an idempotent retry even if the master has since hidden the page.
    const page = (await this.db.pool.query('SELECT master_id FROM booking_pages WHERE slug=$1', [slug])).rows[0];
    if (!page) throw new NotFoundException();
    const masterId = page.master_id as string;
    return this.workspace.idempotent(masterId, `customer-bookings:${customerId}`, input.requestId, input, async (client, profile) => {
      const page = (await client.query('SELECT auto_confirm FROM booking_pages WHERE master_id=$1 AND enabled=true', [masterId])).rows[0];
      if (!page) throw new NotFoundException('Мастер временно закрыл онлайн-запись.');
      const status = page.auto_confirm ? 'scheduled' : 'pending';
      const { services, minutes, totalMinor } = this.selection(profile, input.serviceIds);
      if (minutes !== input.expectedMinutes || totalMinor !== input.expectedTotalMinor) throw new ConflictException('Стоимость или длительность изменились. Обновите страницу и проверьте услуги.');
      const start = DateTime.fromISO(input.start, { setZone: true });
      this.checkDay(profile, start.setZone(profile.timezone).toISODate()!);
      await this.workspace.checkSlot(client, masterId, profile, start, minutes, 'booking');
      let contact = (await client.query('SELECT id FROM clients WHERE master_id=$1 AND phone=$2', [masterId, phone])).rows[0];
      if (!contact) contact = (await client.query(`INSERT INTO clients(id,master_id,name,phone,note) VALUES($1,$2,$3,$4,'') RETURNING id`, [randomUUID(), masterId, input.name, phone])).rows[0];
      const id = randomUUID();
      const end = start.plus({ minutes }).toISO()!;
      await client.query(`INSERT INTO calendar_events(id,master_id,kind,client_id,starts_at,ends_at,services,booked_by_customer_id,customer_note,status)
        VALUES($1,$2,'booking',$3,$4,$5,$6,$7,$8,$9)`, [id, masterId, contact.id, start.toISO(), end, JSON.stringify(services), customerId, input.note, status]);
      return { id, start: start.toISO(), end, services, totalMinor, status };
    });
  }
  async bookings(customerId: string) {
    return { bookings: (await this.db.pool.query(`SELECT e.id,e.starts_at AS start,e.ends_at AS end,e.services,e.status,e.customer_note AS note,
      p.slug,m.profile->>'firstName' AS "masterName",m.profile->>'timezone' AS timezone
      FROM calendar_events e JOIN masters m ON m.id=e.master_id JOIN booking_pages p ON p.master_id=e.master_id
      WHERE e.booked_by_customer_id=$1 ORDER BY e.starts_at DESC,e.id`, [customerId])).rows };
  }
  async booking(customerId: string, id: string) {
    z.string().uuid().parse(id);
    const row = (await this.db.pool.query(`SELECT e.id,e.starts_at AS start,e.ends_at AS end,e.services,e.status,e.customer_note AS note,
      p.slug,concat_ws(' ',m.profile->>'firstName',m.profile->>'lastName') AS "masterName",m.profile->>'timezone' AS timezone,
      m.profile->>'city' AS city,m.profile->>'address' AS address,m.profile->>'apartment' AS apartment,
      m.profile->>'floor' AS floor,m.profile->>'entrance' AS entrance,m.profile->>'additionalInfo' AS "additionalInfo"
      FROM calendar_events e JOIN masters m ON m.id=e.master_id JOIN booking_pages p ON p.master_id=e.master_id
      WHERE e.id=$1 AND e.booked_by_customer_id=$2`, [id, customerId])).rows[0];
    if (!row) throw new NotFoundException('Запись не найдена.');
    return row;
  }
  async cancel(customerId: string, id: string) {
    z.string().uuid().parse(id);
    await this.db.transaction(async client => {
      const event = (await client.query('SELECT master_id FROM calendar_events WHERE id=$1 AND booked_by_customer_id=$2', [id, customerId])).rows[0];
      if (!event) throw new NotFoundException('Запись не найдена.');
      await client.query('SELECT id FROM masters WHERE id=$1 FOR UPDATE', [event.master_id]);
      const row = (await client.query('SELECT status,starts_at FROM calendar_events WHERE master_id=$1 AND id=$2 AND booked_by_customer_id=$3', [event.master_id, id, customerId])).rows[0];
      if (row.status === 'cancelled') return;
      if (new Date(row.starts_at).getTime() <= Date.now()) throw new ConflictException('Для отмены начавшегося визита свяжитесь с мастером.');
      await client.query("UPDATE calendar_events SET status='cancelled' WHERE master_id=$1 AND id=$2", [event.master_id, id]);
    });
    return { ok: true };
  }
}
