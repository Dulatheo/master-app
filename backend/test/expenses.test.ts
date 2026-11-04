import assert from 'node:assert/strict';
import { test } from 'node:test';
import { occurrenceIn } from '../src/expenses';

test('a monthly expense occurs on its day, the last day of a shorter month, and not before it started or after its stop month', () => {
  const rent = { spentOn: '2024-01-31', repeatMonthly: true, stoppedOn: null };
  assert.equal(occurrenceIn(rent, '2024-01-01'), '2024-01-31');
  assert.equal(occurrenceIn(rent, '2024-02-01'), '2024-02-29'); // Leap year.
  assert.equal(occurrenceIn(rent, '2025-02-01'), '2025-02-28');
  assert.equal(occurrenceIn(rent, '2024-04-01'), '2024-04-30');
  assert.equal(occurrenceIn(rent, '2023-12-01'), null);
  const stopped = { ...rent, stoppedOn: '2024-03-03' };
  assert.equal(occurrenceIn(stopped, '2024-03-01'), '2024-03-31'); // The stop month keeps its occurrence.
  assert.equal(occurrenceIn(stopped, '2024-04-01'), null);
});

test('a one-off expense occurs only in its own month', () => {
  const lamp = { spentOn: '2024-11-03', repeatMonthly: false, stoppedOn: null };
  assert.equal(occurrenceIn(lamp, '2024-11-01'), '2024-11-03');
  assert.equal(occurrenceIn(lamp, '2024-12-01'), null);
  assert.equal(occurrenceIn(lamp, '2023-11-01'), null);
});
