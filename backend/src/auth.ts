import { CanActivate, ExecutionContext, HttpException, Inject, Injectable, UnauthorizedException } from '@nestjs/common';
import { createHash, createHmac, randomBytes, randomUUID } from 'node:crypto';
import { Request } from 'express';
import { PoolClient } from 'pg';
import { z } from 'zod';
import { Database } from './database';
import { configuration } from './config';
import { AuthGateway, ProviderSession, SupabaseAuth } from './supabase-auth';
import { SessionVault } from './session-vault';
import { Country, countrySchema, defaultCountry } from './countries';

export const digest = (value: string) => createHash('sha256').update(value).digest('hex');
export const phoneSchema = z.string().trim().regex(/^\+[1-9]\d{6,14}$/, 'Use an international phone number, for example +77000000001.');
export type AuthenticatedRequest = Request & { masterId: string; sessionHash: string };
type Audience = 'master' | 'customer';
const fixedTestSession = 'staging-fixed-code:v1';
type LoginIdentity = { phone: string; provider: ProviderSession | null };
const tables = (audience: Audience) => audience === 'master'
  ? { accounts: 'masters', sessions: 'sessions', foreignKey: 'master_id' }
  : { accounts: 'customers', sessions: 'customer_sessions', foreignKey: 'customer_id' };
/**
 * Sessions end after this many days without use; every authenticated request moves the end forward again.
 * A client stays signed in on the booking page for as long as they keep coming back (400 days is the longest a
 * browser keeps a cookie): each WhatsApp code costs money, and most clients book every few weeks. A master who has
 * not opened the app for two weeks signs in again, and their phone stops getting pushes meanwhile.
 */
const sessionDays = (audience: Audience) => audience === 'customer' ? 400 : 14;
/** Renewal writes at most once a day per session, so plain reads don't write on every request. */
const renewAfterDays = 1;

// Short printable text only: these are shown to support staff, never interpreted.
const deviceText = (max: number) => z.string().trim().min(1).max(max).regex(/^[\p{L}\p{N} ._,()+\/-]+$/u);
const codeSchema = z.object({ challengeId: z.string().uuid(), code: z.string().regex(/^\d{6}$/) }).strict();
/** Local runs and staging's fixed-code mode only (`testCountrySignIn`): the country of a master created by this sign-in. */
const testCountryCodeSchema = codeSchema.extend({ country: countrySchema.optional() }).strict();
type CodeInput = z.infer<typeof testCountryCodeSchema>;

export const deviceInfoSchema = z.object({ deviceModel: deviceText(100), osVersion: deviceText(50), appVersion: deviceText(50) }).strict();

@Injectable()
export class AuthService {
  private readonly config = configuration();
  private readonly vault = new SessionVault(this.config.secret);
  constructor(private readonly db: Database, @Inject(SupabaseAuth) private readonly provider: AuthGateway) {}
  async health() { if (!this.config.fixedTestAuth) await this.provider.health(); }
  private phoneAllowed(phone: string) { return this.config.fixedTestAuth || this.config.openSignIn || this.config.phones.includes(phone); }
  private get challengeProvider() { return this.config.fixedTestAuth ? 'staging-fixed-code' : 'supabase'; }

