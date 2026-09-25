import 'dotenv/config';
import { randomUUID } from 'node:crypto';
import { createInterface } from 'node:readline/promises';
import { stdin, stdout } from 'node:process';
import { DateTime } from 'luxon';

const api = `http://127.0.0.1:${process.env.PORT ?? 3000}/v1`;
const phone = '+77000000002'; // A separate, explicitly designated demo master.
const prompt = createInterface({ input: stdin, output: stdout });
let token;
async function request(path, method = 'GET', body) {
  const response = await fetch(api + path, {
    method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: body ? JSON.stringify(body) : undefined, signal: AbortSignal.timeout(10_000),
  });
  const result = await response.json();
  if (!response.ok) throw new Error(`${response.status}: ${result.message}`);
  return result;
}
try {
  console.log('Проверка MasterApp: API → PostgreSQL. Сервер должен работать в соседнем окне.');
  console.log(`Используется отдельный тестовый мастер ${phone}. Повторный запуск покажет сохранённые данные.`);
  await request('/health');
  const challenge = await request('/auth/request-code', 'POST', { phone });
  const code = (await prompt.question('1. Введите шестизначный код из окна npm run auth:start: ')).trim();
  const session = await request('/auth/verify', 'POST', { challengeId: challenge.challengeId, code });
  token = session.token;
  console.log('Вход выполнен. Токен сессии получен и используется автоматически.');
  let state = await request('/workspace');
  if (!state.master.profileComplete) {
    await request('/profile', 'PUT', {
      firstName: 'Тестовый', lastName: 'Мастер', email: '', dateOfBirth: null, specialization: 'Маникюр', experienceIndex: null,
      city: 'Алматы', region: '', address: '', apartment: '', floor: '', entrance: '', additionalInfo: '',
      timezone: 'Asia/Almaty', currency: 'KZT',
      services: [{ id: randomUUID(), name: 'Маникюр', minutes: 60, priceMinor: 700000 }],
      hours: { weekdays: [0, 1, 2, 3, 4, 5, 6], start: 600, end: 1200, breakStart: 840, breakEnd: 900 },
    });
    console.log('2. Профиль сохранён: Алматы, 10:00–20:00, перерыв 14:00–15:00, маникюр 7 000 ₸ / 60 минут.');
  } else console.log('2. Профиль уже есть в базе — прочитали его.');
  state = await request('/workspace');
  let client = state.clients.find(item => item.phone === '+77000000003');
  if (!client) {
    client = { id: randomUUID(), name: 'Тестовая клиентка', phone: '+77000000003', note: 'Пример для проверки сохранения' };
    await request('/clients', 'POST', { requestId: randomUUID(), client });
    console.log('3. Клиент сохранён в базе.');
  } else console.log('3. Клиент уже есть в базе — прочитали его.');
  const saved = state.events.find(item => item.clientId === client.id && item.kind === 'booking');
  if (!saved) {
    const service = state.master.profile.services[0];
    if (!service) throw new Error('Добавьте услугу в профиль перед созданием записи.');
    let start;
    for (let offset = 1; offset <= 14 && !start; offset++) {
      const day = DateTime.now().setZone('Asia/Almaty').plus({ days: offset }).toISODate();
      const available = await request(`/availability?day=${day}&minutes=${service.minutes}`);
      start = available.starts[0];
    }
    if (!start) throw new Error('На ближайшие 14 дней нет свободного окна. Измените график тестового мастера.');
    await request('/bookings', 'POST', { requestId: randomUUID(), client, services: [service], starts: [start], note: 'Проверка постоянного хранения', remindClient: false });
    console.log(`4. Запись сохранена: ${DateTime.fromISO(start).setZone('Asia/Almaty').toFormat('dd.MM.yyyy HH:mm')}.`);
  } else console.log('4. Ранее созданная запись найдена в базе. Новую не создаём.');
  state = await request('/workspace');
  console.log(`5. Повторное чтение с сервера: клиентов — ${state.clients.length}, событий календаря — ${state.events.length}.`);
  console.log('Готово. Перезапустите API и повторите npm run demo: профиль, клиент и запись останутся.');
} catch (error) {
  console.error(error.cause?.code === 'ECONNREFUSED' ? 'Сервер недоступен. Сначала выполните npm start в другом окне.' : error.message);
  process.exitCode = 1;
} finally {
  if (token) await request('/auth/session', 'DELETE').catch(() => {});
  prompt.close();
}
