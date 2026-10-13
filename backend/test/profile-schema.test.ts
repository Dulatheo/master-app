import assert from 'node:assert/strict';
import { test } from 'node:test';
import { dayRange, profileSchema } from '../src/schemas';

test('beauty onboarding accepts profiles without the removed work metadata and preserves photos', () => {
  const profile = {
    firstName: 'Test', lastName: '', email: '', dateOfBirth: null,
    city: '', region: '', address: '', apartment: '', floor: '', entrance: '', additionalInfo: '',
    timezone: 'Asia/Almaty', currency: 'KZT', services: [],
    hours: { weekdays: [0], start: 600, end: 1200, breakStart: 840, breakEnd: 900 },
    photos: { avatar: null, portfolio: [{ id: 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa', category: 'diploma' }] },
  };
  const parsed = profileSchema.parse(profile);
  assert.equal(parsed.specialization, null);
  assert.equal(parsed.experienceIndex, null);
  assert.deepEqual(parsed.photos, profile.photos);
  const legacy = profileSchema.parse({ ...profile, specialization: 'Old specialty', experienceIndex: 2 });
  assert.equal(legacy.specialization, 'Old specialty');
  assert.equal(legacy.experienceIndex, 2);
  // Region is optional for the new location picker; the removed portfolio may be omitted.
  const { region: _region, ...withoutRegion } = profile;
  const modern = profileSchema.parse({ ...withoutRegion, photos: { avatar: null } });
  assert.equal(modern.region, '');
  assert.deepEqual(modern.photos, { avatar: null, portfolio: [] });
});

test('per-weekday hours override the default range', () => {
  const base = { weekdays: [0, 1], start: 600, end: 1200, breakStart: 840, breakEnd: 900 };
  const parsed = profileSchema.innerType().shape.hours.parse({ ...base, days: [{ weekday: 1, start: 720, end: 960 }] });
  assert.deepEqual(dayRange(parsed, 0), { start: 600, end: 1200 });
  assert.deepEqual(dayRange(parsed, 1), { start: 720, end: 960 });
  assert.throws(() => profileSchema.innerType().shape.hours.parse({ ...base, days: [{ weekday: 1, start: 720, end: 960 }, { weekday: 1, start: 600, end: 700 }] }));
  assert.throws(() => profileSchema.innerType().shape.hours.parse({ ...base, days: [{ weekday: 7, start: 720, end: 960 }] }));
});


test('one address per day allows breaks and different addresses on other days', () => {
  const a = 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa';
  const b = 'bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb';
  const place = (id: string) => ({ id, name: '', city: 'Алматы', address: 'Улица', apartment: '', floor: '', entrance: '', additionalInfo: '' });
  const profile = {
    firstName: 'Test', lastName: '', email: '', dateOfBirth: null,
    city: '', region: '', address: '', apartment: '', floor: '', entrance: '', additionalInfo: '',
    timezone: 'Asia/Almaty', currency: 'KZT', services: [],
    hours: { weekdays: [0, 1], start: 600, end: 1200, breakStart: 840, breakEnd: 900 },
    workplaces: [place(a), place(b)], defaultWorkplaceId: a,
    workIntervals: [
      { id: a, weekday: 0, date: null, start: 600, end: 840, workplaceId: a },
      { id: b, weekday: 0, date: null, start: 900, end: 1200, workplaceId: a },
    ],
  };
  assert.equal(profileSchema.safeParse(profile).success, true);
  profile.workIntervals[1]!.workplaceId = b;
  assert.equal(profileSchema.safeParse(profile).success, false);
  profile.workIntervals[1]!.weekday = 1;
  assert.equal(profileSchema.safeParse(profile).success, true);
});
