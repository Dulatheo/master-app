import 'dotenv/config';
import { readFileSync } from 'node:fs';
import { Pool } from 'pg';
import { configuration } from '../dist/src/config.js';
import { updatePlatform, updatePolicySchema } from '../dist/src/app-updates.js';

const [action, argument] = process.argv.slice(2);
if (!['set', 'show', 'disable', 'template'].includes(action) || !argument || process.argv.length !== 4) {
  throw new Error('Usage: npm run app-updates -- set <file.json | -> | show <ios|android> | disable <ios|android> | template <ios|android>');
}
if (action === 'template') {
  const platform = updatePlatform.parse(argument);
  const strings = JSON.parse(readFileSync(new URL('../../localization/strings.json', import.meta.url), 'utf8'));
  const texts = mode => Object.fromEntries(['ru', 'kk', 'en'].map(language => [language, {
    title: strings[`appUpdate.${mode}Title`][language], message: strings[`appUpdate.${mode}Message`][language],
    update: strings['appUpdate.update'][language], skip: strings['appUpdate.skip'][language],
  }]));
  console.log(JSON.stringify({ platform, enabled: false, minimumVersion: '1.0.0', latestVersion: '1.1.0',
    storeUrl: platform === 'ios' ? 'https://apps.apple.com/app/id6830778345' : 'https://play.google.com/store/apps/details?id=me.jazu.app',
    required: texts('required'), optional: texts('optional'),
  }, null, 2));
} else {
  // Validate before opening a connection. There is deliberately no public write endpoint.
  // `set -` reads the policy from stdin, so a file on the host can be piped into the API container.
  const policy = action === 'set' ? updatePolicySchema.parse(JSON.parse(readFileSync(argument === '-' ? 0 : argument, 'utf8'))) : null;
  const platform = policy?.platform ?? updatePlatform.parse(argument);
  const pool = new Pool(configuration().databaseOptions);
  try {
    if (policy) {
      await pool.query('INSERT INTO app_update_policies(platform, policy) VALUES($1, $2) ON CONFLICT(platform) DO UPDATE SET policy = EXCLUDED.policy, updated_at = now()', [platform, JSON.stringify(policy)]);
      console.log(`Updated ${platform} policy (${policy.enabled ? 'enabled' : 'disabled'}).`);
    } else if (action === 'disable') {
      const result = await pool.query("UPDATE app_update_policies SET policy = jsonb_set(policy, '{enabled}', 'false'::jsonb), updated_at = now() WHERE platform = $1", [platform]);
      if (result.rowCount === 0) { console.error(`No ${platform} policy in this database; nothing was disabled.`); process.exitCode = 1; }
      else console.log(`Disabled ${platform} update prompts.`);
    } else {
      const result = await pool.query('SELECT policy FROM app_update_policies WHERE platform = $1', [platform]);
      console.log(JSON.stringify(result.rows[0]?.policy ?? null, null, 2));
    }
  } finally { await pool.end(); }
}
