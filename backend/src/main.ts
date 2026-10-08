import { createApp } from './app';
import { configuration } from './config';
import { Database } from './database';
import { SupabaseAuth } from './supabase-auth';

async function main() {
  const config = configuration();
  const app = await createApp();
  try {
    await app.get(Database).pool.query('SELECT name FROM schema_migrations LIMIT 1');
    await app.get(SupabaseAuth).health();
    await app.listen(config.port, config.host);
  } catch (error) {
    await app.close();
    throw error;
  }
  console.log(`MasterApp API: ${config.publicOrigin ?? `http://${config.host}:${config.port}`}/v1/health`);
  console.log(config.staging ? 'Staging: hosted Supabase Auth; access is limited to test participants.'
    : 'Local development only. Authentication uses Supabase Auth. Run npm run auth:start in another terminal.');
}
main().catch(error => { console.error(error.message); process.exitCode = 1; });
