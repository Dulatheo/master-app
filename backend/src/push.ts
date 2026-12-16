import { Inject, Injectable, OnModuleDestroy } from '@nestjs/common';
import { DateTime } from 'luxon';
import { z } from 'zod';
import { countries, defaultCountry, masterTimezoneSql } from './countries';
import { Database } from './database';
import { legacyNotificationKinds, NotificationKind } from './notifications';
import { ApnsEnvironment, PushDevice, PushMessage, PushTransport } from './push-delivery';

/**
 * Push notifications to the master's devices for the client's actions in the inbox
 * (`notifications.ts`): a new booking (request), the two kinds of cancellation, and a client's
 * confirmation from the WhatsApp reminder. Confirmations go only to installs that registered with
 * `confirmations: true`: older app versions do not know them.
 *
 * A notification is pushed once, after the transaction that recorded it has committed: the
 * caller runs `dispatch(masterId)`, which claims the master's unpushed notifications
 * (`push_claimed_at`) and sends them in the background. The client's request never waits for
 * Apple or Google, and a failed delivery is not retried.
 */
export const PUSH_TRANSPORTS = 'PUSH_TRANSPORTS';

/** A notification older than this when it is claimed is not pushed: it would arrive out of context. */
const staleAfterMinutes = 10;

/**
 * APNs and FCM refuse a payload over 4 KB, and iOS carries the text twice (loc-args and the named
 * keys). A visit may have 20 services of 200 characters, so the texts are cut; the app reads the
 * full visit with `GET /v1/bookings/:id`.
 */
const maxTextLength = 100;
const shorten = (text: string) => {
  const characters = [...text.trim()];
  return characters.length > maxTextLength ? characters.slice(0, maxTextLength - 1).join('').trimEnd() + '…' : characters.join('');
};

const deviceSchema = z.discriminatedUnion('platform', [
  // An APNs device token is hex (32 bytes today; Apple says the length may grow).
  z.object({ platform: z.literal('ios'), token: z.string().regex(/^[0-9a-fA-F]{64,200}$/), apnsEnvironment: z.enum(['sandbox', 'production']),
    confirmations: z.boolean().optional() }).strict(),
  z.object({ platform: z.literal('android'), token: z.string().min(32).max(4096).regex(/^[A-Za-z0-9_:-]+$/), confirmations: z.boolean().optional() }).strict(),
]);

/** `confirmations` is optional: app versions without that switch save the other two and keep it. */
export const pushSettingsSchema = z.object({ bookingRequests: z.boolean(), cancellations: z.boolean(), confirmations: z.boolean().optional() }).strict();
export type PushSettings = { bookingRequests: boolean; cancellations: boolean; confirmations: boolean };
/** The master's time zone (SQL over `m` masters): the profile's, else the country's default. */
const masterZone = masterTimezoneSql('m');

type Device = PushDevice & { confirmations: boolean };

/**
 * `kind` is the message `type` and the tap target in the apps: `booking_request` opens the
 * home screen, the others open the visit `eventId`.
 */
export type PushNotification = {
  id: string; kind: NotificationKind; eventId: string; status: string;
  startsAt: Date; clientName: string | null; serviceName: string | null; timezone: string | null;
};

/**
 * The message for both platforms. The text is not built here: the apps show it in the master's
 * language from `localization/strings.json` by the keys below (iOS through `loc-key`, Android
 * from `titleKey`/`bodyKey` in the data). The body has three arguments, always in this order:
 * `serviceName` (several services joined by " + "), `clientName`, `eventDateTime` ("dd.MM HH:mm"
 * in the master's time zone). iOS gets them as `loc-args` and also by name, Android by name.
 */
