import { z } from 'zod';

/**
 * Countries a master can work in. The country is owned by the server (`masters.country`) and is never
 * taken from a profile save: it decides the currency and the time zones a profile may use.
 */
export const countrySchema = z.enum(['KZ', 'US', 'CA']);
export type Country = z.infer<typeof countrySchema>;
export const defaultCountry: Country = 'KZ';

export type CountryRules = {
  currency: 'KZT' | 'USD' | 'CAD';
  /** Used when the profile has no allowed zone yet. */
  defaultTimezone: string;
  /** IANA zones a profile in this country may use. The first is not special; see `defaultTimezone`. */
  timezones: readonly string[];
  dialCode: '+7' | '+1';
  signIn: 'phone-code' | 'social';
  reminderChannel: 'whatsapp' | 'sms';
};

// The US and Canadian lists are the tz database's zones for each country (zone.tab), so the
// zone a phone reports is accepted without a time zone dependency.
const usZones = [
  'America/New_York', 'America/Detroit', 'America/Kentucky/Louisville', 'America/Kentucky/Monticello',
  'America/Indiana/Indianapolis', 'America/Indiana/Vincennes', 'America/Indiana/Winamac', 'America/Indiana/Marengo',
  'America/Indiana/Petersburg', 'America/Indiana/Vevay', 'America/Chicago', 'America/Indiana/Tell_City',
  'America/Indiana/Knox', 'America/Menominee', 'America/North_Dakota/Center', 'America/North_Dakota/New_Salem',
  'America/North_Dakota/Beulah', 'America/Denver', 'America/Boise', 'America/Phoenix', 'America/Los_Angeles',
  'America/Anchorage', 'America/Juneau', 'America/Sitka', 'America/Metlakatla', 'America/Yakutat', 'America/Nome',
  'America/Adak', 'Pacific/Honolulu',
] as const;
const caZones = [
  'America/St_Johns', 'America/Halifax', 'America/Glace_Bay', 'America/Moncton', 'America/Goose_Bay',
  'America/Blanc-Sablon', 'America/Toronto', 'America/Iqaluit', 'America/Atikokan', 'America/Winnipeg',
  'America/Resolute', 'America/Rankin_Inlet', 'America/Regina', 'America/Swift_Current', 'America/Edmonton',
  'America/Cambridge_Bay', 'America/Inuvik', 'America/Creston', 'America/Dawson_Creek', 'America/Fort_Nelson',
  'America/Whitehorse', 'America/Dawson', 'America/Vancouver',
] as const;

export const countries: Readonly<Record<Country, CountryRules>> = {
  // Kazakhstan keeps one zone for the whole country, as before.
  KZ: { currency: 'KZT', defaultTimezone: 'Asia/Almaty', timezones: ['Asia/Almaty'], dialCode: '+7', signIn: 'phone-code', reminderChannel: 'whatsapp' },
  US: { currency: 'USD', defaultTimezone: 'America/New_York', timezones: usZones, dialCode: '+1', signIn: 'social', reminderChannel: 'sms' },
  CA: { currency: 'CAD', defaultTimezone: 'America/Toronto', timezones: caZones, dialCode: '+1', signIn: 'social', reminderChannel: 'sms' },
};

/** A stored country, falling back to Kazakhstan for anything unexpected (the column is checked, so this is defensive). */
export function countryOf(value: unknown): Country {
  const parsed = countrySchema.safeParse(value);
  return parsed.success ? parsed.data : defaultCountry;
}

/**
 * The zone a profile in [country] keeps: the client's if the country allows it, else the stored one
 * if it is allowed, else the country's default. Released apps always send Asia/Almaty, so a master
 * outside Kazakhstan keeps their zone when such an app saves the profile.
 */
export function timezoneFor(country: Country, requested: string | undefined, stored: string | undefined): string {
  const { timezones, defaultTimezone } = countries[country];
  if (requested && timezones.includes(requested)) return requested;
  if (stored && timezones.includes(stored)) return stored;
  return defaultTimezone;
}
