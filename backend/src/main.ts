import { createApp } from './app';
import { configuration } from './config';
import { Database } from './database';
import { AuthService } from './auth';
import { ClientRemindersService } from './client-reminders';
import { WhatsAppWebhookService } from './whatsapp-webhook';

async function main() {
  const config = configuration();
  const app = await createApp();
  try {
    await app.get(Database).pool.query('SELECT name FROM schema_migrations LIMIT 1');
    await app.get(AuthService).health();
    await app.listen(config.port, config.host);
    app.get(ClientRemindersService).start();
  } catch (error) {
    await app.close();
    throw error;
  }
  console.log(`MasterApp API: ${config.publicOrigin ?? `http://${config.host}:${config.port}`}/v1/health`);
  console.log(app.get(ClientRemindersService).enabled ? 'WhatsApp reminders to clients: on.' : 'WhatsApp reminders to clients: off (WHATSAPP_REMINDER_TEMPLATE is not set).');
  console.log(app.get(WhatsAppWebhookService).enabled ? 'WhatsApp webhook: on.' : 'WhatsApp webhook: off (WHATSAPP_APP_SECRET is not set).');
  console.log(config.fixedTestAuth ? 'STAGING ONLY: any valid phone, fixed code 000000. Phone ownership is NOT verified.'
    : config.staging ? 'Staging: hosted Supabase Auth; access is limited to test participants.'
    : config.production ? (config.openSignIn ? 'Production: sign-in is open to every phone number.' : `Production: sign-in is limited to ${config.phones.length} allowlisted number(s).`)
    : 'Local development only. Authentication uses Supabase Auth. Run npm run auth:start in another terminal.');
}
main().catch(error => { console.error(error.message); process.exitCode = 1; });
