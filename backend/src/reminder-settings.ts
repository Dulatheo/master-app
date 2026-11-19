import { Injectable } from '@nestjs/common';
import { z } from 'zod';
import { Database } from './database';

/**
 * When the WhatsApp reminder goes out (`client-reminders.ts`). The master picks a default in the
 * booking settings and may pick another for a visit when booking it. One visit, one reminder.
 *
 * - `hours1`, `hours2`, `hours3`, `day`: that long before the visit;
 * - `morning`: 9:00 on the visit day, or an hour before a visit earlier than 10:00;
 * - `evening`: 19:00 the day before.
 *
 * Times are the master's time zone. A visit booked after its reminder time is reminded at once,
 * as long as it is still more than an hour away.
 */
export const reminderLeads = ['hours1', 'hours2', 'hours3', 'morning', 'evening', 'day'] as const;
export type ReminderLead = (typeof reminderLeads)[number];
export const defaultReminderLead: ReminderLead = 'hours2';
export const reminderLeadSchema = z.enum(reminderLeads);
export const reminderSettingsSchema = z.object({ lead: reminderLeadSchema }).strict();
export type ReminderSettings = z.infer<typeof reminderSettingsSchema>;

/**
 * SQL for the moment a visit's reminder is due: `e` is the visit, `lead` its lead (visit's choice,
 * else the master's default), `tz` the master's time zone.
 */
export const remindAtSql = (lead: string, tz: string) => `CASE ${lead}
  WHEN 'hours1' THEN e.starts_at - interval '1 hour'
  WHEN 'hours3' THEN e.starts_at - interval '3 hours'
  WHEN 'day' THEN e.starts_at - interval '24 hours'
  WHEN 'morning' THEN LEAST(e.starts_at - interval '1 hour', (date_trunc('day', e.starts_at AT TIME ZONE ${tz}) + interval '9 hours') AT TIME ZONE ${tz})
  WHEN 'evening' THEN (date_trunc('day', e.starts_at AT TIME ZONE ${tz}) - interval '5 hours') AT TIME ZONE ${tz}
  ELSE e.starts_at - interval '2 hours' END`;
/** The earliest a reminder can be due: 24 hours, or 19:00 the day before a visit late in the day. */
export const longestLead = { hours: 30 } as const;

@Injectable()
export class ReminderSettingsService {
  constructor(private readonly db: Database) {}

  async get(masterId: string): Promise<ReminderSettings> {
    const row = (await this.db.pool.query<ReminderSettings>('SELECT lead FROM reminder_settings WHERE master_id=$1', [masterId])).rows[0];
    return row ?? { lead: defaultReminderLead };
  }

  async save(masterId: string, body: unknown): Promise<ReminderSettings> {
    const input = reminderSettingsSchema.parse(body);
    await this.db.pool.query(`INSERT INTO reminder_settings(master_id, lead) VALUES($1,$2)
      ON CONFLICT (master_id) DO UPDATE SET lead=EXCLUDED.lead, updated_at=now()`, [masterId, input.lead]);
    return input;
  }
}
