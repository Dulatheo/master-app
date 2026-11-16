import assert from 'node:assert/strict';
import { test } from 'node:test';
import { compareAppVersions, updatePolicySchema, updateForVersion, AppUpdatesService, POLICY_CACHE_MS } from '../src/app-updates';
import { Database } from '../src/database';
const copy = { title: 'Update', message: 'Please update', update: 'Update', skip: 'Skip' };
const texts = { ru: copy, kk: copy, en: copy };
const policy = updatePolicySchema.parse({ platform: 'ios', enabled: true, minimumVersion: '1.0.1', latestVersion: '1.1.0', storeUrl: 'https://apps.apple.com/app/id123456', required: texts, optional: texts });
test('numeric version ordering and update boundaries', () => {
  assert.equal(compareAppVersions('1.10.0', '1.9.9'), 1);
  assert.equal(compareAppVersions('2.0.0', '1.99.99'), 1);
  assert.equal(updateForVersion(policy, '1.0.0').update?.mode, 'required');
  assert.equal(updateForVersion(policy, '1.0.1').update?.mode, 'optional');
  assert.equal(updateForVersion(policy, '1.1.0').update, null);
  assert.equal(updateForVersion(policy, '2.0.0').update, null);
  assert.equal(updateForVersion({...policy, enabled: false}, '1.0.0').update, null);
});
test('reject invalid policies and unsafe destinations', () => {
  for (const storeUrl of ['http://apps.apple.com/app/id123', 'https://evil.example/app/id123', 'https://user:pass@apps.apple.com/app/id123']) {
    assert.equal(updatePolicySchema.safeParse({...policy, storeUrl}).success, false);
  }
  assert.equal(updatePolicySchema.safeParse({...policy, minimumVersion: '2.0.0'}).success, false);
  assert.throws(() => compareAppVersions('1.0', '1.0.0'));
  assert.throws(() => compareAppVersions('01.0.0', '1.0.0'));
});
test('public configuration validates query before database access and isolates platforms', async () => {
  let calls = 0;
  const db = { pool: { query: async (_sql: string, values: string[]) => { calls++; assert.deepEqual(values, ['ios']); return {rows: [{policy}]}; } } } as unknown as Database;
  const service = new AppUpdatesService(db);
  await assert.rejects(service.configuration({platform: 'ios', version: '1.0'}));
  await assert.rejects(service.configuration({platform: 'web', version: '1.0.0'}));
  assert.equal(calls, 0);
  // A parameter this server does not know is ignored, so newer clients still get an answer.
  assert.equal((await service.configuration({platform:'ios',version:'1.0.0',build:'42'})).update?.mode, 'required');
});
test('policy reads are cached for a short time and failures are retried', async () => {
  let clock = 0;
  let calls = 0;
  let fail = true;
  const db = { pool: { query: async () => { calls++; if (fail) throw new Error('down'); return {rows: [{policy}]}; } } } as unknown as Database;
  const service = new AppUpdatesService(db);
  service.now = () => clock;
  await assert.rejects(service.configuration({platform: 'ios', version: '1.0.0'}));
  fail = false;
  assert.equal((await service.configuration({platform: 'ios', version: '1.0.0'})).update?.mode, 'required');
  assert.equal((await service.configuration({platform: 'ios', version: '1.0.1'})).update?.mode, 'optional');
  assert.equal(calls, 2);
  clock = POLICY_CACHE_MS + 1;
  await service.configuration({platform: 'ios', version: '1.0.0'});
  assert.equal(calls, 3);
});
