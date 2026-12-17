import { Inject, Injectable, OnModuleDestroy } from '@nestjs/common';
import { DateTime } from 'luxon';
import type { Pool, PoolClient } from 'pg';
import { Database } from './database';
import { countries, defaultCountry, masterTimezoneSql } from './countries';
import { longestLead, remindAtSql } from './reminder-settings';

/**
 * WhatsApp reminders to a master's clients before a confirmed visit, at the time the master chose
 * for it (`reminder-settings.ts`: by default two hours before).
 *
 * A visit is reminded when `remind_client` is on: always for visits the client booked on the web
 * page, and when the master turned the switch on for visits the master booked. The job runs every
 * minute inside the API. Each reminder is first claimed by inserting a `client_reminders` row
 * (committed), then sent, then marked sent or failed. The row's key (master, visit, start) makes
 * a second claim a no-op, so restarts and several API instances never send twice; a crash between
 * the claim and the send loses that one reminder rather than risking a duplicate.
 *
 * Visits of one client card that follow each other (each starts when the previous one, with the
 * master's break after it, is over, or within `chainGap`) are a chain and get one reminder: the
 * first visit's, at its time. The other visits get a `covered` row and no message; they do not count
 * against the limits. The buttons of the reminder act on every visit of the chain (`whatsapp-replies.ts`).
 * A visit moved inside its chain stays covered by the reminder (`reconcile`); one moved out of it,
 * or a visit added after the reminder went out, is reminded on its own.
 *
 * A visit booked on the web page is reminded at the client's verified number (`customers.phone`),
 * never at the client card's number: the master can edit the card without any check.
 *
 * Automatic reminders are Premium: visits of a master on Free are not claimed, so they get none.
 *
 * Phone numbers, names and Meta response bodies are never logged.
 */

export const REMINDER_SENDER = Symbol('REMINDER_SENDER');

/** A visit closer than this when the job gets to it is not reminded any more (the API was down). */
const latestBeforeStart = { minutes: 30 } as const;
/** Visits are one chain when the next starts at most this long after the previous is over (the grid step of a booking). */
export const chainGap = { minutes: 15 } as const;
const batchSize = 50;
/**
 * Limits on reminders, for every visit: booked by the master or on the web page. The master types
 * the client's number and name, and every reminder is paid for and sent from the company's number,
 * so without them a master could spam strangers at the company's cost. A reminder over any limit
 * is not sent, then or later.
 */
/** Per master in any 24 hours. */
export const dailyMasterLimit = 40;
/** Per client card of a master in any 24 hours. */
export const dailyClientLimit = 5;
/** Per master in a calendar month of the master's own time zone (`limitMonthStartSql`). */
export const monthlyMasterLimit = 150;
/**
 * SQL for the start of this calendar month in the time zone [zone] (an SQL expression from code): the
 * reminder job and the count the master sees (`subscriptions.ts`) both use it, with the master's zone.
 */
export const limitMonthStartSql = (zone: string) => `date_trunc('month', now() AT TIME ZONE ${zone}) AT TIME ZONE ${zone}`;
const intervalMs = 60_000;

/** Body parameters of the approved template, in order: {{1}} … {{5}}. */
export type ReminderParams = { clientName: string; masterName: string; date: string; time: string; address: string };
export type SendResult = { outcome: 'sent'; messageId: string | null } | { outcome: 'failed'; errorCode: string };

export interface ReminderSender {
  readonly language: string;
  /**
   * `buttonToken` names this reminder in the payloads of the "Confirm" and "Cancel" buttons;
   * `contactCode`, when the master turned on "Write to the master", goes into the link button.
   */
  send(phone: string, params: ReminderParams, buttonToken: string, contactCode?: string | null): Promise<SendResult>;
}

/**
 * `buttons`: the template has two quick reply buttons, "Confirm" then "Cancel"
 * (docs/deploy-production.md, 1.11); their taps come to the webhook (`whatsapp-replies.ts`).
 * `contactTemplate`: the same template with a third, link button "Write to the master"
 * (`https://jazu.me/c/{{1}}`), used for masters who turned it on (`client-contact.ts`); null: none.
 */
export type WhatsAppReminderConfig = { phoneNumberId: string; accessToken: string; template: string; language: string; graphVersion: string; buttons: boolean;
  contactTemplate: string | null };

