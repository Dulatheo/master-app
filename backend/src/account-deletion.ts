import { HttpException, Injectable } from '@nestjs/common';
import { createHmac, randomUUID } from 'node:crypto';
import { z } from 'zod';
import { AuthService } from './auth';
import { configuration } from './config';
import { Database } from './database';

// Tables holding a master's data, children first. Foreign keys fix this order.
const masterTables = ['client_reminders', 'push_devices', 'push_settings', 'notifications', 'calendar_events', 'request_results', 'clients', 'closed_days', 'profile_photos',
  'booking_pages', 'custom_services', 'workplace_changes', 'client_group_settings', 'promotions', 'expenses'] as const;

// The apps show these in the user's language by [key] (localization/strings.json); [message] is for logs.
const localized = (message: string, key: string) => ({ message, key });
// 400, never 401: the apps sign the user out on 401, and here they must stay on the code screen.
const invalidCode = () => new HttpException(localized('The code is wrong, expired or already used.', 'account.deleteCodeInvalid'), 400);

@Injectable()
export class AccountDeletionService {
  private readonly config = configuration();
  constructor(private readonly db: Database, private readonly auth: AuthService) {}

  // Stub: nothing is sent and any code matches. A real SMS/OTP provider plugs into these two methods.
  private async sendCode(_phone: string, _challengeId: string) {}
  private async codeMatches(_phone: string, _code: string) { return true; }

  async requestCode(masterId: string, ip: string) {
    const ipHash = createHmac('sha256', this.config.secret).update(ip).digest('hex');
    const id = randomUUID();
    const result = await this.db.transaction(async client => {
      const master = (await client.query('SELECT phone FROM masters WHERE id=$1', [masterId])).rows[0];
      if (!master) throw invalidCode();
      const phone = master.phone as string;
      // Same keys and order as AuthService.requestCode, so sign-in and deletion requests serialize together.
      for (const key of [`auth-ip:${ipHash}`, `auth-phone:${phone}`].sort()) await client.query('SELECT pg_advisory_xact_lock(hashtext($1))', [key]);
      // Hourly limits count sign-in and deletion codes together; the 60 s cooldown applies to deletion codes.
      const limits = (await client.query(`SELECT
        count(*) FILTER (WHERE source='deletion' AND phone=$1 AND created_at > now()-interval '60 seconds') AS recent,
        count(*) FILTER (WHERE phone=$1) AS phone_hour,
        count(*) FILTER (WHERE ip_hash=$2) AS ip_hour
        FROM (
          SELECT 'deletion' AS source, phone, ip_hash, created_at FROM account_deletion_challenges
          UNION ALL
          SELECT 'login', phone, ip_hash, created_at FROM auth_challenges
        ) requests WHERE created_at > now()-interval '1 hour' AND (phone=$1 OR ip_hash=$2)`, [phone, ipHash])).rows[0];
      if (+limits.recent > 0 || +limits.phone_hour >= 10 || +limits.ip_hour >= 50) throw new HttpException(localized('Too many requests. Wait before requesting another code.', 'account.deleteCodeRateLimited'), 429);
      await client.query('UPDATE account_deletion_challenges SET consumed_at=now() WHERE master_id=$1 AND consumed_at IS NULL', [masterId]);
      const row = await client.query(`INSERT INTO account_deletion_challenges(id,master_id,phone,ip_hash,expires_at)
        VALUES($1,$2,$3,$4,now()+interval '5 minutes') RETURNING expires_at`, [id, masterId, phone, ipHash]);
      return { phone, response: { challengeId: id, expiresAt: row.rows[0].expires_at, retryAfterSeconds: 60 } };
    });
    try { await this.sendCode(result.phone, id); }
    catch (error) {
      await this.db.pool.query('UPDATE account_deletion_challenges SET consumed_at=now() WHERE id=$1 AND master_id=$2', [id, masterId]);
      throw error;
    }
    return result.response;
  }

  async confirm(masterId: string, sessionHash: string, body: unknown) {
    const { challengeId, code } = z.object({ challengeId: z.string().uuid(), code: z.string().regex(/^\d{6}$/) }).strict().parse(body);
    const result = await this.db.transaction(async client => {
      const challenge = (await client.query(`SELECT *, expires_at>now() AS valid_time FROM account_deletion_challenges
        WHERE id=$1 AND master_id=$2 FOR UPDATE`, [challengeId, masterId])).rows[0];
      if (!challenge || challenge.consumed_at || !challenge.valid_time || challenge.attempts >= 5) return { invalid: true } as const;
      // Return, rather than throw, so failed attempts persist.
      await client.query('UPDATE account_deletion_challenges SET attempts=attempts+1 WHERE id=$1 AND master_id=$2', [challengeId, masterId]);
      if (!await this.codeMatches(challenge.phone, code)) return { invalid: true } as const;
      await client.query('UPDATE account_deletion_challenges SET consumed_at=now() WHERE id=$1 AND master_id=$2', [challengeId, masterId]);
      // Same row lock as bookings and workspace writes: concurrent inserts finish first or wait and then fail.
      const locked = await client.query('SELECT id FROM masters WHERE id=$1 FOR UPDATE', [masterId]);
      if (!locked.rows[0]) return { invalid: true } as const;
      for (const table of masterTables) await client.query(`DELETE FROM ${table} WHERE master_id=$1`, [masterId]);
      const sessions = (await client.query('DELETE FROM sessions WHERE master_id=$1 RETURNING token_hash, provider_session', [masterId])).rows;
      await client.query('DELETE FROM masters WHERE id=$1', [masterId]);
      return { sessions } as const;
    });
    if ('invalid' in result) throw invalidCode();
    // After commit: a GoTrue failure must not undo the deletion.
    for (const session of result.sessions) await this.auth.revokeProviderSession(session.token_hash, session.provider_session);
    return { ok: true };
  }
}
