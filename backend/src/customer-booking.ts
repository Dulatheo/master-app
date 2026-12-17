import { workplaceAt, addressKey, workplaceSchema } from './workplaces';
import { BadRequestException, ConflictException, ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { Pool, PoolClient } from 'pg';
import { randomUUID } from 'node:crypto';
import { DateTime } from 'luxon';
import { z } from 'zod';
import { Database } from './database';
import { WorkspaceService } from './workspace';
import { NotificationsService } from './notifications';
import { PhotoService } from './photos';
import { PushService } from './push';
import { daySchema, Profile, profileSchema } from './schemas';
import { countries, Country, countryOf, masterTimezoneSql, timezoneFor } from './countries';
import { phoneSchema } from './auth';
import { bestDiscount, Discount, DiscountOption } from './discounts';
import { cleanText } from './profanity';
import { SubscriptionsService } from './subscriptions';

/** The discount differs from the one the customer was shown; the page asks them to confirm the new price. */
export const discountChanged = 'Скидка на этот визит изменилась. Проверьте итоговую цену и подтвердите запись снова.';

const restrictedBooking = 'К сожалению данному мастеру запись ограничена.';
/** The master's time zone (SQL over `m` masters): the profile's, else the country's default. */
const masterZone = masterTimezoneSql('m');
const idsSchema = z.array(z.string().uuid().transform(id => id.toLowerCase())).min(1).max(20)
  .refine(ids => new Set(ids).size === ids.length, 'Выберите каждую услугу только один раз.');
const bookingInput = z.object({
  expectedWorkplace: workplaceSchema.nullable().optional(),
  requestId: z.string().uuid(), serviceIds: idsSchema, start: z.string().datetime({ offset: true }),
  // Public booking collects only the given name, never a separate surname.
  // Anyone can book, and the master sees both: the same profanity check as the master's own input.
  name: cleanText(100).pipe(z.string().min(1)), note: cleanText(4000),
  /** The services' list price and length the page showed; guards against catalog changes. */
  expectedTotalMinor: z.number().int().min(0).max(20_000_000_000), expectedMinutes: z.number().int().min(5).max(720),
  /** The discount the customer was shown. Only a confirmation of their screen: the server computes the real one. */
  expectedDiscountMinor: z.number().int().min(0).max(20_000_000_000).default(0),
}).strict();

@Injectable()
export class CustomerBookingService {
  constructor(private readonly db: Database, private readonly workspace: WorkspaceService, private readonly photos: PhotoService, private readonly notifications: NotificationsService, private readonly push: PushService, private readonly subscriptions: SubscriptionsService) {}
  private async assertAllowed(masterId: string, phone?: string, query: Pool | PoolClient = this.db.pool) {
    if (phone && (await query.query('SELECT 1 FROM clients WHERE master_id=$1 AND phone=$2 AND blocked=true', [masterId, phone])).rowCount)
      throw new ForbiddenException('Доступ к странице мастера ограничен.');
  }
  /** When the master limits online booking to saved clients, an unknown number cannot book. */
  private async assertClientBase(masterId: string, phone: string, query: Pool | PoolClient = this.db.pool) {
    const page = (await query.query('SELECT clients_only FROM booking_pages WHERE master_id=$1', [masterId])).rows[0];
    if (!page?.clients_only) return;
    const known = (await query.query('SELECT 1 FROM clients WHERE master_id=$1 AND phone=$2 AND deleted_at IS NULL', [masterId, phone])).rowCount;
    if (!known) throw new ForbiddenException(restrictedBooking);
  }
  private async page(slug: string, phone?: string) {
    const row = (await this.db.pool.query(`SELECT p.master_id,p.slug,p.enabled,p.auto_confirm,m.profile,m.profile_complete,m.country
      FROM booking_pages p JOIN masters m ON m.id=p.master_id WHERE p.slug=$1`, [slug])).rows[0];
    if (!row?.enabled || !row.profile_complete) throw new NotFoundException('Страница записи недоступна. Свяжитесь с мастером.');
    await this.assertAllowed(row.master_id, phone);
    const country = countryOf(row.country);
    const profile = profileSchema.parse(row.profile);
    // Profile saves already store these for the country; deriving them here keeps the page right regardless.
    profile.currency = countries[country].currency;
    profile.timezone = timezoneFor(country, profile.timezone, undefined);
    return { autoConfirm: row.auto_confirm as boolean, masterId: row.master_id as string, country, profile };
  }
  /** The signed-in customer's "Персональная скидка" at this master, if the master gave one. */
  private async personalDiscount(masterId: string, phone: string | undefined, client: Pool | PoolClient = this.db.pool): Promise<Discount | null> {
    if (!phone) return null;
    const row = (await client.query('SELECT discount_kind AS kind,discount_value AS value FROM clients WHERE master_id=$1 AND phone=$2 AND NOT blocked AND deleted_at IS NULL', [masterId, phone])).rows[0];
    return row?.kind ? { kind: row.kind, value: row.value } : null;
  }
  /**
   * Discounts never add up: the client's own or a promotion running on [day], whichever takes more off.
   * Both are Premium: a master on Free gives no discount on the page, though their settings are kept.
   */
  private async visitDiscount(masterId: string, country: Country, phone: string | undefined, day: string, totalMinor: number, client: Pool | PoolClient = this.db.pool) {
    if (!await this.subscriptions.isPremium(masterId, client)) return bestDiscount(totalMinor, [], country);
    const personal = await this.personalDiscount(masterId, phone, client);
    const options: DiscountOption[] = [...(personal ? [{ ...personal, source: 'personal' as const }] : []), ...await this.workspace.promotionsOn(client, masterId, day)];
    return bestDiscount(totalMinor, options, country);
  }
  /** Promotions the page can advertise: not stopped and not over yet. */
  private async publicPromotions(masterId: string, today: string) {
    return (await this.db.pool.query(`SELECT name,kind,value,to_char(starts_on,'YYYY-MM-DD') AS "startsOn",to_char(ends_on,'YYYY-MM-DD') AS "endsOn"
      FROM promotions WHERE master_id=$1 AND stopped_at IS NULL AND ends_on>=$2 ORDER BY starts_on,id`, [masterId, today])).rows;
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
  async publicProfile(slug: string, phone?: string) {
    const { profile, autoConfirm, masterId, country } = await this.page(slug, phone);
    const premium = await this.subscriptions.isPremium(masterId);
    // Only these explicitly published fields may leave the master's workspace.
    // Discounts are Premium; so is a page without the Jazu header and footer (`branding`).
    return { personalDiscount: premium ? await this.personalDiscount(masterId, phone) : null,
      promotions: premium ? await this.publicPromotions(masterId, this.dates(profile).minDay) : [], branding: !premium, name: [profile.firstName, profile.lastName].filter(Boolean).join(' '), specialization: null,
      autoConfirm, city: profile.city, address: profile.address, apartment: profile.apartment, floor: profile.floor, entrance: profile.entrance, additionalInfo: profile.additionalInfo, timezone: profile.timezone, currency: profile.currency, country,
      workplaces: profile.workplaces, services: profile.services, photos: { avatar: profile.photos?.avatar ? { id: profile.photos.avatar.id } : null }, ...this.dates(profile) };
  }
  async photo(slug: string, id: string, phone?: string) {
    const { masterId, profile } = await this.page(slug, phone);
    if (profile.photos?.avatar?.id !== id.toLowerCase()) throw new NotFoundException();
    return this.photos.get(masterId, id);
  }
  async setEnabled(masterId: string, body: unknown) {
    const { enabled, autoConfirm, clientsOnly } = z.object({
      enabled: z.boolean().optional(), autoConfirm: z.boolean().optional(), clientsOnly: z.boolean().optional(),
    }).strict().refine(v => v.enabled !== undefined || v.autoConfirm !== undefined || v.clientsOnly !== undefined).parse(body);
    return this.db.transaction(async client => {
      const row = (await client.query('SELECT profile,profile_complete FROM masters WHERE id=$1 FOR UPDATE', [masterId])).rows[0];
      if (!row) throw new NotFoundException();
      if (enabled && (!row.profile_complete || !row.profile.services?.length)) throw new BadRequestException('Сначала заполните профиль и добавьте услуги.');
      const publishable = row.profile_complete && row.profile.services?.length > 0;
      await client.query(`INSERT INTO booking_pages(master_id,slug,enabled) VALUES($1,$2,$3) ON CONFLICT(master_id) DO NOTHING`, [masterId, 'm-' + randomUUID().replaceAll('-', ''), publishable]);
      return (await client.query(`UPDATE booking_pages SET enabled=COALESCE($2,enabled),auto_confirm=COALESCE($3,auto_confirm),clients_only=COALESCE($4,clients_only)
        WHERE master_id=$1 RETURNING slug,enabled,auto_confirm AS "autoConfirm",clients_only AS "clientsOnly"`, [masterId, enabled ?? null, autoConfirm ?? null, clientsOnly ?? null])).rows[0];
    });
  }
  async checkClientAccess(slug: string, body: unknown) {
    // The page sends the name and comment too, so it can show a profanity error before a code is sent.
    const { phone } = z.object({ phone: phoneSchema, name: cleanText(100).optional(), note: cleanText(4000).optional() }).strict().parse(body);
    const row = (await this.db.pool.query(`SELECT p.master_id,p.enabled,m.profile_complete
      FROM booking_pages p JOIN masters m ON m.id=p.master_id WHERE p.slug=$1`, [slug])).rows[0];
    if (!row?.enabled || !row.profile_complete) throw new NotFoundException('Страница записи недоступна. Свяжитесь с мастером.');
    await this.assertAllowed(row.master_id, phone);
    await this.assertClientBase(row.master_id, phone);
    return { allowed: true };
  }
  async availability(slug: string, day: string, rawIds: string, phone?: string) {
    const ids = idsSchema.parse(typeof rawIds === 'string' ? rawIds.split(',') : []);
    const { masterId, profile, country } = await this.page(slug, phone);
    this.checkDay(profile, day);
    const { minutes, totalMinor } = this.selection(profile, ids);
    const available = await this.workspace.availability(masterId, day, String(minutes));
    const changes = (await this.db.pool.query("SELECT before_profile,after_profile FROM workplace_changes WHERE master_id=$1 AND changed_at>now()-interval '7 days'", [masterId])).rows;
    const changedStarts = available.starts.filter(start => changes.some(change =>
      workplaceAt(change.before_profile, DateTime.fromISO(start), minutes) !== null &&
      addressKey(workplaceAt(change.before_profile, DateTime.fromISO(start), minutes)) !== addressKey(workplaceAt(change.after_profile, DateTime.fromISO(start), minutes))));
    // The price the customer sees and confirms for this day: their discount or a running promotion.
    const { discount, off } = await this.visitDiscount(masterId, country, phone, day, totalMinor);
    return { ...available, ...(profile.workplaces !== undefined ? { changedStarts } : {}), minutes, totalMinor, discountMinor: off,
      discount: discount && { kind: discount.kind, value: discount.value, source: discount.source, label: discount.label ?? null } };
  }
  async create(slug: string, customerId: string, phone: string, body: unknown) {
    const input = bookingInput.parse(body);
    // Lookup permits an idempotent retry even if the master has since hidden the page.
    const page = (await this.db.pool.query('SELECT master_id FROM booking_pages WHERE slug=$1', [slug])).rows[0];
    if (!page) throw new NotFoundException();
    const masterId = page.master_id as string;
    await this.assertAllowed(masterId, phone);
    await this.assertClientBase(masterId, phone);
    const booking = await this.workspace.idempotent(masterId, `customer-bookings:${customerId}`, input.requestId, input, async (client, profile, country) => {
      const page = (await client.query('SELECT auto_confirm FROM booking_pages WHERE master_id=$1 AND enabled=true', [masterId])).rows[0];
      if (!page) throw new NotFoundException('Мастер временно закрыл онлайн-запись.');
      const status = page.auto_confirm ? 'scheduled' : 'pending';
      const { services, minutes, totalMinor } = this.selection(profile, input.serviceIds);
      // Catalog prices only; the discount is never taken from the browser.
      if (minutes !== input.expectedMinutes || totalMinor !== input.expectedTotalMinor) throw new ConflictException('Стоимость или длительность изменились. Обновите страницу и проверьте услуги.');
      // The current best discount for the visit day, read under the master lock that discount and promotion changes
      // also take. The booking stores what the server applied; a price the customer did not see is refused, never booked.
      const start = DateTime.fromISO(input.start, { setZone: true });
      const { discount, off } = await this.visitDiscount(masterId, country, phone, start.setZone(profile.timezone).toISODate()!, totalMinor, client);
      if (off !== input.expectedDiscountMinor) throw new ConflictException(discountChanged);
      if (profile.workplaces !== undefined && addressKey(input.expectedWorkplace ?? null) !== addressKey(workplaceAt(profile, start, minutes)))
        throw new ConflictException('Адрес приёма изменился. Выберите время заново и проверьте новый адрес.');
      this.checkDay(profile, start.setZone(profile.timezone).toISODate()!);
      await this.workspace.checkSlot(client, masterId, profile, start, minutes, 'booking');
      let contact = (await client.query('SELECT id FROM clients WHERE master_id=$1 AND phone=$2 AND deleted_at IS NULL', [masterId, phone])).rows[0];
      if (!contact) {
        contact = (await client.query(`INSERT INTO clients(id,master_id,name,phone,note) VALUES($1,$2,$3,$4,'') RETURNING id`, [randomUUID(), masterId, input.name, phone])).rows[0];
        await this.workspace.takeOverDeleted(client, masterId, contact.id, phone); // A deleted client who books again gets their history back.
      }
      const id = randomUUID();
      const end = start.plus({ minutes }).toISO()!;
      // A visit booked on the web page always gets the WhatsApp reminder (client-reminders.ts).
      await client.query(`INSERT INTO calendar_events(id,master_id,kind,client_id,starts_at,ends_at,services,booked_by_customer_id,customer_note,status,workplace,
          discount_kind,discount_value,discount_source,discount_minor,discount_label,remind_client)
        VALUES($1,$2,'booking',$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,true)`, [id, masterId, contact.id, start.toISO(), end, JSON.stringify(services), customerId, input.note, status, JSON.stringify(workplaceAt(profile, start, minutes)),
          off ? discount!.kind : null, off ? discount!.value : null, off ? discount!.source : null, off, off ? discount!.label ?? null : null]);
      await this.notifications.record(client, masterId, id, 'booking_request');
      return { id, start: start.toISO(), end, services, totalMinor, discountMinor: off, status, workplace: workplaceAt(profile, start, minutes) };
    }, async client => { await this.assertAllowed(masterId, phone, client); await this.assertClientBase(masterId, phone, client); });
    this.push.dispatch(masterId); // After the commit; a replayed request finds nothing new to push.
    return booking;
  }
  async bookings(customerId: string) {
    // nosemgrep: masterapp-sql-interpolated-identifier -- masterZone is a fixed SQL fragment from countries.ts, no request data
    return { bookings: (await this.db.pool.query(`SELECT e.workplace,e.id,e.starts_at AS start,e.ends_at AS end,e.services,e.discount_minor::int AS "discountMinor",e.discount_source AS "discountSource",e.discount_label AS "discountLabel",e.status,e.customer_note AS note,
      p.slug,m.profile->>'firstName' AS "masterName",${masterZone} AS timezone
      FROM calendar_events e JOIN masters m ON m.id=e.master_id JOIN booking_pages p ON p.master_id=e.master_id
      WHERE e.booked_by_customer_id=$1 AND NOT EXISTS (
        SELECT 1 FROM clients blocked JOIN customers customer ON customer.phone=blocked.phone
        WHERE blocked.master_id=e.master_id AND blocked.blocked=true AND customer.id=$1
      ) ORDER BY e.starts_at DESC,e.id`, [customerId])).rows };
  }
  async booking(customerId: string, id: string) {
    z.string().uuid().parse(id);
    const owner = (await this.db.pool.query('SELECT e.master_id,c.phone FROM calendar_events e JOIN customers c ON c.id=e.booked_by_customer_id WHERE e.id=$1 AND c.id=$2', [id, customerId])).rows[0];
    if (owner) await this.assertAllowed(owner.master_id, owner.phone);
    // nosemgrep: masterapp-sql-interpolated-identifier -- masterZone is a fixed SQL fragment from countries.ts, no request data
    const row = (await this.db.pool.query(`SELECT e.workplace,e.id,e.starts_at AS start,e.ends_at AS end,e.services,e.discount_minor::int AS "discountMinor",e.discount_source AS "discountSource",e.discount_label AS "discountLabel",e.status,e.customer_note AS note,
      p.slug,concat_ws(' ',m.profile->>'firstName',m.profile->>'lastName') AS "masterName",${masterZone} AS timezone,
      m.profile->>'city' AS city,m.profile->>'address' AS address,m.profile->>'apartment' AS apartment,
      m.profile->>'floor' AS floor,m.profile->>'entrance' AS entrance,m.profile->>'additionalInfo' AS "additionalInfo"
      FROM calendar_events e JOIN masters m ON m.id=e.master_id JOIN booking_pages p ON p.master_id=e.master_id
      WHERE e.id=$1 AND e.booked_by_customer_id=$2 AND NOT EXISTS (
        SELECT 1 FROM clients blocked JOIN customers customer ON customer.phone=blocked.phone
        WHERE blocked.master_id=e.master_id AND blocked.blocked=true AND customer.id=$2
      )`, [id, customerId])).rows[0];
    if (!row) throw new NotFoundException('Запись не найдена.');
    return { ...row, ...(row.workplace ?? {}) , id: row.id };
  }
  async cancel(customerId: string, id: string) {
    z.string().uuid().parse(id);
    const masterId = await this.db.transaction(async client => {
      const event = (await client.query('SELECT master_id FROM calendar_events WHERE id=$1 AND booked_by_customer_id=$2', [id, customerId])).rows[0];
      if (!event) throw new NotFoundException('Запись не найдена.');
      await client.query('SELECT id FROM masters WHERE id=$1 FOR UPDATE', [event.master_id]);
      const row = (await client.query('SELECT status,starts_at FROM calendar_events WHERE master_id=$1 AND id=$2 AND booked_by_customer_id=$3', [event.master_id, id, customerId])).rows[0];
      if (row.status === 'cancelled') return event.master_id as string;
      if (new Date(row.starts_at).getTime() <= Date.now()) throw new ConflictException('Для отмены начавшегося визита свяжитесь с мастером.');
      const kind = row.status === 'pending' ? 'request_cancelled' : row.status === 'scheduled' ? 'booking_cancelled' : null;
      await client.query("UPDATE calendar_events SET status='cancelled' WHERE master_id=$1 AND id=$2", [event.master_id, id]);
      await client.query('DELETE FROM calendar_events WHERE master_id=$1 AND parent_id=$2', [event.master_id, id]); // The master's break after it too.
      if (kind) await this.notifications.record(client, event.master_id, id, kind);
      return event.master_id as string;
    });
    this.push.dispatch(masterId);
    return { ok: true };
  }
}