export function pushMessage(notification: PushNotification, unreadCount: number): PushMessage {
  const zone = notification.timezone || countries[defaultCountry].defaultTimezone;
  const start = DateTime.fromJSDate(notification.startsAt).setZone(zone);
  const titleKey = notification.kind === 'booking_cancelled' ? 'push.bookingCancelled.title'
    : notification.kind === 'request_cancelled' ? 'push.requestCancelled.title'
    : notification.kind === 'booking_confirmed' ? 'push.bookingConfirmed.title'
    // A page with auto-confirm books straight away: that is a new visit, not a request to confirm.
    : notification.status === 'pending' ? 'push.bookingRequest.title' : 'push.newBooking.title';
  const bodyKey = 'push.body';
  const args = { serviceName: shorten(notification.serviceName ?? ''), clientName: shorten(notification.clientName ?? ''), eventDateTime: start.toFormat('dd.MM HH:mm') };
  const custom = { type: notification.kind, notificationId: notification.id, eventId: notification.eventId, start: start.toISO()!, timezone: zone, ...args };
  return {
    collapseId: notification.id,
    apns: {
      aps: {
        alert: { 'title-loc-key': titleKey, 'loc-key': bodyKey, 'loc-args': [args.serviceName, args.clientName, args.eventDateTime] },
        badge: unreadCount,
        sound: 'default',
        'thread-id': notification.kind === 'booking_request' ? 'requests' : notification.kind === 'booking_confirmed' ? 'confirmations' : 'cancellations',
      },
      ...custom,
    },
    data: { ...custom, titleKey, bodyKey, unreadCount: String(unreadCount) },
  };
}

@Injectable()
export class PushService implements OnModuleDestroy {
  private readonly running = new Set<Promise<void>>();

  constructor(private readonly db: Database, @Inject(PUSH_TRANSPORTS) private readonly transports: PushTransport[]) {}

  /** Registers this app install for the signed-in session. A token seen before moves to this master and session. */
  async registerDevice(masterId: string, sessionHash: string, body: unknown) {
    const input = deviceSchema.parse(body);
    const token = input.platform === 'ios' ? input.token.toLowerCase() : input.token;
    const environment = input.platform === 'ios' ? input.apnsEnvironment : null;
    await this.db.transaction(async client => {
      // Registrations of one session run one at a time (a launch and a token refresh may race),
      // so the delete below sees the other's row. The unique index on session_hash backs this up.
      await client.query('SELECT 1 FROM sessions WHERE master_id=$1 AND token_hash=$2 FOR UPDATE', [masterId, sessionHash]);
      // One device per session: a refreshed token replaces the old one.
      await client.query('DELETE FROM push_devices WHERE master_id=$1 AND session_hash=$2 AND NOT (platform=$3 AND token=$4)', [masterId, sessionHash, input.platform, token]);
      await client.query(`INSERT INTO push_devices(platform,token,master_id,session_hash,apns_environment,confirmations) VALUES($1,$2,$3,$4,$5,$6)
        ON CONFLICT (platform,token) DO UPDATE SET master_id=EXCLUDED.master_id, session_hash=EXCLUDED.session_hash,
          apns_environment=EXCLUDED.apns_environment, confirmations=EXCLUDED.confirmations, updated_at=now()`,
        [input.platform, token, masterId, sessionHash, environment, input.confirmations ?? false]);
    });
    return { ok: true };
  }

  /** Stops pushes to this install (the master turned notifications off in the system settings). Signing out does this too. */
  async removeDevice(masterId: string, sessionHash: string) {
    await this.db.pool.query('DELETE FROM push_devices WHERE master_id=$1 AND session_hash=$2', [masterId, sessionHash]);
    return { ok: true };
  }

  async settings(masterId: string): Promise<PushSettings> {
    const row = (await this.db.pool.query('SELECT booking_requests AS "bookingRequests", cancellations, confirmations FROM push_settings WHERE master_id=$1', [masterId])).rows[0];
    return row ?? { bookingRequests: true, cancellations: true, confirmations: true };
  }

  async saveSettings(masterId: string, body: unknown): Promise<PushSettings> {
    const input = pushSettingsSchema.parse(body);
    await this.db.pool.query(`INSERT INTO push_settings(master_id,booking_requests,cancellations,confirmations) VALUES($1,$2,$3,coalesce($4,true))
      ON CONFLICT (master_id) DO UPDATE SET booking_requests=EXCLUDED.booking_requests, cancellations=EXCLUDED.cancellations,
        confirmations=coalesce($4,push_settings.confirmations), updated_at=now()`,
      [masterId, input.bookingRequests, input.cancellations, input.confirmations ?? null]);
    return this.settings(masterId);
  }

