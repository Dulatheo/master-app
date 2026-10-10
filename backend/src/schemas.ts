import { DateTime } from 'luxon';
import { z } from 'zod';
import { phoneSchema } from './auth';

const text = (max: number) => z.string().trim().max(max);
const photoSchema = z.object({
  id: z.string().uuid().transform(id => id.toLowerCase()),
  data: z.string().max(1_398_104).optional(),
  category: z.enum(['work', 'diploma', 'workplace']).optional(),
}).strict();
export const photosSchema = z.object({ avatar: photoSchema.nullable(), portfolio: z.array(photoSchema).max(6) }).strict()
  .refine(photos => {
    const ids = [...(photos.avatar ? [photos.avatar.id] : []), ...photos.portfolio.map(photo => photo.id)];
    return new Set(ids).size === ids.length;
  }, 'Photo IDs must be unique');
export const serviceSchema = z.object({
  id: z.string().uuid(), name: text(200).min(1), minutes: z.number().int().min(5).max(720),
  priceMinor: z.number().int().min(0).max(1_000_000_000),
}).strict();
export const profileSchema = z.object({
  firstName: text(100).min(1), lastName: text(100), email: text(254), dateOfBirth: text(10).nullable(),
  // Legacy profile metadata: no longer collected by the beauty-only onboarding.
  specialization: text(200).nullable().default(null), experienceIndex: z.number().int().min(0).max(3).nullable().default(null),
  city: text(100), region: text(100), address: text(300), apartment: text(50), floor: text(50), entrance: text(50), additionalInfo: text(2000),
  timezone: z.literal('Asia/Almaty'), currency: z.literal('KZT'), services: z.array(serviceSchema).max(100),
  photos: photosSchema.optional(),
  hours: z.object({ weekdays: z.array(z.number().int().min(0).max(6)).max(7), start: z.number().int().min(0).max(1439),
    end: z.number().int().min(1).max(1440), breakStart: z.number().int().min(0).max(1440), breakEnd: z.number().int().min(0).max(1440),
  }).strict().refine(h => h.end > h.start && h.breakEnd >= h.breakStart, 'Invalid working hours'),
}).strict();
export type Profile = z.infer<typeof profileSchema>;
export const clientSchema = z.object({ id: z.string().uuid(), name: text(200).min(1), phone: phoneSchema, note: text(4000) }).strict();
const instant = z.string().datetime({ offset: true });
export const bookingSchema = z.object({
  requestId: z.string().uuid(), client: clientSchema, services: z.array(serviceSchema).min(1).max(20),
  starts: z.array(instant).min(1).max(13), note: text(4000), remindClient: z.boolean(),
}).strict().refine(b => b.services.reduce((sum, item) => sum + item.minutes, 0) <= 720, 'Visit cannot exceed 12 hours');
export const breakSchema = z.object({ requestId: z.string().uuid(), start: instant, minutes: z.number().int().min(5).max(720) }).strict();
export const daySchema = z.string().regex(/^\d{4}-\d{2}-\d{2}$/).refine(day => DateTime.fromISO(day).isValid, 'Invalid date');
