import { CanActivate, ExecutionContext, ForbiddenException, Injectable, UnauthorizedException } from '@nestjs/common';
import { createHmac, timingSafeEqual } from 'node:crypto';
import { Request, Response } from 'express';
import { digest } from './auth';
import { configuration } from './config';
import { Database } from './database';

export const customerCookie = 'masterapp_customer';
export type CustomerRequest = Request & { customerId: string; customerPhone: string; customerSessionHash: string; customerExpiresAt: Date };
export const csrfToken = (sessionHash: string) => createHmac('sha256', configuration().secret).update(`customer-csrf:${sessionHash}`).digest('hex');
export function setCustomerCookie(res: Response, token: string, expires: Date) {
  res.cookie(customerCookie, token, { httpOnly: true, sameSite: 'lax', secure: process.env.NODE_ENV === 'production', path: '/v1/customer', expires });
}

@Injectable()
export class CustomerOriginGuard implements CanActivate {
  canActivate(context: ExecutionContext) {
    const req = context.switchToHttp().getRequest<Request>();
    if (['GET', 'HEAD'].includes(req.method)) return true;
    if (!req.is('application/json') || req.headers['sec-fetch-site'] === 'cross-site'
        || (req.headers.origin && req.headers.origin !== `${req.protocol}://${req.get('host')}`)) {
      throw new ForbiddenException('Откройте страницу записи и повторите действие.');
    }
    return true;
  }
}

@Injectable()
export class CustomerSessionGuard implements CanActivate {
  constructor(private readonly db: Database) {}
  async canActivate(context: ExecutionContext) {
    const req = context.switchToHttp().getRequest<CustomerRequest>();
    const token = req.headers.cookie?.match(/(?:^|;\s*)masterapp_customer=([A-Za-z0-9_-]{43})(?:;|$)/)?.[1];
    if (!token) throw new UnauthorizedException('Подтвердите номер телефона.');
    const hash = digest(token);
    const row = (await this.db.pool.query(`SELECT s.customer_id,c.phone,s.expires_at FROM customer_sessions s
      JOIN customers c ON c.id=s.customer_id WHERE s.token_hash=$1 AND s.expires_at>now()`, [hash])).rows[0];
    if (!row) throw new UnauthorizedException('Сессия закончилась. Подтвердите номер снова.');
    if (!['GET', 'HEAD'].includes(req.method)) {
      const supplied = req.headers['x-csrf-token'];
      const expected = csrfToken(hash);
      if (typeof supplied !== 'string' || !/^[a-f0-9]{64}$/.test(supplied)
          || !timingSafeEqual(Buffer.from(supplied), Buffer.from(expected))) throw new ForbiddenException('Обновите страницу и повторите действие.');
    }
    req.customerId = row.customer_id; req.customerPhone = row.phone;
    req.customerSessionHash = hash; req.customerExpiresAt = row.expires_at;
    return true;
  }
}
