import { BadRequestException, Injectable, NotFoundException } from '@nestjs/common';
import { randomUUID } from 'node:crypto';
import { DateTime } from 'luxon';
import { z } from 'zod';
import { Database } from './database';
import { calendarDay } from './discounts';
import { countries, masterTimezone } from './countries';
import { WorkspaceService } from './workspace';

/**
 * Expenses: what the master spends, by category. A monthly expense (rent, a subscription) is one
 * row that occurs every month on the day of its first date, or on the month's last day when the
 * month is shorter. Editing it changes every occurrence. "Stop repeating" keeps the months up
 * to the one it was stopped in; switching repeating back on resumes it.
 */
export const expenseCategories = ['materials', 'rent', 'advertising', 'education', 'tools', 'transport', 'other'] as const;
export type ExpenseCategory = (typeof expenseCategories)[number];

/**
 * `repeat`: `none` for a one-off expense, `monthly` for a running monthly one (this resumes a
 * stopped one), `stopped` to keep a monthly one stopped (or stop it now) while editing it.
 */
export const expenseSchema = (moneyStep: number) => z.object({
  // Whole money steps (`countries[country].moneyStep`: whole tenge, cents), at most 10 million in the currency's units, like a discount.
  amountMinor: z.number().int().min(moneyStep).max(1_000_000_000).multipleOf(moneyStep),
  category: z.enum(expenseCategories),
  spentOn: calendarDay,
  note: z.string().trim().max(200),
  repeat: z.enum(['none', 'monthly', 'stopped']),
}).strict();

/**
 * An error the apps show in the master's language: [key] is a localization/strings.json key, [message] is for logs
 * and clients that do not know the key.
 */
const apiError = (message: string, key: string) => ({ message, key });

const monthSchema = z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/, 'Invalid month');

export interface ExpenseRow {
  id: string; amountMinor: number; category: ExpenseCategory; note: string;
  spentOn: string; repeatMonthly: boolean; stoppedOn: string | null;
}

const columns = `id,amount_minor AS "amountMinor",category,note,to_char(spent_on,'YYYY-MM-DD') AS "spentOn",
  repeat_monthly AS "repeatMonthly",to_char(stopped_on,'YYYY-MM-DD') AS "stoppedOn"`;

/** The day [row] falls on in the month starting at [monthStart] ("YYYY-MM-01"), or null when it has none that month. */
export function occurrenceIn(row: Pick<ExpenseRow, 'spentOn' | 'repeatMonthly' | 'stoppedOn'>, monthStart: string): string | null {
  const month = DateTime.fromISO(monthStart, { zone: 'utc' });
  if (!row.repeatMonthly) return row.spentOn.slice(0, 7) === monthStart.slice(0, 7) ? row.spentOn : null;
  if (row.stoppedOn && row.stoppedOn.slice(0, 7) < monthStart.slice(0, 7)) return null;
  const day = month.set({ day: Math.min(Number(row.spentOn.slice(8, 10)), month.daysInMonth!) }).toISODate()!;
  return day < row.spentOn ? null : day;
}

@Injectable()
export class ExpensesService {
  constructor(private readonly db: Database, private readonly workspace: WorkspaceService) {}

  /**
   * One month of expenses ([month] "YYYY-MM", the master's current month by default), newest first, with totals per category.
   * [now] is the current instant; tests pass their own.
   */
  async month(masterId: string, month?: string, now = new Date()) {
    const today = await this.today(masterId, now);
    const from = (month === undefined ? today.slice(0, 7) : monthSchema.parse(month)) + '-01';
    const to = DateTime.fromISO(from, { zone: 'utc' }).endOf('month').toISODate()!;
    const rows = (await this.db.pool.query(`SELECT ${columns} FROM expenses WHERE master_id=$1 AND spent_on<=$3
      AND (spent_on>=$2 OR (repeat_monthly AND (stopped_on IS NULL OR stopped_on>=$2))) ORDER BY created_at DESC,id`,
      [masterId, from, to])).rows as ExpenseRow[];
    const items = rows.flatMap(row => {
      const occursOn = occurrenceIn(row, from);
      return occursOn ? [{ ...row, occursOn }] : [];
    }).sort((a, b) => b.occursOn.localeCompare(a.occursOn)); // Stable: within a day the newest stays first.
    const totals = new Map<ExpenseCategory, number>();
    for (const item of items) totals.set(item.category, (totals.get(item.category) ?? 0) + item.amountMinor);
    const categories = [...totals].map(([category, totalMinor]) => ({ category, totalMinor }))
      .sort((a, b) => b.totalMinor - a.totalMinor || expenseCategories.indexOf(a.category) - expenseCategories.indexOf(b.category));
    return { month: from.slice(0, 7), today, totalMinor: items.reduce((sum, item) => sum + item.amountMinor, 0), categories, items };
  }

