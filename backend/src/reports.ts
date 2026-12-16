import { Injectable, NotFoundException } from '@nestjs/common';
import { DateTime } from 'luxon';
import { Database } from './database';
import { visitNetMinor } from './discounts';
import { Country, roundMoney } from './countries';
import { ExpensesService } from './expenses';
import { WorkspaceService } from './workspace';
import { SubscriptionsService } from './subscriptions';

/**
 * The monthly report: what the master earned and spent, how visits went, when they are busiest, their
 * clients and top services. Everything is derived from bookings and expenses; nothing is stored.
 */

/** A visit that took place: confirmed, over, neither cancelled nor a no-show. */
const doneVisit = `e.kind='booking' AND e.status='scheduled' AND e.ends_at<=now()`;

export interface ReportVisit {
  status: 'scheduled' | 'cancelled' | 'no_show';
  /** 0 is Monday, 6 is Sunday, in the master's time zone. */
  weekday: number;
  /** 0–23, in the master's time zone. */
  hour: number;
  netMinor: number;
  services: { name: string; priceMinor: number; color?: string }[];
}

/**
 * The three-hour slot [hour] falls in: the design's 10–13, 13–16, 16–19 and 19–22, continued around the clock so
 * that a visit at 09:00 or 23:00 still counts.
 */
export function busySlotStart(hour: number) {
  return Math.floor(((hour + 23) % 24) / 3) * 3 + 1;
}

/** The month's figures from its visits (done, cancelled with a start that has passed, and finished no-shows). */
export function summarizeVisits(visits: readonly ReportVisit[], country: Country) {
  const done = visits.filter(visit => visit.status === 'scheduled');
  const noShows = visits.filter(visit => visit.status === 'no_show');
  const incomeMinor = done.reduce((sum, visit) => sum + visit.netMinor, 0);

  const weekdays = [0, 0, 0, 0, 0, 0, 0];
  const slots = new Map<string, { weekday: number; start: number; count: number }>();
  const services = new Map<string, { name: string; color: string | null; count: number; totalMinor: number }>();
  for (const visit of done) {
    weekdays[visit.weekday]!++;
    const start = busySlotStart(visit.hour);
    const key = `${visit.weekday}:${start}`;
    const slot = slots.get(key) ?? { weekday: visit.weekday, start, count: 0 };
    slot.count++;
    slots.set(key, slot);
    for (const service of visit.services) {
      const row = services.get(service.name) ?? { name: service.name, color: null, count: 0, totalMinor: 0 };
      row.count++;
      row.totalMinor += service.priceMinor;
      row.color = service.color ?? row.color; // Visits come oldest first: the latest color wins.
      services.set(service.name, row);
    }
  }
  const best = [...slots.values()].sort((a, b) => b.count - a.count || a.weekday - b.weekday || a.start - b.start)[0];
  return {
    incomeMinor,
    visits: {
      done: done.length,
      cancelled: visits.filter(visit => visit.status === 'cancelled').length,
      noShow: noShows.length,
      // Whole money steps (whole tenge in Kazakhstan, cents elsewhere), like every other sum on the screen.
      averageMinor: done.length ? roundMoney(country, incomeMinor / done.length) : 0,
      noShowLossMinor: noShows.reduce((sum, visit) => sum + visit.netMinor, 0),
    },
    load: { weekdays, busiest: best ? { weekday: best.weekday, startHour: best.start, endHour: (best.start + 3) % 24 } : null },
    topServices: [...services.values()]
      .sort((a, b) => b.totalMinor - a.totalMinor || b.count - a.count || a.name.localeCompare(b.name))
      .slice(0, 5),
  };
}

@Injectable()
export class ReportsService {
  constructor(
    private readonly db: Database,
    private readonly expenses: ExpensesService,
    private readonly workspace: WorkspaceService,
    private readonly subscriptions: SubscriptionsService,
  ) {}

