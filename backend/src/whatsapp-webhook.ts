import { BadRequestException, ForbiddenException, Inject, Injectable, NotFoundException, UnauthorizedException } from '@nestjs/common';
import { createHmac, timingSafeEqual } from 'node:crypto';
import { z } from 'zod';

/**
 * Webhook for the WhatsApp Cloud API (Meta for Developers → App → WhatsApp → Configuration).
 *
 * Meta calls it in two ways:
 * - `GET` once, when the callback URL is saved: the verify token must match ours, and the answer
 *   is the `hub.challenge` value as plain text;
 * - `POST` for every update (incoming messages, button taps, delivery statuses), signed with the
 *   app secret in `X-Hub-Signature-256`. An unsigned or wrongly signed update is refused.
 *
 * Off (404) without WHATSAPP_APP_SECRET. Updates are only accepted for now: the reminder buttons
 * will handle them. Phone numbers and message texts are never logged.
 */

export const WHATSAPP_WEBHOOK = Symbol('WHATSAPP_WEBHOOK');
export type WhatsAppWebhookConfig = { verifyToken: string; appSecret: string };

/** The API path. Caddy passes it through to the API unchanged. */
export const whatsappWebhookPath = '/v1/whatsapp/webhook';

/**
 * Reads the webhook settings from env. Off without WHATSAPP_APP_SECRET; with it, the verify token
 * must be set too, or startup stops.
 */
export function whatsappWebhookConfiguration(env: NodeJS.ProcessEnv = process.env): WhatsAppWebhookConfig | null {
  const appSecret = env.WHATSAPP_APP_SECRET?.trim() ?? '';
  if (!appSecret) return null;
  if (!/^[A-Za-z0-9]{16,128}$/.test(appSecret)) throw new Error('WHATSAPP_APP_SECRET must be the app secret from Meta for Developers → App settings → Basic.');
  const verifyToken = env.WHATSAPP_WEBHOOK_VERIFY_TOKEN?.trim() ?? '';
  if (!/^[A-Za-z0-9_-]{32,256}$/.test(verifyToken)) {
    throw new Error('WHATSAPP_WEBHOOK_VERIFY_TOKEN must be set for the WhatsApp webhook: at least 32 letters or digits (openssl rand -hex 32).');
  }
  return { verifyToken, appSecret };
}

function sameText(a: string, b: string) {
  const left = Buffer.from(a), right = Buffer.from(b);
  return left.length === right.length && timingSafeEqual(left, right);
}

const challengeQuery = z.object({
  'hub.mode': z.literal('subscribe'),
  'hub.verify_token': z.string().max(256),
  // Meta sends a number; anything else is not echoed back.
  'hub.challenge': z.string().regex(/^[A-Za-z0-9_-]{1,128}$/),
});

/** The challenge to answer with, or null when the request is not Meta's verification with our token. */
export function webhookChallenge(config: WhatsAppWebhookConfig, query: unknown): string | null {
  const parsed = challengeQuery.safeParse(query);
  if (!parsed.success || !sameText(parsed.data['hub.verify_token'], config.verifyToken)) return null;
  return parsed.data['hub.challenge'];
}

/** `X-Hub-Signature-256: sha256=<hex>`, HMAC-SHA256 of the exact request body with the app secret. */
export function validWebhookSignature(appSecret: string, header: string | undefined, body: Buffer): boolean {
  const match = /^sha256=([a-f0-9]{64})$/i.exec(header?.trim() ?? '');
  if (!match) return false;
  const expected = createHmac('sha256', appSecret).update(body).digest();
  return timingSafeEqual(expected, Buffer.from(match[1]!, 'hex'));
}

const updateSchema = z.object({
  object: z.literal('whatsapp_business_account'),
  entry: z.array(z.object({
    id: z.string(),
    changes: z.array(z.object({ field: z.string(), value: z.unknown() })),
  })),
});
export type WebhookChange = z.infer<typeof updateSchema>['entry'][number]['changes'][number];

@Injectable()
export class WhatsAppWebhookService {
  constructor(@Inject(WHATSAPP_WEBHOOK) private readonly config: WhatsAppWebhookConfig | null) {}

  get enabled() { return this.config !== null; }

  /** Meta's verification of the callback URL. */
  challenge(query: unknown): string {
    if (!this.config) throw new NotFoundException();
    const challenge = webhookChallenge(this.config, query);
    if (challenge === null) throw new ForbiddenException('Verification failed.');
    return challenge;
  }

  /**
   * A signed update from Meta. Returns its changes; an update of another shape is accepted and
   * ignored, so Meta does not retry it for days.
   */
  receive(signature: string | undefined, body: Buffer | undefined): WebhookChange[] {
    if (!this.config) throw new NotFoundException();
    if (!body) throw new BadRequestException('Expected a JSON body.');
    if (!validWebhookSignature(this.config.appSecret, signature, body)) throw new UnauthorizedException('Invalid signature.');
    let json: unknown;
    try { json = JSON.parse(body.toString('utf8')); } catch { throw new BadRequestException('Expected a JSON body.'); }
    const parsed = updateSchema.safeParse(json);
    if (!parsed.success) {
      console.warn('whatsapp webhook: ignored an update of an unexpected shape.');
      return [];
    }
    return parsed.data.entry.flatMap(entry => entry.changes);
  }
}
