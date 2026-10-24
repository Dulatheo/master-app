import { z } from 'zod';

/**
 * Discounts ("Персональная скидка"; promotions come later). A discount is a percent or a fixed
 * sum in minor units and applies to the whole visit. The booking keeps what was applied, so
 * changing the client's discount never rewrites existing bookings.
 */
export type DiscountKind = 'percent' | 'amount';
export type DiscountSource = 'personal' | 'custom';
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
  z.object({ source: z.literal('custom'), kind: z.enum(['percent', 'amount']), value: z.number().int() }).strict(),
]).refine(input => input.source === 'personal' || discountSchema.safeParse({ kind: input.kind, value: input.value }).success, 'Invalid discount');

/** Off the visit total, in whole tenge, never more than the total. */
export function discountMinor(totalMinor: number, discount: Discount | null | undefined) {
  if (!discount || totalMinor <= 0) return 0;
  const raw = discount.kind === 'percent' ? Math.round(totalMinor * discount.value / 100 / 100) * 100 : discount.value;
  return Math.min(totalMinor, Math.max(0, raw));
}