/** The quick reply buttons in the template's order, and the payload each tap brings back. */
export const reminderButtons = ['confirm', 'cancel'] as const;
export type ReminderButton = (typeof reminderButtons)[number];
export const buttonPayload = (button: ReminderButton, token: string) => `${button}:${token}`;

/**
 * Reads the reminder settings from env. Reminders are optional: without WHATSAPP_REMINDER_TEMPLATE
 * they are off. A template without the WhatsApp number and token stops startup, and so do buttons
 * without the webhook that receives their taps.
 */
export function reminderConfiguration(env: NodeJS.ProcessEnv = process.env): WhatsAppReminderConfig | null {
  const value = (name: string) => env[name]?.trim() ?? '';
  const template = value('WHATSAPP_REMINDER_TEMPLATE');
  if (!template) return null;
  const required = (name: string, pattern: RegExp, hint: string) => {
    if (!pattern.test(value(name))) throw new Error(`${name} ${hint}`);
    return value(name);
  };
  required('WHATSAPP_REMINDER_TEMPLATE', /^[a-z0-9_]{1,512}$/, 'must be the template name: lowercase letters, digits and _.');
  return {
    template,
    phoneNumberId: required('WHATSAPP_PHONE_NUMBER_ID', /^\d{5,32}$/, 'must be set for WhatsApp reminders (Meta → WhatsApp → API Setup).'),
    accessToken: required('WHATSAPP_ACCESS_TOKEN', /^[A-Za-z0-9_-]{20,1024}$/, 'must be set for WhatsApp reminders.'),
    language: value('WHATSAPP_REMINDER_TEMPLATE_LANGUAGE') ? required('WHATSAPP_REMINDER_TEMPLATE_LANGUAGE', /^[a-z]{2,3}(_[A-Z]{2})?$/, 'must be a template language code such as ru.') : 'ru',
    graphVersion: value('WHATSAPP_GRAPH_VERSION') ? required('WHATSAPP_GRAPH_VERSION', /^v\d{1,3}\.\d$/, 'must look like v23.0.') : 'v23.0',
    buttons: reminderButtonsEnabled(env),
    contactTemplate: contactTemplate(env),
  };
}

function reminderButtonsEnabled(env: NodeJS.ProcessEnv) {
  const value = env.WHATSAPP_REMINDER_BUTTONS?.trim() ?? '';
  if (!['', 'true', 'false'].includes(value)) throw new Error('WHATSAPP_REMINDER_BUTTONS must be true or false.');
  if (value === 'true' && !env.WHATSAPP_APP_SECRET?.trim()) {
    throw new Error('WHATSAPP_REMINDER_BUTTONS needs the WhatsApp webhook (WHATSAPP_APP_SECRET), or the taps go nowhere.');
  }
  return value === 'true';
}

function contactTemplate(env: NodeJS.ProcessEnv) {
  const value = env.WHATSAPP_REMINDER_CONTACT_TEMPLATE?.trim() ?? '';
  if (!value) return null;
  if (!/^[a-z0-9_]{1,512}$/.test(value)) throw new Error('WHATSAPP_REMINDER_CONTACT_TEMPLATE must be the template name: lowercase letters, digits and _.');
  if (env.WHATSAPP_REMINDER_BUTTONS?.trim() !== 'true') {
    throw new Error('WHATSAPP_REMINDER_CONTACT_TEMPLATE needs WHATSAPP_REMINDER_BUTTONS=true: it has the same two buttons and a third.');
  }
  return value;
}

// Links and bare domains ("https://…", "www.…", "t.me/…", "pay.kz"). The texts come from the
// master, and the message goes out from the company's number: it must not carry the master's links.
const links = /(?:https?:\/\/|www\.)\S*|\b[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}\b(?:\/\S*)?/gi;

/**
 * Meta refuses template parameters with new lines, tabs or more than four spaces in a row, and
 * empty ones. Links are removed. Text is cut by characters, never inside an emoji.
 */
export function templateText(value: string, fallback = '—', max = 200) {
  const flat = value.replace(links, ' ').replace(/\s+/g, ' ').trim();
  if (!flat) return fallback;
  const chars = [...flat];
  return chars.length <= max ? flat : chars.slice(0, max - 1).join('') + '…';
}

