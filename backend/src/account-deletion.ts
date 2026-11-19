import { HttpException, Inject, Injectable, UnauthorizedException } from '@nestjs/common';
import { createHmac, randomUUID } from 'node:crypto';
import { z } from 'zod';
import { AuthService } from './auth';
import { configuration } from './config';
import { Database } from './database';
import { AuthGateway, SupabaseAuth } from './supabase-auth';

// Tables holding a master's data, children first. Foreign keys fix this order.
const masterTables = ['client_reminders', 'push_devices', 'push_settings', 'notifications', 'calendar_events', 'request_results', 'clients', 'closed_days', 'profile_photos',
  'booking_pages', 'custom_services', 'workplace_changes', 'client_group_settings', 'promotions', 'expenses', 'subscriptions', 'client_contact', 'reminder_settings'] as const;

// The apps show these in the user's language by [key] (localization/strings.json); [message] is for logs.
const localized = (message: string, key: string) => ({ message, key });
// 400, never 401: the apps sign the user out on 401, and here they must stay on the code screen.
const invalidCode = () => new HttpException(localized('The code is wrong, expired or already used.', 'account.deleteCodeInvalid'), 400);
const rateLimited = () => new HttpException(localized('Too many requests. Wait before requesting another code.', 'account.deleteCodeRateLimited'), 429);

@Injectable()
export class AccountDeletionService {
  private readonly config = configuration();
  constructor(private readonly db: Database, private readonly auth: AuthService, @Inject(SupabaseAuth) private readonly provider: AuthGateway) {}

  // The same delivery as sign-in: a GoTrue phone OTP, which the production send-SMS hook delivers as a
  // WhatsApp authentication template. Staging's fixed-code mode sends nothing and accepts 000000.
  private async sendCode(phone: string) {
    if (this.config.fixedTestAuth) return;
    try { await this.provider.requestCode(phone); }
    catch (error) {
      if (error instanceof HttpException && error.getStatus() === 429) throw rateLimited();
      throw error;
    }
  }
  // False for a wrong or expired code; otherwise throws what the provider threw.
  private async codeMatches(phone: string, code: string) {
    if (this.config.fixedTestAuth) return code === '000000';
    let session;
    try { session = await this.provider.verify(phone, code); }
    catch (error) {
      if (error instanceof UnauthorizedException) return false;
      throw error;
    }
    // Verifying opens a provider session that nothing uses: close it. Best effort, the code is spent anyway.
    await this.provider.logout(session.accessToken).catch(() => undefined);
    return session.user.phone === phone;
  }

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
      if (+limits.recent > 0 || +limits.phone_hour >= 10 || +limits.ip_hour >= 50) throw rateLimited();
      // The provider keeps one code per phone, and a new one replaces it. So a new code ends every open
      // challenge on this phone, sign-in and deletion alike, and guesses never get more than one
      // challenge's 5 attempts. These rows are keyed by phone, not master_id: the phone is unique
      // among masters, and other rows with it belong to deleted accounts or to the same person's
      // client sign-in. AuthService.requestCode does the same under the same lock.
      await client.query('UPDATE account_deletion_challenges SET consumed_at=now() WHERE phone=$1 AND consumed_at IS NULL', [phone]);
      await client.query('UPDATE auth_challenges SET consumed_at=now() WHERE phone=$1 AND consumed_at IS NULL', [phone]);
      const row = await client.query(`INSERT INTO account_deletion_challenges(id,master_id,phone,ip_hash,expires_at)
        VALUES($1,$2,$3,$4,now()+interval '5 minutes') RETURNING expires_at`, [id, masterId, phone, ipHash]);
      return { phone, response: { challengeId: id, expiresAt: row.rows[0].expires_at, retryAfterSeconds: 60 } };
    });
    try {
      await this.sendCode(result.phone);
      await this.db.pool.query('UPDATE account_deletion_challenges SET ready=true WHERE id=$1 AND master_id=$2', [id, masterId]);
    } catch (error) {
      await this.db.pool.query('UPDATE account_deletion_challenges SET consumed_at=now() WHERE id=$1 AND master_id=$2', [id, masterId]);
      throw error;
    }
    return result.response;
  }

  async confirm(masterId: string, sessionHash: string, body: unknown) {
    const { challengeId, code } = z.object({ challengeId: z.string().uuid(), code: z.string().regex(/^\d{6}$/) }).strict().parse(body);
    const result = await this.db.transaction(async client => {
      const challenge = (await client.query(`SELECT *, expires_at>now() AS valid_time FROM account_deletion_challenges
        WHERE id=$1 AND master_id=$2 AND ready FOR UPDATE`, [challengeId, masterId])).rows[0];
      if (!challenge || challenge.consumed_at || !challenge.valid_time || challenge.attempts >= 5) return { invalid: true } as const;
      // Return, rather than throw, so failed attempts persist.
      await client.query('UPDATE account_deletion_challenges SET attempts=attempts+1 WHERE id=$1 AND master_id=$2', [challengeId, masterId]);
      let matches: boolean;
      try { matches = await this.codeMatches(challenge.phone, code); }
      catch (error) {
        const status = error instanceof HttpException ? error.getStatus() : 500;
        // Any other provider rejection (400/403/422) answers the code: it keeps the attempt, so guesses cannot dodge the 5-attempt budget.
        if (status < 500 && status !== 429) return { error: invalidCode() } as const;
        // An outage (network error, 5xx) or provider throttling (429, rejected before the code is checked)
        // tests no guess, so it gives the attempt back.
        await client.query('UPDATE account_deletion_challenges SET attempts=attempts-1 WHERE id=$1 AND master_id=$2', [challengeId, masterId]);
        return { error: status === 429 ? rateLimited() : error } as const;
      }
      if (!matches) return { invalid: true } as const;
      await client.query('UPDATE account_deletion_challenges SET consumed_at=now() WHERE id=$1 AND master_id=$2', [challengeId, masterId]);
      // Same row lock as bookings and workspace writes: concurrent inserts finish first or wait and then fail.
      const locked = await client.query('SELECT id FROM masters WHERE id=$1 FOR UPDATE', [masterId]);
      if (!locked.rows[0]) return { invalid: true } as const;
      for (const table of masterTables) await client.query(`DELETE FROM ${table} WHERE master_id=$1`, [masterId]);
      const sessions = (await client.query('DELETE FROM sessions WHERE master_id=$1 RETURNING token_hash, provider_session', [masterId])).rows;
      await client.query('DELETE FROM masters WHERE id=$1', [masterId]);
      return { sessions } as const;
    });
    if ('error' in result) throw result.error;
    if ('invalid' in result) throw invalidCode();
    // After commit: a GoTrue failure must not undo the deletion.
    for (const session of result.sessions) await this.auth.revokeProviderSession(session.token_hash, session.provider_session);
    return { ok: true };
  }
}