  /**
   * One month ([month] "YYYY-MM", the master's current month by default). The full report is Premium: on
   * Free only the month's income, expenses and profit come back (`locked`).
   */
  async month(masterId: string, month?: string) {
    // Validates the month and names the master's today; the report's expenses are this screen's total by definition.
    const spent = await this.expenses.month(masterId, month);
    const zone = await this.zone(masterId);
    const start = DateTime.fromISO(`${spent.month}-01`, { zone });
    const [from, to] = [start.toJSDate(), start.plus({ months: 1 }).toJSDate()];
    if (!await this.subscriptions.isPremium(masterId)) {
      // Free keeps the month's headline numbers; the details below them are Premium.
      const income = async (since: Date, until: Date) => Number((await this.db.pool.query(
        // nosemgrep: masterapp-sql-interpolated-value, masterapp-sql-interpolated-identifier -- visitNetMinor is a fixed SQL fragment from discounts.ts, no request data
        `SELECT COALESCE(sum(${visitNetMinor}),0)::text AS "incomeMinor" FROM calendar_events e
         WHERE e.master_id=$1 AND e.starts_at>=$2 AND e.starts_at<$3 AND ${doneVisit}`, [masterId, since, until])).rows[0].incomeMinor);
      const incomeMinor = await income(from, to);
      return { month: spent.month, today: spent.today, locked: true, incomeMinor, expensesMinor: spent.totalMinor,
        profitMinor: incomeMinor - spent.totalMinor, previousIncomeMinor: await income(start.minus({ months: 1 }).toJSDate(), from) };
    }

    const visits = (await this.db.pool.query(
      // nosemgrep: masterapp-sql-interpolated-value, masterapp-sql-interpolated-identifier -- visitNetMinor is a fixed SQL fragment from discounts.ts, no request data
      `SELECT e.status,(EXTRACT(ISODOW FROM e.starts_at AT TIME ZONE $4)::int-1) AS weekday,
         EXTRACT(HOUR FROM e.starts_at AT TIME ZONE $4)::int AS hour,${visitNetMinor}::text AS "netMinor",e.services
       FROM calendar_events e
       WHERE e.master_id=$1 AND e.kind='booking' AND e.starts_at>=$2 AND e.starts_at<$3
         AND ((e.status IN ('scheduled','no_show') AND e.ends_at<=now()) OR (e.status='cancelled' AND e.starts_at<=now()))
       ORDER BY e.starts_at,e.id`, [masterId, from, to, zone])).rows
      .map(row => ({ ...row, netMinor: Number(row.netMinor) })) as ReportVisit[];
    const summary = summarizeVisits(visits, await this.workspace.country(masterId));
    const trend = await this.trend(masterId, start, to, zone);
    const clients = (await this.db.pool.query(
      `SELECT count(*) FILTER (WHERE first_at>=$2)::int AS "new",count(*) FILTER (WHERE first_at<$2)::int AS returning
       FROM (SELECT min(e.starts_at) AS first_at,bool_or(e.starts_at>=$2 AND e.starts_at<$3) AS in_month
             FROM calendar_events e WHERE e.master_id=$1 AND ${doneVisit} GROUP BY e.client_id) visited
       WHERE in_month`, [masterId, from, to])).rows[0] as { new: number; returning: number };
    // A count as of today, so it only belongs to the month that is still going.
    const lapsed = spent.month === spent.today.slice(0, 7) ? (await this.workspace.clientGroups(masterId)).counts.lapsed : null;

    return {
      month: spent.month,
      today: spent.today,
      locked: false,
      incomeMinor: summary.incomeMinor,
      expensesMinor: spent.totalMinor,
      profitMinor: summary.incomeMinor - spent.totalMinor,
      previousIncomeMinor: trend[trend.length - 2]!.incomeMinor,
      trend,
      visits: summary.visits,
      load: summary.load,
      clients: { ...clients, lapsed },
      topServices: summary.topServices,
    };
  }

  /** Income of the six months ending with the one starting at [start]; a month without visits is zero. */
  private async trend(masterId: string, start: DateTime, to: Date, zone: string) {
    const months = [5, 4, 3, 2, 1, 0].map(back => start.minus({ months: back }).toFormat('yyyy-MM'));
    const rows = (await this.db.pool.query(
      // nosemgrep: masterapp-sql-interpolated-value, masterapp-sql-interpolated-identifier -- visitNetMinor is a fixed SQL fragment from discounts.ts, no request data
      `SELECT to_char(e.starts_at AT TIME ZONE $4,'YYYY-MM') AS month,sum(${visitNetMinor})::text AS "incomeMinor"
       FROM calendar_events e WHERE e.master_id=$1 AND e.starts_at>=$2 AND e.starts_at<$3 AND ${doneVisit}
       GROUP BY 1`, [masterId, start.minus({ months: 5 }).toJSDate(), to, zone])).rows as { month: string; incomeMinor: string }[];
    const income = new Map(rows.map(row => [row.month, Number(row.incomeMinor)]));
    return months.map(month => ({ month, incomeMinor: income.get(month) ?? 0 }));
  }

  private async zone(masterId: string) {
    const master = (await this.db.pool.query('SELECT profile FROM masters WHERE id=$1', [masterId])).rows[0];
    if (!master) throw new NotFoundException();
    const zone = master.profile?.timezone || 'Asia/Almaty';
    return DateTime.now().setZone(zone).isValid ? zone : 'Asia/Almaty';
  }
}
