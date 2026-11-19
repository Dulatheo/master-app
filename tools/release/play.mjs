#!/usr/bin/env node
// Google Play Developer API client for the release workflow. Node 22, no dependencies.
//
//   node tools/release/play.mjs next-version-code
//       Prints the highest versionCode ever uploaded for the app, plus one.
//   node tools/release/play.mjs upload <bundle.aab> <track> <status> <release name>
//       Uploads the bundle and puts it on the track (production, alpha, ...) with the status
//       (draft or completed), in one edit.
//
// Environment: PLAY_SERVICE_ACCOUNT_JSON (the service account key JSON), PLAY_PACKAGE_NAME.
import { createSign } from 'node:crypto';
import { readFile } from 'node:fs/promises';

const API = 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications';
const UPLOAD_API = 'https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications';
const SCOPE = 'https://www.googleapis.com/auth/androidpublisher';

function fail(message) {
  console.error(`play: ${message}`);
  process.exit(1);
}

function requireEnv(name) {
  const value = process.env[name];
  if (!value) fail(`${name} is not set.`);
  return value;
}

const base64url = (input) => Buffer.from(input).toString('base64url');

async function accessToken() {
  let key;
  try {
    key = JSON.parse(requireEnv('PLAY_SERVICE_ACCOUNT_JSON'));
  } catch {
    fail('PLAY_SERVICE_ACCOUNT_JSON is not valid JSON.');
  }
  if (!key.client_email || !key.private_key) fail('The service account key has no client_email or private_key.');
  const tokenUri = key.token_uri || 'https://oauth2.googleapis.com/token';
  const now = Math.floor(Date.now() / 1000);
  const unsigned = `${base64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }))}.${base64url(
    JSON.stringify({ iss: key.client_email, scope: SCOPE, aud: tokenUri, iat: now, exp: now + 3600 }),
  )}`;
  const signature = createSign('RSA-SHA256').update(unsigned).sign(key.private_key).toString('base64url');
  const response = await fetch(tokenUri, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion: `${unsigned}.${signature}`,
    }),
  });
  if (!response.ok) fail(`Google sign-in failed with HTTP ${response.status}: ${await response.text()}`);
  return (await response.json()).access_token;
}

function client(token, packageName) {
  const app = `${API}/${encodeURIComponent(packageName)}`;
  return async function call(method, path, { body, contentType, upload = false } = {}) {
    const url = `${upload ? `${UPLOAD_API}/${encodeURIComponent(packageName)}` : app}${path}`;
    const headers = { Authorization: `Bearer ${token}` };
    if (body !== undefined) headers['Content-Type'] = contentType ?? 'application/json';
    const response = await fetch(url, {
      method,
      headers,
      body: body === undefined ? undefined : contentType ? body : JSON.stringify(body),
    });
    const text = await response.text();
    if (!response.ok) fail(`${method} ${path} failed with HTTP ${response.status}: ${text}`);
    return text ? JSON.parse(text) : {};
  };
}

async function nextVersionCode(call) {
  const edit = await call('POST', '/edits', { body: {} });
  try {
    const { bundles = [] } = await call('GET', `/edits/${edit.id}/bundles`);
    const { apks = [] } = await call('GET', `/edits/${edit.id}/apks`);
    const codes = [...bundles, ...apks].map((item) => Number(item.versionCode)).filter(Number.isInteger);
    return Math.max(0, ...codes) + 1;
  } finally {
    await call('DELETE', `/edits/${edit.id}`);
  }
}

async function upload(call, bundlePath, track, status, releaseName) {
  if (!['draft', 'completed'].includes(status)) fail(`Unknown release status "${status}".`);
  const bundle = await readFile(bundlePath);
  const edit = await call('POST', '/edits', { body: {} });
  const uploaded = await call('POST', `/edits/${edit.id}/bundles?uploadType=media`, {
    upload: true,
    body: bundle,
    contentType: 'application/octet-stream',
  });
  console.log(`play: uploaded versionCode ${uploaded.versionCode}`);
  await call('PUT', `/edits/${edit.id}/tracks/${encodeURIComponent(track)}`, {
    body: {
      track,
      releases: [{ name: releaseName, versionCodes: [String(uploaded.versionCode)], status }],
    },
  });
  await call('POST', `/edits/${edit.id}:commit`);
  console.log(`play: released ${releaseName} to the ${track} track as ${status}`);
}

const [command, ...args] = process.argv.slice(2);
const call = client(await accessToken(), requireEnv('PLAY_PACKAGE_NAME'));
if (command === 'next-version-code' && args.length === 0) {
  console.log(await nextVersionCode(call));
} else if (command === 'upload' && args.length === 4) {
  await upload(call, ...args);
} else {
  fail('usage: play.mjs next-version-code | upload <bundle.aab> <track> <draft|completed> <release name>');
}
