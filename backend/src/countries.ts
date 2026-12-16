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
  /** The smallest step of an amount, in minor units: whole tenge in Kazakhstan, cents in the US and Canada. */
  moneyStep: 100 | 1;
  /** Used when the profile has no allowed zone yet. */
  defaultTimezone: string;
  /** IANA zones a profile in this country may use. The first is not special; see `defaultTimezone`. */
  timezones: readonly string[];
  dialCode: '+7' | '+1';
  signIn: 'phone-code' | 'social';
  reminderChannel: 'whatsapp' | 'sms';
};

// The US and Canadian lists are the tz database's zones for each country (zone.tab); with the aliases
// below, the zone a phone reports is accepted without a time zone dependency.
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

/**
 * The tz database's `backward` aliases for US and Canadian zones, to their canonical names. Phones and
 * browsers may still report these (Intl does not canonicalise all of them, e.g. America/Indianapolis),
 * and a zone is stored and matched under its canonical name.
 */
export const timezoneAliases: Readonly<Record<string, string>> = {
  'US/Eastern': 'America/New_York', 'US/Central': 'America/Chicago', 'US/Mountain': 'America/Denver',
  'US/Pacific': 'America/Los_Angeles', 'US/Alaska': 'America/Anchorage', 'US/Aleutian': 'America/Adak',
  'US/Hawaii': 'Pacific/Honolulu', 'US/Arizona': 'America/Phoenix', 'US/Michigan': 'America/Detroit',
  'US/East-Indiana': 'America/Indiana/Indianapolis', 'US/Indiana-Starke': 'America/Indiana/Knox',
  'America/Indianapolis': 'America/Indiana/Indianapolis', 'America/Fort_Wayne': 'America/Indiana/Indianapolis',
  'America/Knox_IN': 'America/Indiana/Knox', 'America/Louisville': 'America/Kentucky/Louisville',
  'America/Atka': 'America/Adak', 'America/Shiprock': 'America/Denver', 'Navajo': 'America/Denver',
  'Pacific/Johnston': 'Pacific/Honolulu',
  'Canada/Atlantic': 'America/Halifax', 'Canada/Central': 'America/Winnipeg', 'Canada/Eastern': 'America/Toronto',
  'Canada/Mountain': 'America/Edmonton', 'Canada/Newfoundland': 'America/St_Johns', 'Canada/Pacific': 'America/Vancouver',
  'Canada/Saskatchewan': 'America/Regina', 'Canada/Yukon': 'America/Whitehorse',
  'America/Montreal': 'America/Toronto', 'America/Nipigon': 'America/Toronto', 'America/Thunder_Bay': 'America/Toronto',
  'America/Rainy_River': 'America/Winnipeg', 'America/Yellowknife': 'America/Edmonton', 'America/Pangnirtung': 'America/Iqaluit',
  'America/Coral_Harbour': 'America/Atikokan',
};
const canonicalZone = (zone: string | undefined) => zone === undefined ? undefined : timezoneAliases[zone] ?? zone;

export const countries: Readonly<Record<Country, CountryRules>> = {
  // Kazakhstan keeps one zone for the whole country, as before.
  KZ: { currency: 'KZT', moneyStep: 100, defaultTimezone: 'Asia/Almaty', timezones: ['Asia/Almaty'], dialCode: '+7', signIn: 'phone-code', reminderChannel: 'whatsapp' },
  US: { currency: 'USD', moneyStep: 1, defaultTimezone: 'America/New_York', timezones: usZones, dialCode: '+1', signIn: 'social', reminderChannel: 'sms' },
  CA: { currency: 'CAD', moneyStep: 1, defaultTimezone: 'America/Toronto', timezones: caZones, dialCode: '+1', signIn: 'social', reminderChannel: 'sms' },
};

/** A stored country, falling back to Kazakhstan for anything unexpected (the column is checked, so this is defensive). */
export function countryOf(value: unknown): Country {
  const parsed = countrySchema.safeParse(value);
  return parsed.success ? parsed.data : defaultCountry;
}

/** [minor] rounded to the country's money step (half up, like Math.round): whole tenge in Kazakhstan, cents elsewhere. */
export function roundMoney(country: Country, minor: number): number {
  const step = countries[country].moneyStep;
  return Math.round(minor / step) * step;
}

/** A zone name as it may appear in SQL: letters, `_`, `-` and `/` only. */
const zoneName = /^[A-Za-z_]+(\/[A-Za-z_-]+)+$/;
/** Every zone some country allows (canonical names, as `timezoneFor` stores them). Trusted constants. */
const knownZones: ReadonlySet<string> = new Set(Object.values(countries).flatMap(rules => [...rules.timezones, rules.defaultTimezone]));
for (const zone of knownZones) if (!zoneName.test(zone)) throw new Error(`countries: bad zone ${zone}`);

/**
 * The zone a stored master's days and times are in: the profile's zone if it is one `countries.ts` knows
 * (any country's), else the country's default (Asia/Almaty for Kazakhstan, as before). A zone outside the
 * list (a hand-edited row, a typo, "UTC+5") is never used, so code and SQL cannot read it differently.
 * `masterTimezoneSql` is the same rule in SQL.
 */
export function masterTimezone(country: unknown, stored: unknown): string {
  return typeof stored === 'string' && knownZones.has(stored) ? stored : countries[countryOf(country)].defaultTimezone;
}

/**
 * `masterTimezone` in SQL, over the `masters` row aliased [alias] (a constant from code, never request data).
 * The zone list and the country defaults are constants from the table above, checked against `zoneName`,
 * so nothing but zone names reaches SQL.
 */
export function masterTimezoneSql(alias: string): string {
  if (!/^[a-z_]+$/.test(alias)) throw new Error('masterTimezoneSql: bad alias');
  return `CASE WHEN ${alias}.profile->>'timezone' IN (${knownZonesSql}) THEN ${alias}.profile->>'timezone' `
    + `ELSE CASE ${alias}.country ${countryDefaultZonesSql} ELSE '${countries[defaultCountry].defaultTimezone}' END END`;
}
const knownZonesSql = [...knownZones].map(zone => `'${zone}'`).join(',');
const countryDefaultZonesSql = Object.entries(countries).map(([country, rules]) => {
  if (!/^[A-Z]{2}$/.test(country)) throw new Error('countries: bad country code');
  return `WHEN '${country}' THEN '${rules.defaultTimezone}'`;
}).join(' ');

/**
 * The zone a profile in [country] keeps, by canonical name (see `timezoneAliases`): the client's if the
 * country allows it, else the stored one if it is allowed, else the country's default. Released apps
 * always send Asia/Almaty, so a master outside Kazakhstan keeps their zone when such an app saves the profile.
 */
export function timezoneFor(country: Country, requested: string | undefined, stored: string | undefined): string {
  const { timezones, defaultTimezone } = countries[country];
  for (const zone of [canonicalZone(requested), canonicalZone(stored)]) if (zone && timezones.includes(zone)) return zone;
  return defaultTimezone;
}
