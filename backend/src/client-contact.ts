import { Inject, Injectable } from '@nestjs/common';
import { randomInt } from 'node:crypto';
import { z } from 'zod';
import { phoneSchema } from './auth';
import { Database } from './database';
import { replyText, TextSender, WHATSAPP_TEXT_SENDER } from './whatsapp-replies';

/**
 * The master's "Write to the master" button in WhatsApp reminders.
 *
 * The master turns it on and gives the number clients may write to (by default the sign-in
 * number). Reminders of a master with it on use the template with the third, link button
 * (WHATSAPP_REMINDER_CONTACT_TEMPLATE, `client-reminders.ts`), whose link is
 * `https://jazu.me/c/<code>`: this redirects to `https://wa.me/<number>` while the button is on,
 * and shows a short page otherwise. The number is never put in the message itself, so turning the
 * button off or changing the number also applies to reminders already sent.
 */

export const clientContactSchema = z.object({ enabled: z.boolean(), phone: phoneSchema }).strict();
export type ClientContact = z.infer<typeof clientContactSchema>;

/** The link's path; jazu.me sends it to the API (deploy/jazu.me.caddy). */
export const clientContactPath = 'c';
const codeFormat = /^[A-Za-z0-9]{12}$/;
const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
/** 12 characters of 62: about 71 bits, so codes cannot be guessed. */
const newCode = () => Array.from({ length: 12 }, () => alphabet[randomInt(alphabet.length)]).join('');

@Injectable()
export class ClientContactService {
  constructor(private readonly db: Database, @Inject(WHATSAPP_TEXT_SENDER) private readonly sender: TextSender | null) {}

  /** The master's setting; before the first save, off with the sign-in number. */
  async get(masterId: string): Promise<ClientContact> {
    const row = (await this.db.pool.query<ClientContact>(`SELECT COALESCE(cc.enabled, false) AS enabled, COALESCE(cc.phone, m.phone) AS phone
      FROM masters m LEFT JOIN client_contact cc ON cc.master_id=m.id WHERE m.id=$1`, [masterId])).rows[0];
    return row ?? { enabled: false, phone: '' };
  }

  async save(masterId: string, body: unknown): Promise<ClientContact> {
    const input = clientContactSchema.parse(body);
    // The code is made once and kept: a reminder already sent keeps working.
    for (let attempt = 0; ; attempt++) {
      try {
        await this.db.pool.query(`INSERT INTO client_contact(master_id, enabled, phone, code) VALUES($1,$2,$3,$4)
          ON CONFLICT (master_id) DO UPDATE SET enabled=EXCLUDED.enabled, phone=EXCLUDED.phone, updated_at=now()`,
          [masterId, input.enabled, input.phone, newCode()]);
        break;
      } catch (error) {
        // Another master's code, by a one-in-2^71 chance: try a new one.
        if ((error as { code?: string }).code !== '23505' || attempt >= 2) throw error;
      }
    }
    return this.get(masterId);
  }

  /**
   * Where `/c/<code>` goes: the master's WhatsApp, or null when the code is unknown or the master
   * turned the button off.
   */
  async target(code: string): Promise<string | null> {
    if (!codeFormat.test(code)) return null;
    const row = (await this.db.pool.query<{ phone: string }>('SELECT phone FROM client_contact WHERE code=$1 AND enabled', [code])).rows[0];
    return row ? `https://wa.me/${row.phone.replace(/\D/g, '')}` : null;
  }

  /** The page for a link that leads nowhere, in the reminders' language. */
  unavailablePage() {
    const language = this.sender?.language ?? 'ru';
    const text = escapeHtml(replyText(language, 'contactUnavailable'));
    return `<!doctype html><html lang="${escapeHtml(language.split('_')[0]!)}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>Jazu</title>
<style>body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#f4f7f6;font:16px/1.5 -apple-system,system-ui,sans-serif;color:#1d2a26}
p{max-width:28rem;margin:24px;padding:24px;border-radius:20px;background:#fff;text-align:center}</style></head>
<body><p>${text}</p></body></html>`;
  }
}

function escapeHtml(value: string) {
  return value.replace(/[&<>"']/g, char => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]!);
}
