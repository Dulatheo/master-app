// Run interactively on the developer's Mac, never on Render or in CI.
// Uses the documented Supabase Management API; does not save or print credentials.
import { createInterface } from 'node:readline/promises';
import { Writable } from 'node:stream';

const project = 'wofsssommirmgsywnawc';
const config = {
  external_phone_enabled: true,
  sms_autoconfirm: false,
  sms_otp_length: 6,
  sms_otp_exp: 300,
  sms_test_otp: '',
  hook_send_sms_enabled: true,
  hook_send_sms_uri: 'pg-functions://postgres/public/masterapp_staging_sms',
};

async function main() {
  if (!process.stdin.isTTY || !process.stdout.isTTY) throw new Error('Run this script in your own interactive terminal.');
  console.log(`Настройка Phone + тестового SMS Hook для masterapp-staging (${project}).`);
  console.log('Сначала выполните backend/staging/sms-hook.sql в SQL Editor этого проекта.');
  console.log('Нужен Personal Access Token Supabase, НЕ publishable key и НЕ пароль базы.');
  const muted = new Writable({ write(_chunk, _encoding, callback) { callback(); } });
  const input = createInterface({ input: process.stdin, output: muted, terminal: true, historySize: 0 });
  input.on('SIGINT', () => { input.close(); process.stdout.write('\nОтменено.\n'); process.exit(130); });
  process.stdout.write('Вставьте Personal Access Token (ввод скрыт), затем Enter: ');
  let token;
  try { token = (await input.question('')).trim(); } finally { input.close(); process.stdout.write('\n'); }
  if (!token.startsWith('sbp_')) throw new Error('Ожидается Personal Access Token, начинающийся с sbp_.');
  const call = async (path, method = 'GET', body) => {
    const response = await fetch(`https://api.supabase.com/v1/projects/${project}${path}`, {
      method, redirect: 'error', signal: AbortSignal.timeout(30_000),
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: body ? JSON.stringify(body) : undefined,
    });
    // Management API responses may include provider secrets. Never print their bodies.
    if (!response.ok) throw new Error(`Supabase Management API: HTTP ${response.status}. Настройки не подтверждены; сообщите только этот статус.`);
    return response.json();
  };
  const details = await call('');
  if (details.name !== 'masterapp-staging') throw new Error('Имя проекта не masterapp-staging. Изменения остановлены.');
  await call('/config/auth', 'PATCH', config);
  const actual = await call('/config/auth');
  if (Object.entries(config).some(([key, value]) => actual[key] !== value && !(key === 'sms_test_otp' && actual[key] == null))) {
    throw new Error('Supabase не подтвердил все настройки. Проверьте Authentication → Hooks; не вводите фиктивные ключи Twilio.');
  }
  token = '';
  console.log('Готово: Phone включён, код проверяет Supabase, доставка направлена в тестовый Hook.');
  console.log('Теперь отзовите временный Personal Access Token в Supabase Account → Access Tokens.');
  console.log('Это подтверждение настроек. Первый вход ещё нужно проверить после запуска Render.');
}
main().catch(error => { console.error(error instanceof Error ? error.message : 'Не удалось настроить Auth.'); process.exitCode = 1; });
