import 'dotenv/config';
import { mkdtemp, writeFile, readFile, readdir, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { randomUUID } from 'node:crypto';
import { spawn } from 'node:child_process';
import pg from 'pg';
import sharp from 'sharp';
import { createApp } from '../dist/src/app.js';
import { Database } from '../dist/src/database.js';
import { testGoTrue } from '../dist/test/gotrue.js';

const root = resolve('..');
const work = await mkdtemp(resolve(tmpdir(), 'masterapp-android-test-'));
const schema = `test_${randomUUID().replaceAll('-', '')}`;
const admin = new pg.Pool({ connectionString: process.env.DATABASE_URL });
let app;
let gotrue;
let createdSchema = false;
try {
  gotrue = await testGoTrue();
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
  const photoPath = resolve(work, 'photo.jpg');
  await writeFile(codePath, JSON.stringify(Object.fromEntries(gotrue.codes)), { mode: 0o600 });
  await sharp({ create: { width: 40, height: 30, channels: 3, background: '#0f9e72' } }).jpeg().toFile(photoPath);
  app = await createApp({ database: new Database({ options: `-c search_path=${schema},public` }), quiet: true });
  await app.listen(0, '127.0.0.1');
  const apiUrl = `${await app.getUrl()}/v1`;
  await new Promise((resolveRun, reject) => {
    const child = spawn(process.platform === 'win32' ? 'gradlew.bat' : './gradlew', [':core:test', '--console=plain'], {
      cwd: resolve(root, 'android'), stdio: 'inherit',
      env: { ...process.env, MASTERAPP_TEST_URL: apiUrl, MASTERAPP_TEST_CODE_PATH: codePath, MASTERAPP_TEST_PHOTO_PATH: photoPath },
    });
    const timer = setTimeout(() => { child.kill('SIGTERM'); reject(new Error('Android integration test timed out')); }, 300000);
    child.on('error', error => { clearTimeout(timer); reject(error); });
    child.on('exit', code => { clearTimeout(timer); code === 0 ? resolveRun() : reject(new Error(`Gradle exited with ${code}`)); });
  });
} finally {
  if (app) await app.close();
  if (createdSchema) await admin.query(`DROP SCHEMA ${schema} CASCADE`);
  await admin.end();
  if (gotrue) await gotrue.close();
  await rm(work, { recursive: true, force: true });
}