  async requestCode(body: unknown, ip: string, audience: Audience = 'master') {
    const { phone } = z.object({ phone: phoneSchema }).strict().parse(body);
    if (!this.phoneAllowed(phone)) throw new HttpException(this.config.hosted
      ? 'Этот номер не добавлен в список участников тестирования.'
      : 'Для локальной проверки используйте номер из DEV_PHONE_ALLOWLIST.', 400);
    const ipHash = createHmac('sha256', this.config.secret).update(ip).digest('hex');
    const id = randomUUID();
    const result = await this.db.transaction(async client => {
      // GoTrue OTP is phone-scoped, so sending for either audience invalidates previous challenges.
      for (const key of [`auth-ip:${ipHash}`, `auth-phone:${phone}`].sort()) await client.query('SELECT pg_advisory_xact_lock(hashtext($1))', [key]);
      // Hourly limits count sign-in and account-deletion codes together; the 60 s cooldown counts sign-in codes only.
      const limits = (await client.query(`SELECT
        count(*) FILTER (WHERE source='login' AND phone=$1 AND created_at > now()-interval '60 seconds') AS recent,
        count(*) FILTER (WHERE phone=$1) AS phone_hour,
        count(*) FILTER (WHERE ip_hash=$2) AS ip_hour
        FROM (
          SELECT 'login' AS source, phone, ip_hash, created_at FROM auth_challenges
          UNION ALL
          SELECT 'deletion', phone, ip_hash, created_at FROM account_deletion_challenges
        ) requests WHERE created_at > now()-interval '1 hour' AND (phone=$1 OR ip_hash=$2)`, [phone, ipHash])).rows[0];
      if (+limits.recent > 0 || +limits.phone_hour >= 10 || +limits.ip_hour >= 50) throw new HttpException('Слишком много запросов. Подождите перед повторной отправкой.', 429);
      await client.query('UPDATE auth_challenges SET consumed_at=now() WHERE phone=$1 AND consumed_at IS NULL', [phone]);
      // An account-deletion code on this phone is the same provider OTP, so it ends too (see AccountDeletionService.requestCode).
      await client.query('UPDATE account_deletion_challenges SET consumed_at=now() WHERE phone=$1 AND consumed_at IS NULL', [phone]);
      const row = await client.query(`INSERT INTO auth_challenges(id,phone,ip_hash,expires_at,audience,provider)
        VALUES($1,$2,$3,now()+interval '5 minutes',$4,$5) RETURNING expires_at`, [id, phone, ipHash, audience, this.challengeProvider]);
      return { challengeId: id, expiresAt: row.rows[0].expires_at, retryAfterSeconds: 60 };
    });
    try {
      if (!this.config.fixedTestAuth) await this.provider.requestCode(phone);
      await this.db.pool.query('UPDATE auth_challenges SET ready=true WHERE id=$1', [id]);
    } catch (error) {
      await this.db.pool.query('UPDATE auth_challenges SET consumed_at=now() WHERE id=$1', [id]);
      throw error;
    }
    return result;
  }

  private async verifyFor<T>(input: CodeInput, audience: Audience, createSession: (client: PoolClient, identity: LoginIdentity) => Promise<T>) {
    const { challengeId, code } = input;
    const result = await this.db.transaction(async client => {
      const challenge = (await client.query(`SELECT *, expires_at>now() AS valid_time FROM auth_challenges
        WHERE id=$1 AND audience=$2 AND provider=$3 AND ready FOR UPDATE`, [challengeId, audience, this.challengeProvider])).rows[0];
      if (!challenge || !this.phoneAllowed(challenge.phone) || challenge.consumed_at || !challenge.valid_time || challenge.attempts >= 5) return { invalid: true } as const;
      await client.query('UPDATE auth_challenges SET attempts=attempts+1 WHERE id=$1', [challengeId]);
      if (this.config.fixedTestAuth) {
        if (code !== '000000') return { invalid: true } as const;
        await client.query('UPDATE auth_challenges SET consumed_at=now() WHERE id=$1', [challengeId]);
        return { value: await createSession(client, { phone: challenge.phone, provider: null }) } as const;
      }
      let session: ProviderSession;
      try { session = await this.provider.verify(challenge.phone, code); }
      catch (error) {
        // Return, rather than throw, so failed attempts persist. Provider outages do not consume attempts.
        if (error instanceof UnauthorizedException) return { invalid: true } as const;
        await client.query('UPDATE auth_challenges SET attempts=attempts-1 WHERE id=$1', [challengeId]);
        return { error } as const;
      }
      if (session.user.phone !== challenge.phone) return { invalid: true } as const;
      await client.query('UPDATE auth_challenges SET consumed_at=now() WHERE id=$1', [challengeId]);
      return { value: await createSession(client, { phone: session.user.phone, provider: session }) } as const;
    });
    if ('error' in result) throw result.error;
    if ('invalid' in result) throw new UnauthorizedException('Код неверный, истёк или уже использован.');
    return result.value;
  }

