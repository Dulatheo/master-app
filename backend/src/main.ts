import { createApp } from './app';
import { configuration } from './config';
import { Database } from './database';

async function main() {
  const config = configuration();
  const app = await createApp();
  try {
    await app.get(Database).pool.query('SELECT name FROM schema_migrations LIMIT 1');
    await app.listen(config.port, config.host);
  } catch (error) {
    await app.close();
    throw error;
  }
  console.log(`MasterApp API: http://${config.host}:${config.port}/v1/health`);
  console.log('Local development only. Test codes appear in this console. No SMS costs.');
}
main().catch(error => { console.error(error.message); process.exitCode = 1; });
