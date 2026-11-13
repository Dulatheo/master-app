import { CanActivate, ExecutionContext, ForbiddenException, Injectable, UnauthorizedException } from '@nestjs/common';
import { createHmac, timingSafeEqual } from 'node:crypto';
import { Request, Response } from 'express';
import { AuthService, digest } from './auth';
import { configuration } from './config';

export const customerCookie = 'masterapp_customer';
export type CustomerRequest = Request & { customerId: string; customerPhone: string; customerSessionHash: string; customerExpiresAt: Date };
export const csrfToken = (sessionHash: string) => createHmac('sha256', configuration().secret).update(`customer-csrf:${sessionHash}`).digest('hex');
export function setCustomerCookie(res: Response, token: string, expires: Date) {
  res.cookie(customerCookie, token, { httpOnly: true, sameSite: 'lax', secure: process.env.NODE_ENV === 'production', path: '/v1', expires });
  res.clearCookie(customerCookie, { path: '/v1/customer', httpOnly: true, sameSite: 'lax' });
}

@Injectable()
export class CustomerOriginGuard implements CanActivate {
  canActivate(context: ExecutionContext) {
    const req = context.switchToHttp().getRequest<Request>();
    if (['GET', 'HEAD'].includes(req.method)) return true;
    if (!req.is('application/json') || req.headers['sec-fetch-site'] === 'cross-site'
        || (req.headers.origin && req.headers.origin !== (configuration().publicOrigin ?? `${req.protocol}://${req.get('host')}`))) {
      throw new ForbiddenException('Откройте страницу записи и повторите действие.');
    }
    return true;
  }
}

@Injectable()
export class CustomerSessionGuard implements CanActivate {
  constructor(private readonly auth: AuthService) {}
  async canActivate(context: ExecutionContext) {
    const req = context.switchToHttp().getRequest<CustomerRequest>();
    const token = req.headers.cookie?.match(/(?:^|;\s*)masterapp_customer=([A-Za-z0-9_-]{43})(?:;|$)/)?.[1];
    if (!token) throw new UnauthorizedException('Подтвердите номер телефона.');
    const hash = digest(token);
    if (!['GET', 'HEAD'].includes(req.method)) {
      const supplied = req.headers['x-csrf-token'];
      const expected = csrfToken(hash);
      if (typeof supplied !== 'string' || !/^[a-f0-9]{64}$/.test(supplied)
          || !timingSafeEqual(Buffer.from(supplied), Buffer.from(expected))) throw new ForbiddenException('Обновите страницу и повторите действие.');
    }
    const logout = req.method === 'DELETE' && req.path === '/v1/customer/session';
    let session;
    try {
      session = await this.auth.authenticate(hash, 'customer', logout);
    } catch (error) {
      if (error instanceof UnauthorizedException && req.method === 'GET' && req.path === '/v1/customer/session') {
        const res = context.switchToHttp().getResponse<Response>();
        for (const path of ['/v1', '/v1/customer']) res.clearCookie(customerCookie, { path, httpOnly: true, sameSite: 'lax' });
      }
      throw error;
    }
    req.customerId = session.accountId; req.customerPhone = session.phone;
    req.customerSessionHash = hash; req.customerExpiresAt = session.expiresAt;
    if (!logout) setCustomerCookie(context.switchToHttp().getResponse<Response>(), token, session.expiresAt);
    return true;
  }
}


// Public pages remain anonymous, but a supplied customer session must be checked.
@Injectable()
export class OptionalCustomerSessionGuard implements CanActivate {
  constructor(private readonly auth: AuthService) {}
  async canActivate(context: ExecutionContext) {
    const req = context.switchToHttp().getRequest<CustomerRequest>();
    const token = req.headers.cookie?.match(/(?:^|;\s*)masterapp_customer=([A-Za-z0-9_-]{43})(?:;|$)/)?.[1];
    if (!token) return true;
    const session = await this.auth.authenticate(digest(token), 'customer');
    req.customerPhone = session.phone;
    // Using the session renewed it; the cookie follows, whichever request came first.
    setCustomerCookie(context.switchToHttp().getResponse<Response>(), token, session.expiresAt);
    return true;
  }
}
