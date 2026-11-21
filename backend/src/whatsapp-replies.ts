import { Inject, Injectable } from '@nestjs/common';
import { DateTime } from 'luxon';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { Pool, PoolClient } from 'pg';
import { z } from 'zod';
import { reminderButtons, reminderConfiguration, WhatsAppReminderConfig } from './client-reminders';
import { Database } from './database';
import { NotificationsService } from './notifications';
import { PushService } from './push';
import type { WebhookChange } from './whatsapp-webhook';

/**
 * What the API does with the messages clients send to the company's WhatsApp number.
 *
 * - A tap on "Confirm" in a reminder records that the client is coming to that visit; the master
 *   gets a `booking_confirmed` notification and push (only apps that know the kind show it).
 * - A tap on "Cancel" cancels the visit at once, as a cancellation on the web page does: the slot
 *   is freed, the master's break after it is removed, the master gets the notification and push.
 * - Anything else gets an automatic answer that nobody reads this number, at most once in
 *   `autoReplyEvery` per number.
 *
 * A button's payload carries the reminder's random token (`client_reminders.button_token`); the
 * tap must also come from the number the reminder went to, and the visit is checked again under
 * the master's lock before anything changes. Every answer is a plain text message inside the
 * 24-hour window the client's own message opened, which Meta does not charge for. Answers are in
 * the reminder template's language (`localization/strings.json`, `whatsapp.reply.*`).
 * Phone numbers and message texts are never logged.
 */

export const WHATSAPP_TEXT_SENDER = Symbol('WHATSAPP_TEXT_SENDER');

export interface TextSender {
  /** The reminder template's language code ("ru", "kk", "en", or with a region such as "ru_RU"). */
  readonly language: string;
  /** Sends a plain text message; false when WhatsApp did not take it. */
  sendText(phone: string, text: string): Promise<boolean>;
}

export class WhatsAppTextSender implements TextSender {
  constructor(private readonly config: WhatsAppReminderConfig) {}
  get language() { return this.config.language; }