  /** Creates ([id] absent) or edits an expense. */
  async save(masterId: string, body: unknown, id?: string) {
    if (id) z.string().uuid().parse(id);
    const input = expenseSchema(countries[await this.workspace.country(masterId)].moneyStep).parse(body);
    const today = await this.today(masterId);
    // The apps offer no future days: an expense records money already spent.
    if (input.spentOn > today) throw new BadRequestException(apiError('Expense date is in the future.', 'expenses.errorFutureDate'));
    const values = [masterId, id?.toLowerCase() ?? randomUUID(), input.amountMinor, input.category, input.spentOn, input.note, input.repeat, today];
    let row: ExpenseRow | undefined;
    if (id) {
      // Only a monthly expense can stay stopped; one stopped earlier keeps its day, but never one before its new
      // first day: moved past it, the expense would have no month left to occur in.
      row = (await this.db.pool.query(`UPDATE expenses SET amount_minor=$3,category=$4,spent_on=$5,note=$6,repeat_monthly=$7<>'none',
          stopped_on=CASE WHEN $7='stopped' THEN GREATEST(COALESCE(stopped_on,$8::date),$5::date) END
        WHERE master_id=$1 AND id=$2 AND ($7<>'stopped' OR repeat_monthly) RETURNING ${columns}`, values)).rows[0];
    } else {
      if (input.repeat === 'stopped') throw new BadRequestException(apiError('A new expense cannot be stopped.', 'expenses.errorStopNew'));
      row = (await this.db.pool.query(`INSERT INTO expenses(master_id,id,amount_minor,category,spent_on,note,repeat_monthly)
          VALUES($1,$2,$3,$4,$5,$6,$7<>'none') RETURNING ${columns}`, values.slice(0, 7))).rows[0];
    }
    if (!row) throw new NotFoundException(apiError('Expense not found.', 'expenses.errorNotFound'));
    return row;
  }

  /** "Stop repeating": this month keeps its occurrence, the following months do not get one. */
  async stop(masterId: string, id: string) {
    z.string().uuid().parse(id);
    const today = await this.today(masterId);
    const row = (await this.db.pool.query(`UPDATE expenses SET stopped_on=COALESCE(stopped_on,$3)
      WHERE master_id=$1 AND id=$2 AND repeat_monthly RETURNING ${columns}`, [masterId, id.toLowerCase(), today])).rows[0];
    if (!row) throw new NotFoundException(apiError('Expense not found.', 'expenses.errorNotFound'));
    return row as ExpenseRow;
  }

  /** Deletes an expense; a monthly one disappears from every month. */
  async delete(masterId: string, id: string) {
    z.string().uuid().parse(id);
    const result = await this.db.pool.query('DELETE FROM expenses WHERE master_id=$1 AND id=$2', [masterId, id.toLowerCase()]);
    if (!result.rowCount) throw new NotFoundException(apiError('Expense not found.', 'expenses.errorNotFound'));
    return { ok: true };
  }

  /** The master's calendar day, in their profile's time zone (else their country's default). */
  private async today(masterId: string, now = new Date()) {
    const master = (await this.db.pool.query('SELECT country,profile FROM masters WHERE id=$1', [masterId])).rows[0];
    if (!master) throw new NotFoundException();
    return DateTime.fromJSDate(now).setZone(masterTimezone(master.country, master.profile?.timezone)).toISODate()!;
  }
}
