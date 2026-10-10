import { configuration } from '../dist/src/config.js';

if (!configuration().staging) throw new Error('start:staging requires APP_ENV=staging.');
// Free Render services have no pre-deploy command. Migrations are transactional
// and serialized by a PostgreSQL advisory lock, including concurrent restarts.
await import('./migrate.mjs');
await import('../dist/src/main.js');