export function reminderMessage(config: Pick<WhatsAppReminderConfig, 'template' | 'language'> & { buttons?: boolean; contactTemplate?: string | null },
  phone: string, params: ReminderParams, buttonToken = '', contactCode: string | null = null) {
  // The link button exists only in the contact template, and only for a master who turned it on.
  const contact = config.buttons && config.contactTemplate && contactCode ? contactCode : null;
  const body = { type: 'body', parameters: [params.clientName, params.masterName, params.date, params.time, params.address].map(text => ({ type: 'text', text })) };
  // Each quick reply button carries this reminder's token; the template must have exactly these buttons.
  const buttons = config.buttons ? reminderButtons.map((button, index) => ({
    type: 'button', sub_type: 'quick_reply', index: String(index), parameters: [{ type: 'payload', payload: buttonPayload(button, buttonToken) }],
  })) : [];
  const link = contact ? [{ type: 'button', sub_type: 'url', index: String(reminderButtons.length), parameters: [{ type: 'text', text: contact }] }] : [];
  return {
    messaging_product: 'whatsapp', recipient_type: 'individual', to: phone.replace(/^\+/, ''), type: 'template',
    template: { name: contact ? config.contactTemplate! : config.template, language: { code: config.language }, components: [body, ...buttons, ...link] },
  };
}

export class WhatsAppReminderSender implements ReminderSender {
  constructor(private readonly config: WhatsAppReminderConfig) {}
  get language() { return this.config.language; }

  async send(phone: string, params: ReminderParams, buttonToken: string, contactCode: string | null = null): Promise<SendResult> {
    let response: Response;
    try {
      response = await fetch(`https://graph.facebook.com/${this.config.graphVersion}/${this.config.phoneNumberId}/messages`, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10_000),
        headers: { Authorization: `Bearer ${this.config.accessToken}`, 'Content-Type': 'application/json' },
        body: JSON.stringify(reminderMessage(this.config, phone, params, buttonToken, contactCode)),
      });
    } catch { return { outcome: 'failed', errorCode: 'network' }; }
    // Keep only Meta's numeric error code and the message id: the body may echo the recipient.
    const body = await response.json().catch(() => ({})) as { messages?: { id?: unknown }[]; error?: { code?: unknown } };
    if (!response.ok) return { outcome: 'failed', errorCode: typeof body.error?.code === 'number' ? String(body.error.code) : `http_${response.status}` };
    const id = body.messages?.[0]?.id;
    return { outcome: 'sent', messageId: typeof id === 'string' && id.length <= 256 ? id : null };
  }
}

export function reminderSenderFromEnv(): ReminderSender | null {
  const config = reminderConfiguration();
  return config ? new WhatsAppReminderSender(config) : null;
}

/**
 * Who gets the reminder (SQL over `e` calendar_events, `cl` clients, `cu` customers): the verified
 * number of the customer who booked on the web page, else the client card's number.
 */
const recipient = 'COALESCE(cu.phone, cl.phone)';
/** The master's time zone (SQL over `tm` masters): the profile's, else the country's default. */
const masterZone = masterTimezoneSql('tm');
/** When a visit's reminder is due (SQL over `e` calendar_events, `rs` reminder_settings, `tm` masters). */
const remindAt = remindAtSql("COALESCE(e.reminder_lead, rs.lead, 'hours2')", masterZone);
/** The start of the master's calendar month (SQL over a CTE row `c` carrying `zone`). */
const monthStart = limitMonthStartSql('c.zone');
/** The master's time zone for the message's date and time (SQL over `m` masters). */
const messageZone = masterTimezoneSql('m');

/**
 * CTEs `upcoming` (Premium masters' visits that want a reminder and are not over yet, up to a day
 * past the reminders' reach so that a chain is seen whole) and `linked`: the same with `component_id`,
 * the running count of gaps in the visits of one master, client card and recipient. Visits with the
 * same component are a chain, whoever was reminded already. [now] and [until] are parameter
 * placeholders. A visit is busy until its end plus the master's break after it.
 */
