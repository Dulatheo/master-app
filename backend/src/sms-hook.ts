// GoTrue "Send SMS" HTTP hook for production: delivers the sign-in code through a WhatsApp
// Cloud API authentication template. It runs as its own container on a private network shared
// with GoTrue only (see deploy/compose.yaml) and is never published. Every request must carry
// GoTrue's signature. It never logs phone numbers, codes, tokens or upstream bodies.
import { createHmac, timingSafeEqual } from 'node:crypto';
import { createServer, IncomingMessage, Server } from 'node:http';
import { z } from 'zod';

export type SmsHookConfig = {
  secrets: Buffer[];
  host: string;
  port: number;
  whatsapp: { phoneNumberId: string; accessToken: string; template: string; language: string; graphVersion: string };
};
export type Delivery = (phone: string, code: string) => Promise<void>;

const maxBody = 64 * 1024;
const toleranceSeconds = 5 * 60;
const payloadSchema = z.object({
  sms: z.object({ phone: z.string().regex(/^\+?[1-9]\d{6,14}$/), otp: z.string().regex(/^\d{6}$/) }),
});

export function smsHookConfig(env: NodeJS.ProcessEnv = process.env): SmsHookConfig {
  // Same value as GOTRUE_HOOK_SEND_SMS_SECRETS: "v1,whsec_<base64>", several separated by "|".
  const secrets = (env.SEND_SMS_HOOK_SECRETS ?? '').split('|').map(value => value.trim()).filter(Boolean).map(value => {
    const match = /^v1,whsec_([A-Za-z0-9+/=]{32,88})$/.exec(value);
    if (!match) throw new Error('SEND_SMS_HOOK_SECRETS must look like v1,whsec_<base64>.');
    return Buffer.from(match[1]!, 'base64');
  });
  if (!secrets.length) throw new Error('Set SEND_SMS_HOOK_SECRETS.');
  const port = Number(env.SEND_SMS_HOOK_PORT ?? 8081);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('SEND_SMS_HOOK_PORT must be between 1 and 65535.');
  const required = (key: string, pattern: RegExp) => {
    const value = env[key]?.trim() ?? '';
    if (!pattern.test(value)) throw new Error(`Set ${key}.`);
    return value;
  };
  const host = env.SEND_SMS_HOOK_HOST?.trim() || '127.0.0.1';
  return { secrets, host, port, whatsapp: {
    phoneNumberId: required('WHATSAPP_PHONE_NUMBER_ID', /^\d{5,32}$/),
    accessToken: required('WHATSAPP_ACCESS_TOKEN', /^[A-Za-z0-9_-]{20,1024}$/),
    template: required('WHATSAPP_OTP_TEMPLATE', /^[a-z0-9_]{1,512}$/),
    language: required('WHATSAPP_OTP_TEMPLATE_LANGUAGE', /^[a-z]{2,3}(_[A-Z]{2})?$/),
    graphVersion: env.WHATSAPP_GRAPH_VERSION?.trim() || 'v23.0',
  } };
}

// Standard Webhooks: HMAC-SHA256 over "id.timestamp.body" with the decoded whsec_ key.
export function verifySignature(secrets: Buffer[], headers: IncomingMessage['headers'], body: string, now = Date.now()): boolean {
  const id = headers['webhook-id']; const timestamp = headers['webhook-timestamp']; const signature = headers['webhook-signature'];
  if (typeof id !== 'string' || typeof timestamp !== 'string' || typeof signature !== 'string' || !/^\d{1,12}$/.test(timestamp)) return false;
  if (Math.abs(now / 1000 - Number(timestamp)) > toleranceSeconds) return false;
  const supplied = signature.split(/[\s,]+/).filter(Boolean);
  // Entries come as "v1,<base64>"; after splitting on commas the version and value alternate.
  const candidates = supplied.flatMap((part, index) => part === 'v1' && supplied[index + 1] ? [Buffer.from(supplied[index + 1]!, 'base64')] : []);
  return secrets.some(secret => {
    const expected = createHmac('sha256', secret).update(`${id}.${timestamp}.${body}`).digest();
    return candidates.some(candidate => candidate.length === expected.length && timingSafeEqual(candidate, expected));
  });
}

export function whatsappMessage(template: string, language: string, phone: string, code: string) {
  // Authentication templates carry the code in the body and in the copy-code button.
  return {
    messaging_product: 'whatsapp', recipient_type: 'individual', to: phone.replace(/^\+/, ''), type: 'template',
    template: { name: template, language: { code: language }, components: [
      { type: 'body', parameters: [{ type: 'text', text: code }] },
      { type: 'button', sub_type: 'url', index: '0', parameters: [{ type: 'text', text: code }] },
    ] },
  };
}

export function whatsappDelivery(config: SmsHookConfig['whatsapp']): Delivery {
  return async (phone, code) => {
    let response: Response;
    try {
      response = await fetch(`https://graph.facebook.com/${config.graphVersion}/${config.phoneNumberId}/messages`, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(4000),
        headers: { Authorization: `Bearer ${config.accessToken}`, 'Content-Type': 'application/json' },
        body: JSON.stringify(whatsappMessage(config.template, config.language, phone, code)),
      });
    } catch { throw new Error('WhatsApp request failed (network or timeout).'); }
    if (!response.ok) {
      // Log only Meta's numeric error code: the body may echo the recipient.
      const error = await response.json().catch(() => ({})) as { error?: { code?: unknown } };
      const metaCode = typeof error.error?.code === 'number' ? error.error.code : 'unknown';
      throw new Error(`WhatsApp rejected the message: HTTP ${response.status}, Meta error ${metaCode}.`);
    }
  };
}

function readBody(req: IncomingMessage): Promise<string | null> {
  return new Promise((resolve, reject) => {
    // An oversized body is drained and dropped, so the caller still gets a 413 answer.
    const chunks: Buffer[] = []; let size = 0;
    req.on('data', (chunk: Buffer) => {
      size += chunk.length;
      if (size <= maxBody) chunks.push(chunk);
    });
    req.on('end', () => resolve(size > maxBody ? null : Buffer.concat(chunks).toString('utf8')));
    req.on('error', reject);
  });
}

export function createSmsHookServer(secrets: Buffer[], deliver: Delivery): Server {
  return createServer(async (req, res) => {
    const reply = (status: number) => { res.writeHead(status).end(); };
    try {
      if (req.method === 'GET' && req.url === '/health') return reply(204);
      if (req.method !== 'POST' || req.url !== '/send-sms') return reply(404);
      const body = await readBody(req);
      if (body === null) return reply(413);
      if (!verifySignature(secrets, req.headers, body)) return reply(401);
      let parsed: z.infer<typeof payloadSchema>;
      try { parsed = payloadSchema.parse(JSON.parse(body)); } catch { return reply(400); }
      await deliver(parsed.sms.phone, parsed.sms.otp);
      return reply(204);
    } catch (error) {
      console.error(`send-sms hook: ${error instanceof Error ? error.message : 'delivery failed'}`);
      // 503 without Retry-After: GoTrue fails this request and stores no code.
      if (!res.headersSent) reply(503);
    }
  });
}

if (require.main === module) {
  const config = smsHookConfig();
  createSmsHookServer(config.secrets, whatsappDelivery(config.whatsapp)).listen(config.port, config.host, () => {
    console.log(`send-sms hook listening on ${config.host}:${config.port} (WhatsApp template ${config.whatsapp.template}/${config.whatsapp.language})`);
  });
}
