import { cleanText } from './profanity';
import { DateTime } from 'luxon';
import { z } from 'zod';
const text = (max: number) => z.string().trim().max(max);
export const workplaceSchema = z.object({
  id: z.string().uuid().transform(id => id.toLowerCase()), name: cleanText(100), city: cleanText(100).pipe(z.string().min(1)), region: text(100).default(''),
  address: cleanText(300).pipe(z.string().min(1)), apartment: text(50), floor: text(50), entrance: text(50), additionalInfo: cleanText(2000),
}).strict();
export const intervalSchema = z.object({
  id: z.string().uuid().transform(id => id.toLowerCase()), weekday: z.number().int().min(0).max(6),
  date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).refine(d => DateTime.fromISO(d).isValid).nullable().default(null),
  start: z.number().int().min(0).max(1439), end: z.number().int().min(1).max(1440), workplaceId: z.string().uuid().transform(id => id.toLowerCase()),
}).strict().refine(i => i.end > i.start, 'Окончание интервала должно быть позже начала.');
export type Workplace = z.infer<typeof workplaceSchema>;
export type WorkInterval = z.infer<typeof intervalSchema>;
type AddressProfile = { workplaces?: Workplace[]; defaultWorkplaceId?: string | null; workIntervals?: WorkInterval[]; timezone: string };
export function intervalsOn(profile: AddressProfile, day: DateTime) {
  const intervals = profile.workIntervals ?? [];
  const exceptions = intervals.filter(i => i.date === day.toISODate());
  return (exceptions.length ? exceptions : intervals.filter(i => !i.date && i.weekday === day.weekday - 1)).sort((a,b) => a.start - b.start);
}
export function workplaceAt(profile: AddressProfile, start: DateTime, minutes: number) {
  const local = start.setZone(profile.timezone), minute = local.hour * 60 + local.minute;
  const interval = intervalsOn(profile, local).find(i => minute >= i.start && minute + minutes <= i.end);
  return profile.workplaces?.find(p => p.id === interval?.workplaceId) ?? null;
}
export function addressKey(place: Workplace | null) {
  if (!place) return '';
  // Name is display metadata; changing it alone does not relocate a visit.
  return JSON.stringify([place.city, place.region, place.address, place.apartment, place.floor, place.entrance, place.additionalInfo]);
}
