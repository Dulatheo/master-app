import 'dotenv/config';
import { mkdtemp, mkdir, writeFile, readFile, readdir, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { randomUUID } from 'node:crypto';
import { spawn } from 'node:child_process';
import pg from 'pg';
import sharp from 'sharp';
import { createApp } from '../dist/src/app.js';
import { Database } from '../dist/src/database.js';
import { testGoTrue } from '../dist/test/gotrue.js';

if (process.platform !== 'darwin') throw new Error('This integration test requires macOS with Xcode.');
const root = resolve('..');
const work = await mkdtemp(resolve(tmpdir(), 'masterapp-ios-test-'));
const schema = `test_${randomUUID().replaceAll('-', '')}`;
const admin = new pg.Pool({ connectionString: process.env.DATABASE_URL });
let app;
const gotrue = await testGoTrue();
let createdSchema = false;
async function run(command, args, env = {}) {
  await new Promise((resolve, reject) => {
    const child = spawn(command, args, { cwd: root, stdio: 'inherit', env: { ...process.env, ...env } });
    const timer = setTimeout(() => { child.kill('SIGTERM'); reject(new Error(`${command} timed out`)); }, 120000);
    child.on('error', error => { clearTimeout(timer); reject(error); });
    child.on('exit', code => { clearTimeout(timer); code === 0 ? resolve() : reject(new Error(`${command} exited with ${code}`)); });
  });
}
try {
  const bundle = resolve(work, 'MasterAppTests.app/Contents');
  await mkdir(resolve(bundle, 'MacOS'), { recursive: true });
  await mkdir(resolve(bundle, 'Resources/en.lproj'), { recursive: true });
  const translations = JSON.parse(await readFile(resolve(root, 'localization/strings.json'), 'utf8'));
  await writeFile(resolve(bundle, 'Resources/en.lproj/Localizable.strings'), Object.entries(translations).map(([key, value]) => `${JSON.stringify(key)} = ${JSON.stringify(value.en)};`).join('\n'));
  await writeFile(resolve(bundle, 'Info.plist'), '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>me.jazu.app.integration-tests</string><key>CFBundleExecutable</key><string>MasterAppTests</string><key>CFBundleDevelopmentRegion</key><string>en</string></dict></plist>');
  const binary = resolve(bundle, 'MacOS/MasterAppTests');
  const photoPath = resolve(work, 'photo.jpg');
  await sharp({ create: { width: 40, height: 30, channels: 3, background: '#5da282' } }).jpeg().toFile(photoPath);
  const files = (await readFile(resolve(root, 'ios/MasterApp/Tests/host-test-sources.txt'), 'utf8')).split('\n')
    .map(line => line.trim()).filter(line => line && !line.startsWith('#'));
  await run('swiftc', ['-D', 'DEBUG', '-module-cache-path', resolve(work, 'modules'), ...files.map(file => `ios/MasterApp/MasterApp/${file}`), 'ios/MasterApp/Tests/Support/SuccessBanner.swift', 'ios/MasterApp/Tests/BackendIntegrationTests.swift', '-o', binary]);
  await admin.query(`CREATE SCHEMA ${schema}`);
  createdSchema = true;
  const setup = await admin.connect();
  try {
    await setup.query(`SET search_path=${schema},public`);
    for (const migration of (await readdir('migrations')).filter(name => name.endsWith('.sql')).sort()) {
      await setup.query(await readFile(`migrations/${migration}`, 'utf8'));
    }
  } finally { setup.release(); }
  const codePath = resolve(work, 'test-codes.json');
  await writeFile(codePath, JSON.stringify(Object.fromEntries(gotrue.codes)), { mode: 0o600 });
  const database = new Database({ options: `-c search_path=${schema},public` });
  app = await createApp({ database, quiet: true });
  await app.listen(0, '127.0.0.1');
  await run(binary, [], { MASTERAPP_TEST_URL: `${await app.getUrl()}/v1`, MASTERAPP_TEST_CODE_PATH: codePath, MASTERAPP_TEST_PHOTO_PATH: photoPath });
  await run('swiftc', ['-D', 'DEBUG', '-module-cache-path', resolve(work, 'modules'), ...files.map(file => `ios/MasterApp/MasterApp/${file}`), 'ios/MasterApp/Tests/Support/SuccessBanner.swift', 'ios/MasterApp/Tests/BackendTransportTests.swift', '-o', binary]);
  await run(binary, [], { TZ: 'America/Los_Angeles' });
  for (const test of ['AuthSessionTests', 'PushCenterTests', 'RegistrationFlowTests', 'BookingSettingsStoreTests', 'NotificationsStoreTests', 'HistoryStoreTests', 'ExpensesViewModelTests', 'ReportsViewModelTests', 'BookingsStoreTests', 'AppointmentHistoryTests', 'AppointmentCancellationTests', 'BookingCalendarTests', 'ScheduleCalendarLayoutTests', 'HTTPDebugLogTests', 'FreeSlotsTests', 'ScheduleStoreTests', 'NewAppointmentFlowTests', 'TimelineCreateTests']) {
    await run('swiftc', ['-D', 'DEBUG', '-module-cache-path', resolve(work, 'modules'), ...files.map(file => `ios/MasterApp/MasterApp/${file}`),
      'ios/MasterApp/Tests/Support/SuccessBanner.swift', 'ios/MasterApp/MasterApp/Features/Schedule/ScheduleCalendarLayout.swift', `ios/MasterApp/Tests/${test}.swift`, '-o', binary]);
    await run(binary, [], { TZ: 'Asia/Almaty' });
  }
} finally {
  if (app) await app.close();
  if (createdSchema) await admin.query(`DROP SCHEMA ${schema} CASCADE`);
  await admin.end();
  await gotrue.close();
  // Only this runner's temporary directory and random schema are removed.
  await rm(work, { recursive: true, force: true });
}