  async sendText(phone: string, text: string) {
    try {
      const response = await fetch(`https://graph.facebook.com/${this.config.graphVersion}/${this.config.phoneNumberId}/messages`, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10_000),
        headers: { Authorization: `Bearer ${this.config.accessToken}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ messaging_product: 'whatsapp', recipient_type: 'individual', to: phone, type: 'text', text: { body: text } }),
      });
      if (response.ok) return true;
      // Only Meta's numeric code: the body may echo the recipient.
      const body = await response.json().catch(() => ({})) as { error?: { code?: unknown } };
      const reason = typeof body.error?.code === 'number' ? String(body.error.code) : `http_${response.status}`;
      console.warn(`whatsapp replies: WhatsApp did not accept an answer (error ${reason}).`);
    } catch {
      console.warn('whatsapp replies: WhatsApp did not accept an answer (error network).');
    }
    return false;
  }
}

/** Answers go out from the number and with the token the reminders use: none while reminders are off. */
export function textSenderFromEnv(): TextSender | null {
  const config = reminderConfiguration();
  return config ? new WhatsAppTextSender(config) : null;
}

/** How often one number gets the automatic "nobody reads this number" answer. */
export const autoReplyEvery = { hours: 6 } as const;

/** The answers: `whatsapp.reply.<key>` in localization/strings.json. `%1$@` is the visit's date, `%2$@` its time. */
export const replyKeys = ['confirmed', 'cancelled', 'alreadyCancelled', 'changed', 'started', 'notFound', 'automatic', 'contactUnavailable'] as const;
export type ReplyKey = (typeof replyKeys)[number];
const replyLanguages = ['ru', 'kk', 'en'] as const;
type ReplyLanguage = (typeof replyLanguages)[number];
type Visit = { starts_at: Date; timezone: string | null };

/** The repository's copy source; the image has it at /app/localization (deploy/Dockerfile). */
const stringsPath = resolve(__dirname, '../../../localization/strings.json');
let replies: Record<ReplyKey, Record<ReplyLanguage, string>> | null = null;

/** Every answer in every language, read once. A missing one throws, so startup stops instead of a client getting nothing. */
export function replyTexts() {
  if (replies) return replies;
  const strings = JSON.parse(readFileSync(stringsPath, 'utf8')) as Record<string, Partial<Record<ReplyLanguage, unknown>>>;
  const read = (key: ReplyKey) => Object.fromEntries(replyLanguages.map(language => {
    const text = strings[`whatsapp.reply.${key}`]?.[language];
    if (typeof text !== 'string' || !text.trim()) throw new Error(`localization/strings.json has no whatsapp.reply.${key} in ${language}.`);
    return [language, text];
  })) as Record<ReplyLanguage, string>;
  return replies = Object.fromEntries(replyKeys.map(key => [key, read(key)])) as Record<ReplyKey, Record<ReplyLanguage, string>>;
}

/** "ru_RU" → "ru"; a language without the answers gets Russian. */
export function replyLanguage(code: string): ReplyLanguage {
  const base = code.split('_')[0]!.toLowerCase();
  return (replyLanguages as readonly string[]).includes(base) ? base as ReplyLanguage : 'ru';
}

/** One answer in [language], with the visit's date and time in the master's time zone. */
export function replyText(language: string, key: ReplyKey, visit?: Visit) {
  const lang = replyLanguage(language);
  const text = replyTexts()[key][lang];
  if (!visit) return text;
  const start = DateTime.fromJSDate(visit.starts_at).setZone(visit.timezone || 'Asia/Almaty').setLocale(lang);
  return text.replace('%1$@', start.toFormat('d MMMM')).replace('%2$@', start.toFormat('HH:mm'));
}

type Answer = { key: ReplyKey; visit?: Visit };

// One message of a `messages` change. Only what is used is checked; the rest is ignored.
const messageSchema = z.object({
  from: z.string().regex(/^\d{6,15}$/),
  id: z.string().min(1).max(256),
  type: z.string().max(40),
  button: z.object({ payload: z.string().max(256) }).optional(),
});
const messagesValue = z.object({ messages: z.array(z.unknown()).max(1000).optional() });
const tapPayload = new RegExp(`^(${reminderButtons.join('|')}):([a-f0-9]{32})$`);
/** Not something a person wrote: no automatic answer. */
const silentTypes = new Set(['reaction', 'system', 'unsupported', 'request_welcome', 'errors']);

type Tapped = {
  master_id: string; event_id: string; reminded_start: Date; starts_at: Date; status: string;
  client_reply: string | null; phone: string; timezone: string | null;
};

const digits = (phone: string) => phone.replace(/\D/g, '');

@Injectable()
export class WhatsAppRepliesService {
  /** Message ids already answered: Meta may deliver an update more than once. */
  private readonly answered = new Map<string, number>();
  /** Number → when it last got the automatic answer. Per instance, which is enough for a courtesy note. */
  private readonly autoReplied = new Map<string, number>();

  constructor(
    private readonly db: Database,
    private readonly notifications: NotificationsService,
    private readonly push: PushService,
    @Inject(WHATSAPP_TEXT_SENDER) private readonly sender: TextSender | null,
  ) {
    replyTexts(); // A missing answer stops startup.
  }

  /** Handles a webhook update's changes. Answers are sent in the background. */
  async handle(changes: WebhookChange[], now = new Date()) {
    for (const change of changes) {
      if (change.field !== 'messages') continue;
      const value = messagesValue.safeParse(change.value);
      if (!value.success) continue;
      for (const raw of value.data.messages ?? []) {
        const message = messageSchema.safeParse(raw);
        if (!message.success || this.answered.has(message.data.id)) continue;
        const answer = await this.answer(message.data, now);
        this.remember(this.answered, message.data.id, now);
        if (answer && this.sender) void this.sender.sendText(message.data.from, replyText(this.sender.language, answer.key, answer.visit));
      }
    }
  }

  private async answer(message: z.infer<typeof messageSchema>, now: Date): Promise<Answer | null> {
    const tap = message.type === 'button' ? tapPayload.exec(message.button?.payload ?? '') : null;
    if (tap) return tap[1] === 'confirm' ? this.confirm(tap[2]!, message.from, now) : this.cancel(tap[2]!, message.from, now);
    if (message.type === 'button') return { key: 'notFound' }; // A button of another template, or an old token format.
    if (silentTypes.has(message.type)) return null;
    const last = this.autoReplied.get(message.from);
    if (last !== undefined && now.getTime() - last < DateTime.fromMillis(0).plus(autoReplyEvery).toMillis()) return null;
    this.remember(this.autoReplied, message.from, now);
    return { key: 'automatic' };
  }

  /** The reminder the token names, its visit as it is now, and the number the reminder went to. */
  private async tapped(token: string, from: string, lock = false, client: Pool | PoolClient = this.db.pool) {
    const row = (await client.query<Tapped>(`SELECT r.master_id, r.event_id, r.starts_at AS reminded_start, r.client_reply,
        e.starts_at, e.status, COALESCE(cu.phone, cl.phone) AS phone, m.profile->>'timezone' AS timezone
      FROM client_reminders r
      JOIN calendar_events e ON e.master_id=r.master_id AND e.id=r.event_id
      JOIN clients cl ON cl.master_id=e.master_id AND cl.id=e.client_id
      LEFT JOIN customers cu ON cu.id=e.booked_by_customer_id
      JOIN masters m ON m.id=r.master_id
      WHERE r.button_token=$1 AND r.status='sent' AND e.kind='booking'${lock ? ' FOR UPDATE OF e' : ''}`, [token])).rows[0];
    // A token from someone else's chat (forwarded, or the client's number changed) does nothing.
    return row && digits(row.phone) === from ? row : null;
  }

  /** The answer when the visit cannot take the tap any more, or null when it can. */
  private refusal(row: Tapped | null, now: Date): Answer | null {
    if (!row) return { key: 'notFound' };
    if (row.status === 'cancelled') return { key: 'alreadyCancelled' };
    if (row.starts_at.getTime() !== row.reminded_start.getTime()) return { key: 'changed' };
    if (row.status !== 'scheduled' || row.starts_at.getTime() <= now.getTime()) return { key: 'started' };
    return null;
  }

  /**
   * Runs [change] with the visit checked again under the master's lock (the lock every other way to
   * book, move and cancel takes first) and its row locked, so a move or cancellation by the master
   * cannot slip in between the check and the change. Returns the refusal, or null after [change].
   */
  private async whileValid(token: string, from: string, now: Date, change: (client: PoolClient, row: Tapped) => Promise<void>) {
    const found = await this.tapped(token, from);
    if (!found) return { refusal: { key: 'notFound' } as Answer, row: null };
    return this.db.transaction(async client => {
      await client.query('SELECT id FROM masters WHERE id=$1 FOR UPDATE', [found.master_id]);
      const row = await this.tapped(token, from, true, client);
      const refusal = this.refusal(row, now);
      if (!refusal) await change(client, row!);
      return { refusal, row };
    });
  }

  private async confirm(token: string, from: string, now: Date): Promise<Answer> {
    let recorded = false;
    const { refusal, row } = await this.whileValid(token, from, now, async (client, row) => {
      const updated = await client.query(`UPDATE client_reminders SET client_reply='confirmed', client_replied_at=now()
        WHERE master_id=$1 AND event_id=$2 AND starts_at=$3 AND client_reply IS DISTINCT FROM 'confirmed'`, [row.master_id, row.event_id, row.reminded_start]);
      // The master hears about the first tap only. A 'cancelled' reply here is stale: the visit passed the check above, so the
      // master restored it after the client cancelled, and the new answer replaces the old one.
      recorded = Boolean(updated.rowCount);
      if (recorded) await this.notifications.record(client, row.master_id, row.event_id, 'booking_confirmed');
    });
    if (refusal) return refusal;
    if (recorded) this.push.dispatch(row!.master_id);
    return { key: 'confirmed', visit: row! };
  }

  private async cancel(token: string, from: string, now: Date): Promise<Answer> {
    const { refusal, row } = await this.whileValid(token, from, now, async (client, row) => {
      await client.query("UPDATE calendar_events SET status='cancelled' WHERE master_id=$1 AND id=$2", [row.master_id, row.event_id]);
      await client.query('DELETE FROM calendar_events WHERE master_id=$1 AND parent_id=$2', [row.master_id, row.event_id]); // The master's break after it too.
      await client.query(`UPDATE client_reminders SET client_reply='cancelled', client_replied_at=now()
        WHERE master_id=$1 AND event_id=$2 AND starts_at=$3`, [row.master_id, row.event_id, row.reminded_start]);
      await this.notifications.record(client, row.master_id, row.event_id, 'booking_cancelled');
    });
    if (refusal) return refusal;
    this.push.dispatch(row!.master_id);
    return { key: 'cancelled', visit: row! };
  }

  /** Keeps a bounded map: entries older than a day go first. */
  private remember(map: Map<string, number>, key: string, now: Date) {
    if (map.size >= 10_000) {
      for (const [old, at] of map) if (now.getTime() - at > 86_400_000) map.delete(old);
      if (map.size >= 10_000) map.clear();
    }
    map.set(key, now.getTime());
  }
}