  private async account(client: PoolClient, audience: Audience, identity: LoginIdentity, country: Country = defaultCountry) {
    const { accounts } = tables(audience);
    // Only a new master gets [country]: the conflict branches below never touch it, so an existing master keeps theirs.
    const master = audience === 'master';
    if (!identity.provider) {
      if (!this.config.fixedTestAuth) throw new UnauthorizedException();
      // Preserve existing profiles and their GoTrue bindings; test accounts are not verified identities.
      return (await client.query(`INSERT INTO ${accounts}(id,phone${master ? ',country' : ''}) VALUES($1,$2${master ? ',$3' : ''})
        ON CONFLICT(phone) DO UPDATE SET phone=EXCLUDED.phone RETURNING *`, [randomUUID(), identity.phone, ...(master ? [country] : [])])).rows[0];
    }
    const session = identity.provider;
    // Bind by verified phone only once, preserving all existing app IDs and booking links.
    const row = (await client.query(`INSERT INTO ${accounts}(id,phone,auth_user_id${master ? ',country' : ''}) VALUES($1,$2,$3${master ? ',$4' : ''})
      ON CONFLICT(phone) DO UPDATE SET auth_user_id=EXCLUDED.auth_user_id
      WHERE ${accounts}.auth_user_id IS NULL OR ${accounts}.auth_user_id=EXCLUDED.auth_user_id
      RETURNING *`, [randomUUID(), session.user.phone, session.user.id, ...(master ? [country] : [])])).rows[0];
    if (!row) throw new UnauthorizedException('Аккаунт связан с другой учётной записью.');
    return row;
  }
  private async saveSession(client: PoolClient, audience: Audience, accountId: string, provider: ProviderSession | null) {
    if (!provider && !this.config.fixedTestAuth) throw new UnauthorizedException();
    const { sessions, foreignKey } = tables(audience);
    const token = randomBytes(32).toString('base64url');
    const hash = digest(token);
    const row = (await client.query(`INSERT INTO ${sessions}(token_hash,${foreignKey},expires_at,provider_session)
      VALUES($1,$2,now()+make_interval(days => $4::int),$3) RETURNING expires_at`,
      [hash, accountId, provider ? this.vault.seal(provider, `${audience}:${hash}`) : fixedTestSession, sessionDays(audience)])).rows[0];
    return { token, expiresAt: row.expires_at };
  }
  async verify(body: unknown) {
    // Outside test sign-in the schema has no `country`, so .strict() rejects it before anything is stored.
    const input: CodeInput = (this.config.testCountrySignIn ? testCountryCodeSchema : codeSchema).parse(body);
    return this.verifyFor(input, 'master', async (client, identity) => {
      const row = await this.account(client, 'master', identity, input.country);
      await client.query('INSERT INTO booking_pages(master_id,slug) VALUES($1,$2) ON CONFLICT(master_id) DO NOTHING', [row.id, 'm-' + randomUUID().replaceAll('-', '')]);
      const session = await this.saveSession(client, 'master', row.id, identity.provider);
      return { ...session, master: { id: row.id, phone: row.phone, country: row.country, profile: row.profile, profileComplete: row.profile_complete } };
    });
  }
  async verifyCustomer(body: unknown) {
    return this.verifyFor(codeSchema.parse(body), 'customer', async (client, identity) => {
      const row = await this.account(client, 'customer', identity);
      return { ...await this.saveSession(client, 'customer', row.id, identity.provider), customer: { id: row.id, phone: row.phone } };
    });
  }

