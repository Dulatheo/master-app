import assert from 'node:assert/strict';
import { test } from 'node:test';
import { busySlotStart, ReportVisit, summarizeVisits } from '../src/reports';

const visit = (overrides: Partial<ReportVisit> = {}): ReportVisit => ({
  status: 'scheduled', weekday: 0, hour: 10, netMinor: 500_000,
  services: [{ name: 'Маникюр', priceMinor: 500_000, color: '#BE185D' }], ...overrides,
});

test('busy slots follow the design and keep hours outside it', () => {
  assert.deepEqual([10, 12, 13, 16, 18, 19, 21].map(busySlotStart), [10, 10, 13, 16, 16, 19, 19]);
  assert.deepEqual([9, 7, 1, 22, 23, 0].map(busySlotStart), [7, 7, 1, 22, 22, 22]);
});

test('income, average check and no-show losses count only their own visits', () => {
  const { incomeMinor, visits } = summarizeVisits([
    visit({ netMinor: 500_000 }), visit({ netMinor: 700_100 }),
    visit({ status: 'no_show', netMinor: 300_000 }), visit({ status: 'cancelled', netMinor: 900_000 }),
  ], 'KZ');
  assert.equal(incomeMinor, 1_200_100);
  assert.deepEqual(visits, { done: 2, cancelled: 1, noShow: 1, averageMinor: 600_100, noShowLossMinor: 300_000 });
});

test('the average check is whole tenge and an empty month has none', () => {
  assert.equal(summarizeVisits([visit({ netMinor: 100_000 }), visit({ netMinor: 100_100 }), visit({ netMinor: 100_100 })], 'KZ').visits.averageMinor, 100_100);
  const empty = summarizeVisits([], 'KZ');
  assert.deepEqual([empty.incomeMinor, empty.visits.averageMinor, empty.load.busiest, empty.topServices], [0, 0, null, []]);
  assert.deepEqual(empty.load.weekdays, [0, 0, 0, 0, 0, 0, 0]);
});

test('load counts done visits by weekday and names the fullest slot', () => {
  const { load } = summarizeVisits([
    visit({ weekday: 5, hour: 16 }), visit({ weekday: 5, hour: 18 }), visit({ weekday: 4, hour: 16 }),
    visit({ weekday: 5, hour: 10 }), visit({ status: 'no_show', weekday: 0, hour: 16 }),
  ], 'KZ');
  assert.deepEqual(load.weekdays, [0, 0, 0, 0, 1, 3, 0]);
  assert.deepEqual(load.busiest, { weekday: 5, startHour: 16, endHour: 19 });
});

test('a tie goes to the earliest day and time, and a late slot wraps past midnight', () => {
  assert.deepEqual(summarizeVisits([visit({ weekday: 3, hour: 16 }), visit({ weekday: 1, hour: 19 }), visit({ weekday: 1, hour: 10 })], 'KZ').load.busiest,
    { weekday: 1, startHour: 10, endHour: 13 });
  assert.deepEqual(summarizeVisits([visit({ hour: 23 })], 'KZ').load.busiest, { weekday: 0, startHour: 22, endHour: 1 });
});

test('top services are grouped by name, before discounts, largest first, at most five', () => {
  const named = (name: string, priceMinor: number, color?: string) => ({ name, priceMinor, ...(color ? { color } : {}) });
  const { topServices } = summarizeVisits([
    visit({ netMinor: 100_000, services: [named('Стрижка', 600_000, '#111111'), named('Укладка', 200_000)] }),
    visit({ services: [named('Стрижка', 600_000, '#222222')] }),
    visit({ services: [named('Кератин', 2_500_000)] }),
    ...['А', 'Б', 'В', 'Г'].map(name => visit({ services: [named(name, 100_000)] })),
  ], 'KZ');
  assert.deepEqual(topServices.map(row => [row.name, row.count, row.totalMinor]),
    [['Кератин', 1, 2_500_000], ['Стрижка', 2, 1_200_000], ['Укладка', 1, 200_000], ['А', 1, 100_000], ['Б', 1, 100_000]]);
  assert.equal(topServices[1]!.color, '#222222'); // The latest visit's color.
  assert.equal(topServices[0]!.color, null);
});
