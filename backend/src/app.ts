import 'reflect-metadata';
import { ArgumentsHost, Body, Catch, Controller, Delete, ExceptionFilter, Get, HttpCode, HttpException, Module, Param, Post, Put, Query, Req, UseGuards } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import { json, Request, Response } from 'express';
import helmet from 'helmet';
import { ZodError } from 'zod';
import { AuthenticatedRequest, AuthService, CodeDelivery, SessionGuard } from './auth';
import { Database } from './database';
import { WorkspaceService } from './workspace';

@Catch()
class ApiErrors implements ExceptionFilter {
  catch(error: unknown, host: ArgumentsHost) {
    let status = 500;
    let message = 'Не удалось выполнить запрос. Попробуйте ещё раз.';
    if (error instanceof ZodError) { status = 400; message = error.issues.map(i => `${i.path.join('.')}: ${i.message}`).join('; '); }
    else if (error instanceof HttpException) { status = error.getStatus(); message = error.message; }
    else if ((error as { code?: string })?.code === '23P01') { status = 409; message = 'Это время уже занято. Выберите другое окно.'; }
    else if ((error as { code?: string })?.code === '23505') { status = 409; message = 'Клиент с таким номером уже существует.'; }
    else if ((error as { type?: string })?.type === 'entity.parse.failed') { status = 400; message = 'Некорректный JSON.'; }
    else if ((error as { type?: string })?.type === 'entity.too.large') { status = 413; message = 'Слишком большой запрос.'; }
    else console.error('Request failed:', error instanceof Error ? error.name : 'unknown error');
    host.switchToHttp().getResponse<Response>().status(status).json({ statusCode: status, message });
  }
}

@Controller('v1')
class PublicController {
  constructor(private readonly auth: AuthService, private readonly db: Database) {}
  @Get('health') async health() { await this.db.pool.query('SELECT 1'); return { status: 'ok', database: 'connected', authDelivery: 'console', environment: 'local' }; }
  @Post('auth/request-code') @HttpCode(200) requestCode(@Body() body: unknown, @Req() request: Request) { return this.auth.requestCode(body, request.socket.remoteAddress ?? 'unknown'); }
  @Post('auth/verify') @HttpCode(200) verify(@Body() body: unknown) { return this.auth.verify(body); }
}

@Controller('v1')
@UseGuards(SessionGuard)
class PrivateController {
  constructor(private readonly workspace: WorkspaceService, private readonly auth: AuthService) {}
  @Get('workspace') snapshot(@Req() req: AuthenticatedRequest) { return this.workspace.snapshot(req.masterId); }
  @Put('profile') profile(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.workspace.saveProfile(req.masterId, body); }
  @Post('clients') clients(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.workspace.addClient(req.masterId, body); }
  @Post('bookings') bookings(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.workspace.createBookings(req.masterId, body); }
  @Put('bookings/:id/cancel') cancel(@Req() req: AuthenticatedRequest, @Param('id') id: string) { return this.workspace.cancel(req.masterId, id); }
  @Post('breaks') breaks(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.workspace.addBreak(req.masterId, body); }
  @Put('closed-days/:day') closed(@Req() req: AuthenticatedRequest, @Param('day') day: string, @Body() body: unknown) { return this.workspace.closeDay(req.masterId, day, body); }
  @Get('availability') availability(@Req() req: AuthenticatedRequest, @Query('day') day: string, @Query('minutes') minutes: string) { return this.workspace.availability(req.masterId, day, minutes); }
  @Delete('auth/session') logout(@Req() req: AuthenticatedRequest) { return this.auth.logout(req.sessionHash); }
}

export async function createApp(options: { delivery?: CodeDelivery; database?: Database; quiet?: boolean } = {}) {
  // Test overrides use the same controllers, guards and HTTP stack as the app.
  @Module({ controllers: [PublicController, PrivateController], providers: [
    options.database ? { provide: Database, useValue: options.database } : Database,
    options.delivery ? { provide: CodeDelivery, useValue: options.delivery } : CodeDelivery,
    AuthService, SessionGuard, WorkspaceService,
  ] })
  class RuntimeModule {}
  const app = await NestFactory.create(RuntimeModule, { bodyParser: false, logger: options.quiet ? false : ['log', 'warn', 'error'] });
  app.use(helmet());
  app.use(json({ limit: '128kb' }));
  app.useGlobalFilters(new ApiErrors());
  app.enableShutdownHooks();
  return app;
}