const chainGapMinutes = chainGap.minutes;
const upcomingSql = (now: string, until: string, master?: string) => `
  upcoming AS (
    SELECT e.master_id, e.id, e.starts_at, e.client_id, e.created_at, ${recipient} AS recipient,
      e.ends_at + make_interval(mins => e.buffer_minutes) AS busy_until, ${remindAt} AS remind_at, ${masterZone} AS zone
    FROM calendar_events e
    JOIN masters tm ON tm.id=e.master_id
    LEFT JOIN reminder_settings rs ON rs.master_id=e.master_id
    JOIN clients cl ON cl.master_id=e.master_id AND cl.id=e.client_id
    LEFT JOIN customers cu ON cu.id=e.booked_by_customer_id
    WHERE e.kind='booking' AND e.status='scheduled' AND e.remind_client
      AND e.ends_at + make_interval(mins => e.buffer_minutes) > ${now} AND e.starts_at <= ${until}::timestamptz + interval '1 day'
      AND ${master ? `e.master_id=${master}` : 'e.master_id IN (SELECT master_id FROM subscriptions WHERE revoked_at IS NULL AND expires_at>now())'}
  ), gapped AS (
    SELECT u.*, max(u.busy_until) OVER (PARTITION BY u.master_id, u.client_id, u.recipient ORDER BY u.starts_at, u.id
      ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS previous_busy_until
    FROM upcoming u
  ), linked AS (
    SELECT g.*, sum(CASE WHEN g.starts_at > g.previous_busy_until + make_interval(mins => ${chainGapMinutes}) THEN 1 ELSE 0 END)
      OVER (PARTITION BY g.master_id, g.client_id, g.recipient ORDER BY g.starts_at, g.id) AS component_id
    FROM gapped g
  )`;

/**
 * Gives a visit moved inside its chain the cover it had. The reminder's group is kept by its
 * first row; a move changes a visit's start, so the visit has no row for the new start and would
 * be reminded again. When the visit has a row under another start in a group that still covers
 * another visit of the same chain (a row for that visit's current start), it gets a `covered`
 * row under the same group. The chain is read whole, in both directions, so the first visit moved
 * behind the others and a covered visit moved to the front are found alike. A chain moved as a
 * whole has no such visit left and is reminded anew, like a single visit that is moved.
 *
 * The job runs it for Premium masters before each claim; a button tap runs it for the one master,
 * under the master's lock, so the tap sees the chain as it is now ([until]: how far ahead visits are
 * read). A tap acts on a reminder that was already sent, so it does not depend on Premium.
 */
export async function reconcileChains(db: Pool | PoolClient, now: Date, until: Date, masterId: string | null = null) {
  const upcoming = upcomingSql('$1', '$2', masterId ? '$3::uuid' : undefined);
  await db.query(`
      WITH ${upcoming}, kept AS (
        SELECT l.master_id, l.id AS event_id, l.client_id, l.recipient, l.component_id,
          CASE WHEN r.status='covered' THEN r.head_event_id ELSE r.event_id END AS group_event_id,
          CASE WHEN r.status='covered' THEN r.head_starts_at ELSE r.starts_at END AS group_starts_at
        FROM linked l
        JOIN client_reminders r ON r.master_id=l.master_id AND r.event_id=l.id AND r.starts_at=l.starts_at
        WHERE r.status<>'skipped'
      ), moved AS (
        SELECT l.master_id, l.id AS event_id, l.starts_at, l.client_id, l.recipient, l.component_id, r.claimed_at,
          CASE WHEN r.status='covered' THEN r.head_event_id ELSE r.event_id END AS group_event_id,
          CASE WHEN r.status='covered' THEN r.head_starts_at ELSE r.starts_at END AS group_starts_at
        FROM linked l
        JOIN client_reminders r ON r.master_id=l.master_id AND r.event_id=l.id AND r.starts_at<>l.starts_at
        WHERE r.status<>'skipped'
          AND NOT EXISTS (SELECT 1 FROM client_reminders c WHERE c.master_id=l.master_id AND c.event_id=l.id AND c.starts_at=l.starts_at)
      )
      INSERT INTO client_reminders(master_id, event_id, starts_at, status, head_event_id, head_starts_at, finished_at)
      SELECT DISTINCT ON (m.master_id, m.event_id, m.starts_at) m.master_id, m.event_id, m.starts_at, 'covered', m.group_event_id, m.group_starts_at, now()
      FROM moved m
      JOIN client_reminders h ON h.master_id=m.master_id AND h.event_id=m.group_event_id AND h.starts_at=m.group_starts_at
        AND h.status NOT IN ('skipped', 'covered')
      JOIN kept k ON k.master_id=m.master_id AND k.client_id=m.client_id AND k.recipient=m.recipient AND k.component_id=m.component_id
        AND k.group_event_id=m.group_event_id AND k.group_starts_at=m.group_starts_at AND k.event_id<>m.event_id
      ORDER BY m.master_id, m.event_id, m.starts_at, m.claimed_at DESC
      ON CONFLICT DO NOTHING`, masterId ? [now, until, masterId] : [now, until]);
}

