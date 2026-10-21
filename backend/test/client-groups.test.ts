import assert from 'node:assert/strict';
import { test } from 'node:test';
import { clientGroupCounts, clientGroupOf, clientGroupSettingsSchema, defaultClientGroups as d } from '../src/client-groups';

const today = '2026-10-21';
const ago = (days: number) => new Date(Date.parse(today + 'T00:00:00Z') - days * 86_400_000).toISOString().slice(0, 10);

test('a client belongs to one group: long ago, then regular, then new', () => {
  assert.equal(clientGroupOf([], today, d), null);
  assert.equal(clientGroupOf([ago(30)], today, d), 'new'); // Inclusive: exactly 30 days.
  assert.equal(clientGroupOf([ago(31)], today, d), null);
  assert.equal(clientGroupOf([ago(60)], today, d), null); // Exactly 60 days is not yet long ago.
  assert.equal(clientGroupOf([ago(61)], today, d), 'lapsed');
  assert.equal(clientGroupOf([ago(5), ago(20), ago(90)], today, d), 'regular'); // Window is inclusive.
  assert.equal(clientGroupOf([ago(5), ago(20), ago(91)], today, d), null); // Two in 90 days, first visit too old to be new.
  assert.equal(clientGroupOf([ago(2), ago(10), ago(20)], today, d), 'regular'); // Regular wins over new.
  assert.equal(clientGroupOf([ago(62), ago(70), ago(80)], today, d), 'lapsed'); // Long ago wins over regular.
  assert.equal(clientGroupOf([ago(0)], today, d), 'new');
});

test('counts leave blocked clients out of the groups', () => {
  const counts = clientGroupCounts([
    { blocked: false, visitDays: [ago(3)] },
    { blocked: false, visitDays: [] },
    { blocked: true, visitDays: [ago(3)] },
    { blocked: false, visitDays: [ago(100)] },
  ], today, d);
  assert.deepEqual(counts, { all: 3, new: 1, regular: 0, lapsed: 1, blocked: 1 });
});

test('thresholds stay within their ranges and long ago exceeds new', () => {
  assert.ok(clientGroupSettingsSchema.safeParse(d).success);
  assert.ok(!clientGroupSettingsSchema.safeParse({ ...d, newDays: 6 }).success);
  assert.ok(!clientGroupSettingsSchema.safeParse({ ...d, regularVisits: 13 }).success);
  assert.ok(!clientGroupSettingsSchema.safeParse({ ...d, regularDays: 366 }).success);
  assert.ok(!clientGroupSettingsSchema.safeParse({ ...d, newDays: 60, lapsedDays: 60 }).success);
  assert.ok(!clientGroupSettingsSchema.safeParse({ ...d, extra: 1 }).success);
});
