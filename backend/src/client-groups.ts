import { z } from 'zod';

/**
 * Client groups ("Группы клиентов"). A client's group follows their completed
 * visits: past bookings still scheduled, so cancellations and no-shows never count.
 * Each master tunes the thresholds; the server decides the group so iOS, Android
 * and the counts always agree.
 */
export type ClientGroup = 'new' | 'regular' | 'lapsed';

export interface ClientGroupSettings {
  /** New: the first visit was at most this many days ago. */
  newDays: number;
  /** Regular: at least this many visits... */
  regularVisits: number;
  /** ...within this many days. */
  regularDays: number;
  /** Long ago: the last visit was more than this many days ago. */
  lapsedDays: number;
}

export const defaultClientGroups: ClientGroupSettings = { newDays: 30, regularVisits: 3, regularDays: 90, lapsedDays: 60 };

export const clientGroupSettingsSchema = z.object({
  newDays: z.number().int().min(7).max(90),
  regularVisits: z.number().int().min(2).max(12),
  regularDays: z.number().int().min(30).max(365),
  lapsedDays: z.number().int().min(14).max(365),
}).strict().refine(value => value.lapsedDays > value.newDays, {
  message: 'lapsedDays must be greater than newDays', path: ['lapsedDays'],
});

/** Whole days from `day` to `today`, both "YYYY-MM-DD" in the master's time zone. */
export function daysBetween(day: string, today: string) {
  return Math.round((Date.parse(today + 'T00:00:00Z') - Date.parse(day + 'T00:00:00Z')) / 86_400_000);
}

/**
 * One group per client, first match wins: long ago, then regular, then new.
 * With long ago longer than new, the two never overlap. Clients without visits,
 * or between the rules, belong to no group and appear only under "All".
 */
export function clientGroupOf(visitDays: readonly string[], today: string, settings: ClientGroupSettings): ClientGroup | null {
  if (!visitDays.length) return null;
  const ages = visitDays.map(day => daysBetween(day, today));
  if (Math.min(...ages) > settings.lapsedDays) return 'lapsed';
  if (ages.filter(age => age <= settings.regularDays).length >= settings.regularVisits) return 'regular';
  if (Math.max(...ages) <= settings.newDays) return 'new';
  return null;
}

/** Counts shown on the filter chips and in the group settings ("Сейчас в группе"). */
export function clientGroupCounts(clients: readonly { blocked: boolean; visitDays: readonly string[] }[], today: string, settings: ClientGroupSettings) {
  const counts = { all: 0, new: 0, regular: 0, lapsed: 0, blocked: 0 };
  for (const client of clients) {
    if (client.blocked) { counts.blocked++; continue; }
    counts.all++;
    const group = clientGroupOf(client.visitDays, today, settings);
    if (group) counts[group]++;
  }
  return counts;
}
