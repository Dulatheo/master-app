import { CanActivate, ExecutionContext, HttpException, Injectable, UnauthorizedException } from '@nestjs/common';
import { createHash, createHmac, randomBytes, randomInt, randomUUID, timingSafeEqual } from 'node:crypto';
import { Request } from 'express';
import { PoolClient } from 'pg';
import { z } from 'zod';
import { Database } from './database';
import { configuration } from './config';

export const digest = (value: string) => createHash('sha256').update(value).digest('hex');
export const phoneSchema = z.string().trim().regex(/^\+[1-9]\d{6,14}$/, 'Use an international phone number, for example +77000000001.');
export type AuthenticatedRequest = Request & { masterId: string; sessionHash: string };

// Replace this delivery boundary with a real provider before public launch.
@Injectable()
export class CodeDelivery {
  async send(phone: string, code: string) {
    console.log(`[LOCAL TEST ONLY] ${phone} → ${code} (valid for 5 minutes; no message sent)`);
  }
}

@Injectable()
export class AuthService {
  private readonly config = configuration();
  constructor(private readonly db: Database, private readonly delivery: CodeDelivery) {}
  private codeHash(id: string, code: string) { return createHmac('sha256', this.config.secret).update(`${id.toLowerCase()}:${code}`).digest('hex'); }
  async requestCode(body: unknown, ip: string, audience: 'master' | 'customer' = 'master') {
    const { phone } = z.object({ phone: phoneSchema }).strict().parse(body);
    if (!this.config.phones.includes(phone)) throw new HttpException('Для локальной проверки используйте тестовый номер +77000000001 или номер из DEV_PHONE_ALLOWLIST.', 400);
    const ipHash = createHmac('sha256', this.config.secret).update(ip).digest('hex');
    const id = randomUUID();
    const code = String(randomInt(0, 1_000_000)).padStart(6, '0');
    const result = await this.db.transaction(async client => {
      // Stable lock ordering keeps persisted rate limits correct under concurrency.
      for (const key of [`auth-ip:${ipHash}`, `auth-phone:${audience}:${phone}`].sort()) await client.query('SELECT pg_advisory_xact_lock(hashtext($1))', [key]);
      const limits = await client.query(`SELECT
        count(*) FILTER (WHERE phone=$1 AND audience=$3 AND created_at > now()-interval '30 seconds') AS recent,
        count(*) FILTER (WHERE phone=$1 AND audience=$3) AS phone_hour,
        count(*) FILTER (WHERE ip_hash=$2) AS ip_hour
        FROM auth_challenges WHERE created_at > now()-interval '1 hour' AND (phone=$1 OR ip_hash=$2)`, [phone, ipHash, audience]);
      const limit = limits.rows[0];
      if (+limit.recent > 0 || +limit.phone_hour >= 10 || +limit.ip_hour >= 50) throw new HttpException('Слишком много запросов. Подождите перед повторной отправкой.', 429);
      await client.query('UPDATE auth_challenges SET consumed_at=now() WHERE phone=$1 AND audience=$2 AND consumed_at IS NULL', [phone, audience]);
      const row = await client.query(`INSERT INTO auth_challenges(id,phone,code_hash,ip_hash,expires_at,audience)
        VALUES($1,$2,$3,$4,now()+interval '5 minutes',$5) RETURNING expires_at`, [id, phone, this.codeHash(id, code), ipHash, audience]);
      return { challengeId: id, expiresAt: row.rows[0].expires_at, retryAfterSeconds: 30 };
    });
    await this.delivery.send(phone, code);
    return result;
  }
  private async verifyFor<T>(body: unknown, audience: 'master' | 'customer', createSession: (client: PoolClient, phone: string) => Promise<T>) {
    const { challengeId, code } = z.object({ challengeId: z.string().uuid(), code: z.string().regex(/^\d{6}$/) }).strict().parse(body);
    const result = await this.db.transaction(async client => {
      const challenge = (await client.query('SELECT *, expires_at>now() AS valid_time FROM auth_challenges WHERE id=$1 AND audience=$2 FOR UPDATE', [challengeId, audience])).rows[0];
      if (!challenge || challenge.consumed_at || !challenge.valid_time || challenge.attempts >= 5) return null;
      const valid = timingSafeEqual(Buffer.from(challenge.code_hash, 'hex'), Buffer.from(this.codeHash(challengeId, code), 'hex'));
      await client.query('UPDATE auth_challenges SET attempts=attempts+1 WHERE id=$1', [challengeId]);
      if (!valid) return null;
      await client.query('UPDATE auth_challenges SET consumed_at=now() WHERE id=$1', [challengeId]);
      return createSession(client, challenge.phone);
    });
    if (!result) throw new UnauthorizedException('Код неверный, истёк или уже использован.');
    return result;
  }
  async verify(body: unknown) {
    return this.verifyFor(body, 'master', async (client, phone) => {
      const master = (await client.query(`INSERT INTO masters(id,phone) VALUES($1,$2)
        ON CONFLICT(phone) DO UPDATE SET phone=EXCLUDED.phone RETURNING id,phone,profile,profile_complete AS "profileComplete"`, [randomUUID(), phone])).rows[0];
      await client.query('INSERT INTO booking_pages(master_id,slug) VALUES($1,$2) ON CONFLICT(master_id) DO NOTHING', [master.id, 'm-' + randomUUID().replaceAll('-', '')]);
      const token = randomBytes(32).toString('base64url');
      const session = (await client.query(`INSERT INTO sessions(token_hash,master_id,expires_at)
        VALUES($1,$2,now()+interval '30 days') RETURNING expires_at AS "expiresAt"`, [digest(token), master.id])).rows[0];
      return { token, expiresAt: session.expiresAt, master };
    });
  }
  async verifyCustomer(body: unknown) {
    return this.verifyFor(body, 'customer', async (client, phone) => {
      const customer = (await client.query(`INSERT INTO customers(id,phone) VALUES($1,$2)
        ON CONFLICT(phone) DO UPDATE SET phone=EXCLUDED.phone RETURNING id,phone`, [randomUUID(), phone])).rows[0];
      const token = randomBytes(32).toString('base64url');
      const session = (await client.query(`INSERT INTO customer_sessions(token_hash,customer_id,expires_at)
        VALUES($1,$2,now()+interval '30 days') RETURNING expires_at AS "expiresAt"`, [digest(token), customer.id])).rows[0];
      return { token, expiresAt: session.expiresAt, customer };
    });
  }
  async logout(sessionHash: string) {
    await this.db.pool.query('DELETE FROM sessions WHERE token_hash=$1', [sessionHash]);
    return { ok: true };
  }
}

@Injectable()
export class SessionGuard implements CanActivate {
  constructor(private readonly db: Database) {}
  async canActivate(context: ExecutionContext) {
    const request = context.switchToHttp().getRequest<AuthenticatedRequest>();
    const header = request.headers.authorization;
    if (!header?.match(/^Bearer [A-Za-z0-9_-]{43}$/)) throw new UnauthorizedException('Войдите в аккаунт.');
    const tokenHash = digest(header.slice(7));
    const session = (await this.db.pool.query('SELECT master_id FROM sessions WHERE token_hash=$1 AND expires_at>now()', [tokenHash])).rows[0];
    if (!session) throw new UnauthorizedException('Сессия закончилась. Войдите снова.');
    request.masterId = session.master_id;
    request.sessionHash = tokenHash;
    return true;
  }
}
