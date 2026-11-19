import { Inject, Injectable } from '@nestjs/common';
import { DateTime } from 'luxon';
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
 * tap must also come from the number the reminder went to. Every answer is a plain text message
 * inside the 24-hour window the client's own message opened, which Meta does not charge for.
 * Phone numbers and message texts are never logged.
 */

export const WHATSAPP_TEXT_SENDER = Symbol('WHATSAPP_TEXT_SENDER');

export interface TextSender {
  /** Sends a plain text message; false when WhatsApp did not take it. */
  sendText(phone: string, text: string): Promise<boolean>;
}

export class WhatsAppTextSender implements TextSender {
  constructor(private readonly config: WhatsAppReminderConfig) {}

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

/**
 * The answers, in Russian like the reminder template. `{date}` and `{time}` are the visit's, in
 * the master's time zone.
 */
export const replyTexts = {
  confirmed: 'Спасибо! Запись подтверждена, мастер ждёт вас {date} в {time}.',
  cancelled: 'Запись на {date} в {time} отменена. Мастер получил уведомление.',
  alreadyCancelled: 'Эта запись уже отменена.',
  changed: 'Время этой записи изменилось. Уточните детали у мастера.',
  started: 'Визит уже начался. По вопросам свяжитесь с мастером.',
  notFound: 'Не удалось найти эту запись. Свяжитесь с мастером напрямую.',
  automatic: 'Это автоматический номер, сообщения здесь не читаются. Чтобы подтвердить или отменить запись, используйте кнопки в напоминании.',
} as const;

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
  ) {}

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
        if (answer && this.sender) void this.sender.sendText(message.data.from, answer);
      }
    }
  }

  private async answer(message: z.infer<typeof messageSchema>, now: Date): Promise<string | null> {
    const tap = message.type === 'button' ? tapPayload.exec(message.button?.payload ?? '') : null;
    if (tap) return tap[1] === 'confirm' ? this.confirm(tap[2]!, message.from, now) : this.cancel(tap[2]!, message.from, now);
    if (message.type === 'button') return replyTexts.notFound; // A button of another template, or an old token format.
    if (silentTypes.has(message.type)) return null;
    const last = this.autoReplied.get(message.from);
    if (last !== undefined && now.getTime() - last < DateTime.fromMillis(0).plus(autoReplyEvery).toMillis()) return null;
    this.remember(this.autoReplied, message.from, now);
    return replyTexts.automatic;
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
  private refusal(row: Tapped | null, now: Date) {
    if (!row) return replyTexts.notFound;
    if (row.status === 'cancelled') return replyTexts.alreadyCancelled;
    if (row.starts_at.getTime() !== row.reminded_start.getTime()) return replyTexts.changed;
    if (row.status !== 'scheduled' || row.starts_at.getTime() <= now.getTime()) return replyTexts.started;
    return null;
  }

  private async confirm(token: string, from: string, now: Date) {
    const row = await this.tapped(token, from);
    const refusal = this.refusal(row, now);
    if (refusal) return refusal;
    const recorded = await this.db.transaction(async client => {
      const updated = await client.query(`UPDATE client_reminders SET client_reply='confirmed', client_replied_at=now()
        WHERE master_id=$1 AND event_id=$2 AND starts_at=$3 AND client_reply IS NULL`, [row!.master_id, row!.event_id, row!.reminded_start]);
      // The master hears about the first tap only.
      if (updated.rowCount) await this.notifications.record(client, row!.master_id, row!.event_id, 'booking_confirmed');
      return Boolean(updated.rowCount);
    });
    if (recorded) this.push.dispatch(row!.master_id);
    return visitText(replyTexts.confirmed, row!);
  }

  private async cancel(token: string, from: string, now: Date) {
    const found = await this.tapped(token, from);
    if (!found) return replyTexts.notFound;
    let row: Tapped | null = null;
    const refusal = await this.db.transaction(async client => {
      // The same lock as the other ways to book and cancel: the master's row first.
      await client.query('SELECT id FROM masters WHERE id=$1 FOR UPDATE', [found.master_id]);
      row = await this.tapped(token, from, true, client);
      const refused = this.refusal(row, now);
      if (refused) return refused;
      await client.query("UPDATE calendar_events SET status='cancelled' WHERE master_id=$1 AND id=$2", [found.master_id, found.event_id]);
      await client.query('DELETE FROM calendar_events WHERE master_id=$1 AND parent_id=$2', [found.master_id, found.event_id]); // The master's break after it too.
      await client.query(`UPDATE client_reminders SET client_reply='cancelled', client_replied_at=now()
        WHERE master_id=$1 AND event_id=$2 AND starts_at=$3`, [found.master_id, found.event_id, row!.reminded_start]);
      await this.notifications.record(client, found.master_id, found.event_id, 'booking_cancelled');
      return null;
    });
    if (refusal) return refusal;
    this.push.dispatch(found.master_id);
    return visitText(replyTexts.cancelled, row!);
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

function visitText(text: string, row: Pick<Tapped, 'starts_at' | 'timezone'>) {
  const start = DateTime.fromJSDate(row.starts_at).setZone(row.timezone || 'Asia/Almaty').setLocale('ru');
  return text.replace('{date}', start.toFormat('d MMMM')).replace('{time}', start.toFormat('HH:mm'));
}