type Workplace ={ city?: string; address?: string } | null;
type DueReminder = {
  master_id: string; event_id: string; starts_at: Date; button_token: string; contact_code: string | null; phone: string; client_name: string;
  first_name: string | null; last_name: string | null; timezone: string | null;
  workplace: Workplace; city: string | null; address: string | null;
};

export function reminderParams(row: Pick<DueReminder, 'starts_at' | 'client_name' | 'first_name' | 'last_name' | 'timezone' | 'workplace' | 'city' | 'address'>, language: string): ReminderParams {
  const start = DateTime.fromJSDate(row.starts_at).setZone(row.timezone || countries[defaultCountry].defaultTimezone).setLocale(language.split('_')[0]!);
  // The visit's own address (the workplace stored with it), else the profile's.
  const place = row.workplace?.address ? row.workplace : { city: row.city ?? '', address: row.address ?? '' };
  return {
    clientName: templateText(row.client_name),
    masterName: templateText([row.first_name, row.last_name].filter(Boolean).join(' ')),
    date: start.toFormat('d MMMM'),
    time: start.toFormat('HH:mm'),
    address: templateText([place.city, place.address].filter(Boolean).join(', ')),
  };
}

@Injectable()
export class ClientRemindersService implements OnModuleDestroy {
  private timer: NodeJS.Timeout | null = null;
  private running: Promise<unknown> | null = null;
  /** See `dailyMasterLimit` and the others; tests change them. */
  dailyLimitPerMaster = dailyMasterLimit;
  dailyLimitPerClient = dailyClientLimit;
  monthlyLimitPerMaster = monthlyMasterLimit;

  constructor(private readonly db: Database, @Inject(REMINDER_SENDER) private readonly sender: ReminderSender | null) {}

  get enabled() { return this.sender !== null; }

  /** Starts the minute timer (main.ts). Does nothing when reminders are not configured. */
  start() {
    if (!this.sender || this.timer) return;
    const tick = () => { void this.tick(); };
    this.timer = setInterval(tick, intervalMs);
    this.timer.unref();
    tick();
  }

  async onModuleDestroy() {
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
    await this.running?.catch(() => undefined);
  }

  private async tick() {
    if (this.running) return; // The previous run is still sending.
    this.running = this.runOnce().catch(error => {
      console.error(`client reminders: run failed: ${error instanceof Error ? error.message : 'unknown error'}`);
    }).finally(() => { this.running = null; });
    await this.running;
  }

  /** One pass: claims the due reminders and sends them. Returns how many went out and failed. */
  async runOnce(now = new Date()) {
    if (!this.sender) return { sent: 0, failed: 0 };
    // Sending a batch takes time: the clock moves on with it. Tests pass their own `now`.
    const started = Date.now();
    const clock = () => new Date(now.getTime() + Date.now() - started);
    let sent = 0, failed = 0, skipped = 0;
    for (;;) {
      await this.reconcile(clock());
      const claimed = await this.claim(clock());
      for (const row of claimed) {
        // The visit may have been cancelled, moved or switched off while earlier ones were sent.
        // The claim stays (marked skipped): a reminder is never sent later than planned.
        const phone = await this.recipientIfStillDue(row, clock());
        if (!phone) {
          skipped++;
          // The visits it covered are worked out again: the next one may now be the chain's first.
          await this.db.pool.query('DELETE FROM client_reminders WHERE master_id=$1 AND head_event_id=$2 AND head_starts_at=$3',
            [row.master_id, row.event_id, row.starts_at]);
          await this.db.pool.query(`UPDATE client_reminders SET status='skipped', finished_at=now() WHERE master_id=$1 AND event_id=$2 AND starts_at=$3`,
            [row.master_id, row.event_id, row.starts_at]);
          continue;
        }
        const result = await this.sender.send(phone, reminderParams(row, this.sender.language), row.button_token, row.contact_code);
        if (result.outcome === 'sent') sent++; else failed++;
        await this.db.pool.query(`UPDATE client_reminders SET status=$4, provider_message_id=$5, error_code=$6, finished_at=now()
          WHERE master_id=$1 AND event_id=$2 AND starts_at=$3`, [row.master_id, row.event_id, row.starts_at, result.outcome,
          result.outcome === 'sent' ? result.messageId : null, result.outcome === 'failed' ? result.errorCode : null]);
        if (result.outcome === 'failed') console.warn(`client reminders: WhatsApp did not accept a reminder (error ${result.errorCode}).`);
      }
      if (claimed.length < batchSize) break;
    }
    if (sent || failed || skipped) console.log(`client reminders: sent ${sent}, failed ${failed}, skipped ${skipped}.`);
    return { sent, failed };
  }

