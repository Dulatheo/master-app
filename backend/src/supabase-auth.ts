import { HttpException, Injectable, ServiceUnavailableException, UnauthorizedException } from '@nestjs/common';
import { z } from 'zod';
import { configuration } from './config';

const userSchema = z.object({ id: z.string().uuid(), phone: z.string().regex(/^\+?[1-9]\d{6,14}$/), phone_confirmed_at: z.string().min(1) });
const sessionSchema = z.object({ access_token: z.string().min(1), refresh_token: z.string().min(1), expires_in: z.number().positive(), user: userSchema });
export type AuthUser = { id: string; phone: string };
export type ProviderSession = { accessToken: string; refreshToken: string; expiresAt: number; user: AuthUser };
export interface AuthGateway {
  health(): Promise<void>;
  requestCode(phone: string): Promise<void>;
  verify(phone: string, code: string): Promise<ProviderSession>;
  refresh(token: string): Promise<ProviderSession>;
  user(token: string): Promise<AuthUser>;
  logout(token: string): Promise<void>;
}

@Injectable()
export class SupabaseAuth implements AuthGateway {
  private readonly config = configuration();
  private async call(path: string, method: string, body?: unknown, token?: string): Promise<unknown> {
    let response: Response;
    try {
      response = await fetch(this.config.authURL + path, { method, redirect: 'error', signal: AbortSignal.timeout(8000),
        headers: { 'Content-Type': 'application/json', ...(this.config.authKey ? { apikey: this.config.authKey } : {}),
          ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: body === undefined ? undefined : JSON.stringify(body) });
    } catch { throw new ServiceUnavailableException('Сервис входа недоступен. Проверьте, что Supabase Auth запущен.'); }
    if (response.status === 429) throw new HttpException('Слишком много запросов. Подождите перед повторной отправкой.', 429);
    if (!response.ok) {
      // Never expose upstream bodies: they may contain account or provider details.
      const error = await response.json().catch(() => ({})) as { error_code?: string };
      if (['otp_expired', 'invalid_credentials', 'refresh_token_not_found', 'refresh_token_already_used', 'session_not_found', 'session_expired', 'user_not_found', 'user_banned', 'bad_jwt'].includes(error.error_code ?? '')
          || (token && response.status === 401)) throw new UnauthorizedException('Код или сессия недействительны. Войдите снова.');
      throw new ServiceUnavailableException('Не удалось выполнить вход. Попробуйте позже.');
    }
    if (response.status === 204) return null;
    return response.json().catch(() => { throw new ServiceUnavailableException('Некорректный ответ сервиса входа.'); });
  }
  private parseUser(value: unknown): AuthUser {
    const parsed = userSchema.safeParse(value);
    if (!parsed.success) throw new UnauthorizedException('Номер телефона не подтверждён.');
    return { id: parsed.data.id, phone: '+' + parsed.data.phone.replace(/^\+/, '') };
  }
  private parseSession(value: unknown): ProviderSession {
    const parsed = sessionSchema.safeParse(value);
    if (!parsed.success) throw new ServiceUnavailableException('Некорректный ответ сервиса входа.');
    return { accessToken: parsed.data.access_token, refreshToken: parsed.data.refresh_token,
      expiresAt: Date.now() + parsed.data.expires_in * 1000, user: this.parseUser(parsed.data.user) };
  }
  async requestCode(phone: string) { await this.call('/otp', 'POST', { phone, channel: 'sms', create_user: true }); }
  async health() { await this.call('/health', 'GET'); }
  async verify(phone: string, code: string) { return this.parseSession(await this.call('/verify', 'POST', { phone, token: code, type: 'sms' })); }
  async refresh(token: string) { return this.parseSession(await this.call('/token?grant_type=refresh_token', 'POST', { refresh_token: token })); }
  async user(token: string) { return this.parseUser(await this.call('/user', 'GET', undefined, token)); }
  async logout(token: string) { await this.call('/logout?scope=local', 'POST', undefined, token); }
}