  async authenticate(hash: string, audience: Audience = 'master', logoutOnly = false) {
    const { sessions, accounts, foreignKey } = tables(audience);
    const result = await this.db.transaction(async client => {
      // Serializes refresh-token rotation across tabs, requests and API processes.
      const row = (await client.query(`SELECT s.*,a.id AS account_id,a.phone,a.auth_user_id FROM ${sessions} s
        JOIN ${accounts} a ON a.id=s.${foreignKey} WHERE s.token_hash=$1 AND s.expires_at>now()
        AND s.provider_session IS NOT NULL FOR UPDATE OF s`, [hash])).rows[0];
      if (!row || (!logoutOnly && !this.phoneAllowed(row.phone))) return null;
      // Possession of this scoped handle is sufficient to revoke it, even during an Auth outage.
      if (logoutOnly) return { accountId: row.account_id as string, phone: row.phone as string, expiresAt: row.expires_at as Date };
      if (row.provider_session === fixedTestSession) {
        if (!this.config.fixedTestAuth) return null;
        return { accountId: row.account_id as string, phone: row.phone as string, expiresAt: await this.renew(client, audience, hash, row.expires_at) };
      }
      let provider: ProviderSession;
      try { provider = this.vault.open(row.provider_session, `${audience}:${hash}`); }
      catch { await client.query(`DELETE FROM ${sessions} WHERE token_hash=$1`, [hash]); return null; }
      try {
        if (provider.expiresAt <= Date.now() + 60_000) {
          provider = await this.provider.refresh(provider.refreshToken);
          await client.query(`UPDATE ${sessions} SET provider_session=$2 WHERE token_hash=$1`, [hash, this.vault.seal(provider, `${audience}:${hash}`)]);
        }
        const user = await this.provider.user(provider.accessToken);
        if (user.id !== row.auth_user_id || user.phone !== row.phone || provider.user.id !== user.id) throw new UnauthorizedException();
      } catch (error) {
        if (error instanceof UnauthorizedException) { await client.query(`DELETE FROM ${sessions} WHERE token_hash=$1`, [hash]); return null; }
        // Preserve rotated tokens if a subsequent /user request has a temporary failure.
        return { error } as const;
      }
      return { accountId: row.account_id as string, phone: row.phone as string, expiresAt: await this.renew(client, audience, hash, row.expires_at) };
    });
    if (!result) throw new UnauthorizedException('Сессия закончилась. Войдите снова.');
    if ('error' in result) throw result.error;
    return result;
  }

  /** Moves a session's end forward on use (see [sessionDays]). */
  private async renew(client: PoolClient, audience: Audience, hash: string, expiresAt: Date): Promise<Date> {
    const { sessions } = tables(audience);
    const renewed = (await client.query(`UPDATE ${sessions} SET expires_at=now()+make_interval(days => $2::int)
      WHERE token_hash=$1 AND expires_at<now()+make_interval(days => $2::int - $3::int) RETURNING expires_at`,
      [hash, sessionDays(audience), renewAfterDays])).rows[0];
    return renewed?.expires_at ?? expiresAt;
  }

  /**
   * The master's app reports the phone it runs on: model (`iPhone15,2`, `Xiaomi 23021RAA2Y`),
   * OS (`iOS 18.1`, `Android 14`) and app version (`1.4.0 (52)`). Stored on this session only.
   */
  async reportDevice(masterId: string, hash: string, body: unknown) {
    const input = deviceInfoSchema.parse(body);
    await this.db.pool.query(`UPDATE sessions SET device_model=$3, os_version=$4, app_version=$5, device_reported_at=now()
      WHERE master_id=$1 AND token_hash=$2`, [masterId, hash, input.deviceModel, input.osVersion, input.appVersion]);
    return { ok: true };
  }

  async logout(hash: string, audience: Audience = 'master') {
    const { sessions } = tables(audience);
    const row = (await this.db.pool.query(`DELETE FROM ${sessions} WHERE token_hash=$1 RETURNING provider_session`, [hash])).rows[0];
    await this.revokeProviderSession(hash, row?.provider_session, audience);
    return { ok: true };
  }

  // Best effort: the local session is already gone, so a provider outage must not fail the caller.
  async revokeProviderSession(hash: string, sealed: string | null | undefined, audience: Audience = 'master') {
    if (!sealed || sealed === fixedTestSession) return;
    try { await this.provider.logout(this.vault.open(sealed, `${audience}:${hash}`).accessToken); }
    catch { console.warn('Supabase logout unavailable; the local session has been revoked.'); }
  }
}

@Injectable()
export class SessionGuard implements CanActivate {
  constructor(private readonly auth: AuthService) {}
  async canActivate(context: ExecutionContext) {
    const request = context.switchToHttp().getRequest<AuthenticatedRequest>();
    const header = request.headers.authorization;
    if (!header?.match(/^Bearer [A-Za-z0-9_-]{43}$/)) throw new UnauthorizedException('Войдите в аккаунт.');
    const hash = digest(header.slice(7));
    const session = await this.auth.authenticate(hash, 'master', request.method === 'DELETE' && request.path === '/v1/auth/session');
    request.masterId = session.accountId; request.sessionHash = hash;
    return true;
  }
}
