import 'dotenv/config';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { test } from 'node:test';
import { INestApplication } from '@nestjs/common';
import { createApp } from '../src/app';
import { validWebhookSignature, WhatsAppWebhookConfig, whatsappWebhookConfiguration, webhookChallenge, WhatsAppWebhookService } from '../src/whatsapp-webhook';

// Fake values built at run time, so no secret-shaped literal sits in the repository.
const config: WhatsAppWebhookConfig = { verifyToken: 'a'.repeat(64), appSecret: 'test'.repeat(8) };
const sign = (body: string, secret = config.appSecret) => 'sha256=' + createHmac('sha256', secret).update(body).digest('hex');
/** A button tap as Meta sends it; the number and names are test data. */
const update = JSON.stringify({ object: 'whatsapp_business_account', entry: [{ id: '102290129340398', changes: [{ field: 'messages', value: {
  messaging_product: 'whatsapp', metadata: { display_phone_number: '77000000000', phone_number_id: '123456789012345' },
  messages: [{ from: '77011234567', id: 'wamid.test', timestamp: '1763460000', type: 'button', button: { payload: 'confirm', text: 'Подтвердить' } }],
} }] }] });

test('webhook configuration: off without the app secret, the verify token required with it', () => {
  assert.equal(whatsappWebhookConfiguration({}), null);
  // make-env.sh generates the token up front: a token alone keeps the webhook off.
  assert.equal(whatsappWebhookConfiguration({ WHATSAPP_WEBHOOK_VERIFY_TOKEN: config.verifyToken }), null);
  assert.deepEqual(whatsappWebhookConfiguration({ WHATSAPP_APP_SECRET: ` ${config.appSecret} `, WHATSAPP_WEBHOOK_VERIFY_TOKEN: config.verifyToken }), config);
  assert.throws(() => whatsappWebhookConfiguration({ WHATSAPP_APP_SECRET: config.appSecret }), /WHATSAPP_WEBHOOK_VERIFY_TOKEN/);
  assert.throws(() => whatsappWebhookConfiguration({ WHATSAPP_APP_SECRET: config.appSecret, WHATSAPP_WEBHOOK_VERIFY_TOKEN: 'short' }), /WHATSAPP_WEBHOOK_VERIFY_TOKEN/);
  assert.throws(() => whatsappWebhookConfiguration({ WHATSAPP_APP_SECRET: 'not a secret', WHATSAPP_WEBHOOK_VERIFY_TOKEN: config.verifyToken }), /WHATSAPP_APP_SECRET/);
});

test('verification: the challenge only for our token and mode subscribe', () => {
  const query = { 'hub.mode': 'subscribe', 'hub.verify_token': config.verifyToken, 'hub.challenge': '1158201444' };
  assert.equal(webhookChallenge(config, query), '1158201444');
  assert.equal(webhookChallenge(config, { ...query, 'hub.verify_token': 'b'.repeat(64) }), null);
  assert.equal(webhookChallenge(config, { ...query, 'hub.verify_token': '' }), null);
  assert.equal(webhookChallenge(config, { ...query, 'hub.mode': 'unsubscribe' }), null);
  assert.equal(webhookChallenge(config, { ...query, 'hub.challenge': '<script>' }), null);
  assert.equal(webhookChallenge(config, { ...query, 'hub.verify_token': [config.verifyToken] }), null);
  assert.equal(webhookChallenge(config, {}), null);
});

test('signature: HMAC-SHA256 of the exact body with the app secret', () => {
  const body = Buffer.from(update);
  assert.equal(validWebhookSignature(config.appSecret, sign(update), body), true);
  assert.equal(validWebhookSignature(config.appSecret, sign(update).toUpperCase().replace('SHA256=', 'sha256='), body), true);
  assert.equal(validWebhookSignature(config.appSecret, sign(update, 'f'.repeat(32)), body), false);
  assert.equal(validWebhookSignature(config.appSecret, sign(update), Buffer.from(update + ' ')), false);
  assert.equal(validWebhookSignature(config.appSecret, undefined, body), false);
  assert.equal(validWebhookSignature(config.appSecret, 'sha1=abc', body), false);
  assert.equal(validWebhookSignature(config.appSecret, 'sha256=' + 'z'.repeat(64), body), false);
});

test('updates: the changes of a signed update; another shape is accepted and ignored', () => {
  const service = new WhatsAppWebhookService(config);
  const changes = service.receive(sign(update), Buffer.from(update));
  assert.equal(changes.length, 1);
  assert.equal(changes[0]!.field, 'messages');
  const other = JSON.stringify({ object: 'page', entry: [] });
  assert.deepEqual(service.receive(sign(other), Buffer.from(other)), []);
  assert.throws(() => service.receive(sign('not json'), Buffer.from('not json')), /JSON/);
  assert.throws(() => service.receive(undefined, Buffer.from(update)), /signature/);
});

async function withApp(webhook: WhatsAppWebhookConfig | null, run: (url: string) => Promise<void>) {
  process.env.NODE_ENV = 'test';
  const app: INestApplication = await createApp({ quiet: true, pushTransports: [], reminderSender: null, googlePlay: null, whatsappWebhook: webhook });
  try {
    await app.listen(0, '127.0.0.1');
    await run(`${await app.getUrl()}/v1/whatsapp/webhook`);
  } finally { await app.close(); }
}

test('HTTP: Meta verifies the callback URL and posts signed updates', async () => {
  await withApp(config, async url => {
    const verify = (token: string) => fetch(`${url}?hub.mode=subscribe&hub.verify_token=${token}&hub.challenge=1158201444`);
    const verified = await verify(config.verifyToken);
    assert.equal(verified.status, 200);
    assert.match(verified.headers.get('content-type') ?? '', /^text\/plain/);
    assert.equal(await verified.text(), '1158201444');
    assert.equal((await verify('b'.repeat(64))).status, 403);

    const post = (body: string, signature?: string, type = 'application/json') => fetch(url, { method: 'POST', body,
      headers: { 'Content-Type': type, ...(signature ? { 'X-Hub-Signature-256': signature } : {}) } });
    assert.equal((await post(update, sign(update))).status, 200);
    // Re-serialised JSON is not what Meta signed.
    assert.equal((await post(JSON.stringify(JSON.parse(update), null, 1), sign(update))).status, 401);
    assert.equal((await post(update)).status, 401);
    assert.equal((await post(update, sign(update, 'f'.repeat(32)))).status, 401);
    assert.equal((await post(update, sign(update), 'text/plain')).status, 400);
  });
});

test('HTTP: a malformed "Write to the master" link gets the page, not a redirect', async () => {
  await withApp(null, async url => {
    const response = await fetch(url.replace('/v1/whatsapp/webhook', '/c/%3Cscript%3E'), { redirect: 'manual' });
    assert.equal(response.status, 404);
    assert.match(response.headers.get('content-type') ?? '', /^text\/html/);
    assert.doesNotMatch(await response.text(), /<script>/);
  });
});

test('HTTP: without the app secret the webhook does not exist', async () => {
  await withApp(null, async url => {
    assert.equal((await fetch(`${url}?hub.mode=subscribe&hub.verify_token=${config.verifyToken}&hub.challenge=1`)).status, 404);
    assert.equal((await fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: update })).status, 404);
  });
});