  /**
   * The number to send to, if the claimed visit is still confirmed, still wants the reminder, starts
   * when it did, and not too soon, and the master still has Premium; else null. Same recipient rule as `claim`.
   */
  private async recipientIfStillDue(row: DueReminder, now: Date): Promise<string | null> {
    const from = DateTime.fromJSDate(now).plus(latestBeforeStart).toJSDate();
    const { rows } = await this.db.pool.query<{ phone: string }>(`SELECT ${recipient} AS phone FROM calendar_events e
      JOIN clients cl ON cl.master_id=e.master_id AND cl.id=e.client_id
      LEFT JOIN customers cu ON cu.id=e.booked_by_customer_id
      WHERE e.master_id=$1 AND e.id=$2 AND e.kind='booking' AND e.status='scheduled' AND e.remind_client AND e.starts_at=$3 AND e.starts_at > $4
        AND e.master_id IN (SELECT master_id FROM subscriptions WHERE revoked_at IS NULL AND expires_at>now())`,
      [row.master_id, row.event_id, row.starts_at, from]);
    return rows[0]?.phone ?? null;
  }

  private reconcile(now: Date) {
    return reconcileChains(this.db.pool, now, DateTime.fromJSDate(now).plus(longestLead).toJSDate());
  }

  /**
   * Takes up to one batch of due reminders: for each chain of visits (`upcomingSql`) of a Premium
   * master with the switch on, the first visit that has no reminder for its start yet, when its
   * reminder time has come (`remindAtSql`; not in the last half hour before it). A visit with a
   * reminder (any status, including `covered`) ends the chain before it and after it. A chain whose
   * first visit is too close is not reminded at all. A visit booked after its reminder time is due at once
   * if it is still more than an hour away; one booked later than that gets none. Every chain, web-booked
   * or not, counts once against the limits: per client card in the last 24 hours, then per master in the
   * last 24 hours and in this calendar month (several instances at once may overshoot them by a batch).
   * A reminder over a limit is not claimed. Reminders marked skipped, and covered visits, do not count.
   * The other visits of a claimed chain get `covered` rows in the same statement. Concurrent claims of
   * the same visit insert one row only.
   */
  private async claim(now: Date): Promise<DueReminder[]> {
    const from = DateTime.fromJSDate(now).plus(latestBeforeStart).toJSDate();
    const until = DateTime.fromJSDate(now).plus(longestLead).toJSDate();
    const upcoming = upcomingSql('$3', '$2');
    const { rows } = await this.db.pool.query<DueReminder>(`
      WITH ${upcoming}, marked AS (
        SELECT l.*, EXISTS (SELECT 1 FROM client_reminders r WHERE r.master_id=l.master_id AND r.event_id=l.id AND r.starts_at=l.starts_at) AS reminded
        FROM linked l
      ), flagged AS (
        SELECT k.*, lag(k.reminded) OVER (PARTITION BY k.master_id, k.client_id, k.recipient, k.component_id ORDER BY k.starts_at, k.id) AS previous_reminded
        FROM marked k
      ), chained AS (
        SELECT f.*, sum(CASE WHEN f.reminded OR f.previous_reminded THEN 1 ELSE 0 END)
          OVER (PARTITION BY f.master_id, f.client_id, f.recipient, f.component_id ORDER BY f.starts_at, f.id) AS chain_id
        FROM flagged f
      ), numbered AS (
        SELECT c.*, row_number() OVER (PARTITION BY c.master_id, c.client_id, c.recipient, c.component_id, c.chain_id ORDER BY c.starts_at, c.id) AS chain_n
        FROM chained c
      ), timed AS (
        SELECT n.* FROM numbered n
        WHERE n.chain_n=1 AND NOT n.reminded AND n.starts_at > $1 AND n.starts_at <= $2
      ), candidates AS (
        SELECT t.master_id, t.id, t.starts_at, t.client_id, t.zone,
          row_number() OVER (PARTITION BY t.master_id, t.client_id ORDER BY t.starts_at) AS client_n
        FROM timed t
        WHERE GREATEST(t.remind_at, t.created_at) <= $3
          AND (t.created_at <= t.remind_at OR t.starts_at - t.created_at > interval '1 hour')
      ), within_client_limit AS (
        -- Ranked per master only after the client limit, so a client over it takes no master's place.
        SELECT c.master_id, c.id, c.starts_at, c.zone,
          row_number() OVER (PARTITION BY c.master_id ORDER BY c.starts_at) AS n
        FROM candidates c
        WHERE c.client_n + (
          SELECT count(*) FROM client_reminders r JOIN calendar_events re ON re.master_id=r.master_id AND re.id=r.event_id
          WHERE r.master_id=c.master_id AND re.client_id=c.client_id AND r.status NOT IN ('skipped', 'covered') AND r.claimed_at > now() - interval '24 hours'
        ) <= $6
      ), due AS (
        SELECT c.master_id, c.id, c.starts_at FROM within_client_limit c
        WHERE c.n + (
          SELECT count(*) FROM client_reminders r
          WHERE r.master_id=c.master_id AND r.status NOT IN ('skipped', 'covered') AND r.claimed_at > now() - interval '24 hours'
        ) <= $5
        AND c.n + (
          SELECT count(*) FROM client_reminders r
          WHERE r.master_id=c.master_id AND r.status NOT IN ('skipped', 'covered')
            AND r.claimed_at >= ${monthStart}
        ) <= $7
        ORDER BY c.starts_at LIMIT $4
      ), claimed AS (
        INSERT INTO client_reminders(master_id, event_id, starts_at)
        SELECT master_id, id, starts_at FROM due
        ON CONFLICT DO NOTHING
        RETURNING master_id, event_id, starts_at, button_token
      ), covered AS (
        -- The rest of each claimed chain; the foreign key to the head row is checked at the end of the statement.
        INSERT INTO client_reminders(master_id, event_id, starts_at, status, head_event_id, head_starts_at, finished_at)
        SELECT o.master_id, o.id, o.starts_at, 'covered', c.event_id, c.starts_at, now()
        FROM claimed c
        JOIN numbered h ON h.master_id=c.master_id AND h.id=c.event_id AND h.starts_at=c.starts_at
        JOIN numbered o ON o.master_id=h.master_id AND o.client_id=h.client_id AND o.recipient=h.recipient
          AND o.component_id=h.component_id AND o.chain_id=h.chain_id AND o.chain_n>1
        ON CONFLICT DO NOTHING
      )
      SELECT c.master_id, c.event_id, c.starts_at, c.button_token, cc.code AS contact_code, ${recipient} AS phone, cl.name AS client_name,
        m.profile->>'firstName' AS first_name, m.profile->>'lastName' AS last_name, ${messageZone} AS timezone,
        e.workplace, m.profile->>'city' AS city, m.profile->>'address' AS address
      FROM claimed c
      JOIN calendar_events e ON e.master_id=c.master_id AND e.id=c.event_id
      JOIN clients cl ON cl.master_id=e.master_id AND cl.id=e.client_id
      LEFT JOIN customers cu ON cu.id=e.booked_by_customer_id
      JOIN masters m ON m.id=c.master_id
      LEFT JOIN client_contact cc ON cc.master_id=c.master_id AND cc.enabled`, [from, until, now, batchSize, this.dailyLimitPerMaster,
        this.dailyLimitPerClient, this.monthlyLimitPerMaster]);
    return rows;
  }
}
