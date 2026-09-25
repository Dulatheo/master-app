import { createCipheriv, createDecipheriv, createHash, randomBytes } from 'node:crypto';
import { ProviderSession } from './supabase-auth';

// The client receives an opaque handle; GoTrue tokens stay encrypted on the server.
export class SessionVault {
  private readonly key: Buffer;
  constructor(secret: string) { this.key = createHash('sha256').update(`masterapp-gotrue-v1:${secret}`).digest(); }
  seal(session: ProviderSession, context: string): string {
    const iv = randomBytes(12);
    const cipher = createCipheriv('aes-256-gcm', this.key, iv);
    cipher.setAAD(Buffer.from(context));
    const encrypted = Buffer.concat([cipher.update(JSON.stringify(session), 'utf8'), cipher.final()]);
    return ['v1', iv.toString('base64url'), cipher.getAuthTag().toString('base64url'), encrypted.toString('base64url')].join('.');
  }
  open(value: string, context: string): ProviderSession {
    const [version, iv, tag, encrypted, extra] = value.split('.');
    if (version !== 'v1' || !iv || !tag || !encrypted || extra) throw new Error('Invalid session envelope');
    const decipher = createDecipheriv('aes-256-gcm', this.key, Buffer.from(iv, 'base64url'));
    decipher.setAAD(Buffer.from(context));
    decipher.setAuthTag(Buffer.from(tag, 'base64url'));
    return JSON.parse(Buffer.concat([decipher.update(Buffer.from(encrypted, 'base64url')), decipher.final()]).toString('utf8'));
  }
}
