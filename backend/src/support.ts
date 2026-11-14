import { z } from 'zod';

// Support contacts shown by the apps' "Help & support" screen, including the sign-in screens,
// so the route is public. They come from the environment so they change without an app release.
const defaults = {
  SUPPORT_WHATSAPP: '+77076314999',
  SUPPORT_EMAIL: 'dulat.yessilbayev@gmail.com',
  SUPPORT_HOURS: '10:00–20:00 (GMT+5)',
  SUPPORT_SITE_ORIGIN: 'https://jazu.me',
};

const settings = z.object({
  SUPPORT_WHATSAPP: z.string().regex(/^\+[1-9]\d{6,14}$/, 'SUPPORT_WHATSAPP must be an international number like +77001234567.'),
  SUPPORT_EMAIL: z.string().email('SUPPORT_EMAIL must be an email address.'),
  SUPPORT_HOURS: z.string().min(1).max(60, 'SUPPORT_HOURS must be at most 60 characters.'),
  SUPPORT_SITE_ORIGIN: z.string().url().refine(value => {
    const url = new URL(value);
    return url.protocol === 'https:' && url.pathname === '/' && !url.search && !url.hash;
  }, 'SUPPORT_SITE_ORIGIN must be an HTTPS origin without a path.'),
});

export type SupportContacts = {
  whatsapp: string;
  email: string;
  hours: string;
  pages: { ru: string; kk: string; en: string };
};

/** Reads the support settings; an empty or missing variable falls back to the default. */
export function supportContacts(env: NodeJS.ProcessEnv = process.env): SupportContacts {
  const raw = Object.fromEntries(Object.entries(defaults).map(([key, value]) => [key, env[key]?.trim() || value]));
  const parsed = settings.safeParse(raw);
  if (!parsed.success) throw new Error(parsed.error.issues.map(issue => issue.message).join(' '));
  const { SUPPORT_WHATSAPP, SUPPORT_EMAIL, SUPPORT_HOURS, SUPPORT_SITE_ORIGIN } = parsed.data;
  const origin = new URL(SUPPORT_SITE_ORIGIN).origin;
  return {
    whatsapp: SUPPORT_WHATSAPP,
    email: SUPPORT_EMAIL,
    hours: SUPPORT_HOURS,
    pages: { ru: `${origin}/ru/support/`, kk: `${origin}/support/`, en: `${origin}/en/support/` },
  };
}