  /** Pushes the master's new notifications in the background. Call it after the transaction that recorded them. */
  dispatch(masterId: string) {
    const work = this.deliver(masterId).catch(() => console.warn('Push dispatch failed'));
    this.running.add(work);
    void work.finally(() => this.running.delete(work));
  }

  /** Resolves when every dispatch started so far has finished (tests, shutdown). */
  async settled() { while (this.running.size) await Promise.all([...this.running]); }

  async onModuleDestroy() {
    await this.settled();
    for (const transport of this.transports) transport.close?.();
  }

  private async deliver(masterId: string) {
    // nosemgrep: masterapp-sql-interpolated-identifier -- masterZone is a fixed SQL fragment from countries.ts, no request data
    const claimed = (await this.db.pool.query(`WITH claimed AS (
        UPDATE notifications SET push_claimed_at=now() WHERE master_id=$1 AND push_claimed_at IS NULL RETURNING id, event_id, kind, created_at)
      SELECT c.id, c.kind, c.event_id AS "eventId", e.status, e.starts_at AS "startsAt", cl.name AS "clientName",
        (SELECT string_agg(s.value->>'name', ' + ' ORDER BY s.ordinality) FROM jsonb_array_elements(e.services) WITH ORDINALITY s) AS "serviceName",
        ${masterZone} AS timezone, c.created_at > now() - make_interval(mins => $2) AS fresh
      FROM claimed c
      JOIN calendar_events e ON e.master_id=$1 AND e.id=c.event_id
      LEFT JOIN clients cl ON cl.master_id=$1 AND cl.id=e.client_id
      JOIN masters m ON m.id=$1
      ORDER BY c.created_at, c.id`, [masterId, staleAfterMinutes])).rows as Array<PushNotification & { fresh: boolean }>;
    if (!claimed.length || !this.transports.length) return;
    const settings = await this.settings(masterId);
    const wanted = claimed.filter(n => n.fresh && (n.kind === 'booking_request' ? settings.bookingRequests
      : n.kind === 'booking_confirmed' ? settings.confirmations : settings.cancellations));
    if (!wanted.length) return;
    // Only installs whose session is still valid: an expired session is signed out on that phone.
    const devices = (await this.db.pool.query(`SELECT d.platform, d.token, d.apns_environment AS "apnsEnvironment", d.confirmations
      FROM push_devices d JOIN sessions s ON s.token_hash=d.session_hash AND s.master_id=d.master_id
      WHERE d.master_id=$1 AND s.expires_at > now()`, [masterId])).rows as Device[];
    if (!devices.length) return;
    // The badge counts what the app on that install shows (NotificationsService.unreadCount).
    const unread = (await this.db.pool.query(`SELECT count(*) AS "all", count(*) FILTER (WHERE kind = ANY($2::text[])) AS legacy
      FROM notifications WHERE master_id=$1 AND read_at IS NULL`, [masterId, legacyNotificationKinds])).rows[0] as { all: string; legacy: string };
    for (const notification of wanted) {
      const targets = notification.kind === 'booking_confirmed' ? devices.filter(device => device.confirmations) : devices;
      const messages = { all: pushMessage(notification, Number(unread.all)), legacy: pushMessage(notification, Number(unread.legacy)) };
      await Promise.all(targets.map(device => this.send(masterId, device, device.confirmations ? messages.all : messages.legacy)));
    }
  }

  private async send(masterId: string, device: Device, message: PushMessage) {
    const transport = this.transports.find(t => t.platforms.includes(device.platform));
    if (!transport || !device.token) return;
    const result = await transport.send(device, message).catch(() => ({ outcome: 'failed' as const, environment: undefined }));
    if (result.outcome === 'invalid') {
      await this.db.pool.query('DELETE FROM push_devices WHERE master_id=$1 AND platform=$2 AND token=$3', [masterId, device.platform, device.token]);
      device.token = ''; // Later messages of this dispatch skip it.
    } else if (result.environment) {
      await this.db.pool.query('UPDATE push_devices SET apns_environment=$4, updated_at=now() WHERE master_id=$1 AND platform=$2 AND token=$3',
        [masterId, device.platform, device.token, result.environment satisfies ApnsEnvironment]);
      device.apnsEnvironment = result.environment;
    }
  }
}
