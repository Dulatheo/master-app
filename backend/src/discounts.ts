import { cleanText } from './profanity';
import { z } from 'zod';

/**
 * Discounts: a client's "Персональная скидка" and the master's "Акции". A discount is a percent or a fixed
 * sum in minor units and applies to the whole visit. The booking keeps what was applied, so
 * changing the client's discount never rewrites existing bookings.
 */
export type DiscountKind = 'percent' | 'amount';
export type DiscountSource = 'personal' | 'custom' | 'promotion';
export interface Discount { kind: DiscountKind; value: number }

export const discountSchema = z.discriminatedUnion('kind', [
  z.object({ kind: z.literal('percent'), value: z.number().int().min(1).max(100) }).strict(),
  // Whole tenge, at most 10 million ₸.
  z.object({ kind: z.literal('amount'), value: z.number().int().min(100).max(1_000_000_000).multipleOf(100) }).strict(),
]);

export const clientDiscountSchema = z.object({
  kind: z.enum(['percent', 'amount']), value: z.number().int(), note: z.string().trim().max(200),
}).strict().superRefine((input, ctx) => {
  const parsed = discountSchema.safeParse({ kind: input.kind, value: input.value });
  if (!parsed.success) ctx.addIssue({ code: 'custom', message: 'Invalid discount', path: ['value'] });
});

/** What the master picked for one booking: the client's discount, a one-off one, or none (field omitted). */
export const bookingDiscountSchema = z.discriminatedUnion('source', [
  z.object({ source: z.literal('personal') }).strict(),
  z.object({ source: z.literal('promotion'), id: z.string().uuid() }).strict(),
  z.object({ source: z.literal('custom'), kind: z.enum(['percent', 'amount']), value: z.number().int() }).strict(),
]).refine(input => input.source !== 'custom' || discountSchema.safeParse({ kind: input.kind, value: input.value }).success, 'Invalid discount');

/** Off the visit total, in whole tenge, never more than the total. */
export function discountMinor(totalMinor: number, discount: Discount | null | undefined) {
  if (!discount || totalMinor <= 0) return 0;
  const raw = discount.kind === 'percent' ? Math.round(totalMinor * discount.value / 100 / 100) * 100 : discount.value;
  return Math.min(totalMinor, Math.max(0, raw));
}

/**
 * What a visit `e` (calendar_events) came to: the amount the master set after the visit, else the
 * booked services minus the discount. The one definition for reports, history and the client card.
 */
export const visitNetMinor = `COALESCE(e.final_minor,(SELECT COALESCE(sum((service->>'priceMinor')::bigint),0) FROM jsonb_array_elements(e.services) service) - e.discount_minor)`;

/** A completed visit's amount set by the master: whole tenge, at most 10 million ₸; null resets it. */
export const visitAmountSchema = z.object({
  amountMinor: z.number().int().min(0).max(1_000_000_000).multipleOf(100).nullable(),
}).strict();

/** "YYYY-MM-DD" that is a real calendar day: Date.parse would turn 2026-02-31 into March 3, the database refuses it. */
export const calendarDay = z.string().regex(/^\d{4}-\d{2}-\d{2}$/).refine(day => {
  const date = new Date(day + 'T00:00:00Z');
  return !Number.isNaN(date.getTime()) && date.toISOString().slice(0, 10) === day;
}, 'Invalid date');

/** "Новая акция": name, discount and the visit dates it covers (inclusive). */
export const promotionSchema = z.object({
  name: cleanText(80).pipe(z.string().min(1)), kind: z.enum(['percent', 'amount']), value: z.number().int(),
  startsOn: calendarDay, endsOn: calendarDay,
}).strict().superRefine((input, ctx) => {
  if (!discountSchema.safeParse({ kind: input.kind, value: input.value }).success) ctx.addIssue({ code: 'custom', message: 'Invalid discount', path: ['value'] });
  if (input.endsOn < input.startsOn)
    ctx.addIssue({ code: 'custom', message: 'Invalid period', path: ['endsOn'] });
  else if ((Date.parse(input.endsOn) - Date.parse(input.startsOn)) / 86_400_000 > 365) ctx.addIssue({ code: 'custom', message: 'At most a year', path: ['endsOn'] });
});

export interface DiscountOption extends Discount { source: DiscountSource; label?: string | null; promotionId?: string | null }

/**
 * Discounts never add up: the one taking the most off the visit wins. Ties keep the first
 * option, so callers list the personal discount first, then promotions by start date and id.
 */
export function bestDiscount(totalMinor: number, options: DiscountOption[]) {
  let best: DiscountOption | null = null, bestOff = 0;
  for (const option of options) {
    const off = discountMinor(totalMinor, option);
    if (off > bestOff) { best = option; bestOff = off; }
  }
  return { discount: best, off: bestOff };
}
