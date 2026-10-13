import assert from 'node:assert/strict';
import { test } from 'node:test';
import { serviceSchema } from '../src/schemas';
import { colorServices, defaultServiceColor } from '../src/service-colors';

test('service colors validate, normalize, and preserve choices from older clients', () => {
  const service = { id: 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa', name: 'Стрижка', minutes: 30, priceMinor: 500000 };
  assert.equal(serviceSchema.parse({ ...service, color: '#be185d' }).color, '#BE185D');
  assert.equal(serviceSchema.safeParse({ ...service, color: 'red' }).success, false);
  assert.equal(defaultServiceColor(service.id), '#7C3AED');
  assert.equal(colorServices([service])[0]!.color, '#7C3AED');
  assert.equal(colorServices([service], [{ ...service, color: '#BE185D' }])[0]!.color, '#BE185D');
  assert.equal(colorServices([{ ...service, color: '#2563EB' }], [{ ...service, color: '#BE185D' }])[0]!.color, '#2563EB');
});
