import 'reflect-metadata';
import { ArgumentsHost, Body, Catch, Controller, Delete, ExceptionFilter, Get, Headers, HttpCode, HttpException, Module, Param, Post, Put, Query, Req, Res, UseGuards } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import { json, static as serveStatic, Request, Response } from 'express';
import helmet from 'helmet';
import { ZodError } from 'zod';
import { AuthenticatedRequest, AuthService, SessionGuard } from './auth';
import { Database } from './database';
import { WorkspaceService } from './workspace';
import { NotificationsService } from './notifications';
import { PhotoService } from './photos';
import { ExpensesService } from './expenses';
import { ReportsService } from './reports';
import { PushService, PUSH_TRANSPORTS } from './push';
import { PushTransport, transportsFromEnv } from './push-delivery';
import { ClientRemindersService, REMINDER_SENDER, ReminderSender, reminderSenderFromEnv } from './client-reminders';
import { resolve } from 'node:path';
import { CustomerBookingService } from './customer-booking';
import { CustomerOriginGuard, OptionalCustomerSessionGuard, CustomerSessionGuard, CustomerRequest, csrfToken, customerCookie, setCustomerCookie } from './customer-auth';
import { digest } from './auth';
import { AccountDeletionService } from './account-deletion';
import { AuthGateway, SupabaseAuth } from './supabase-auth';
import { configuration, isLocalPeer } from './config';
import { supportContacts } from './support';
import { AppUpdatesService } from './app-updates';
import { GooglePlay } from './google-play';
import { APPLE_ROOTS, appleRootsProvider, GOOGLE_PLAY, googlePlayProvider, SubscriptionsService } from './subscriptions';
import { ClientContactService, clientContactPath } from './client-contact';
import { ReminderSettingsService } from './reminder-settings';
import { TextSender, textSenderFromEnv, WHATSAPP_TEXT_SENDER, WhatsAppRepliesService } from './whatsapp-replies';
import { WHATSAPP_WEBHOOK, WhatsAppWebhookConfig, whatsappWebhookConfiguration, whatsappWebhookPath, WhatsAppWebhookService } from './whatsapp-webhook';

const webDirectory = resolve(__dirname, '../../../web');

@Controller(clientContactPath)
class ClientContactLinkController {
  constructor(private readonly contact: ClientContactService) {}
  /** The "Write to the master" button of a WhatsApp reminder: on to the master's WhatsApp, or a short page. */
  @Get(':code') async open(@Param('code') code: string, @Res() res: Response) {
    const target = await this.contact.target(code);
    res.set({ 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' });
    if (target) { res.redirect(302, target); return; }
    res.status(404).type('html').send(this.contact.unavailablePage());
  }
}

@Controller()
class BookingWebController {
  // Relative to `root`: send() refuses an absolute path through a dot-folder (a checkout under `.claude/`).
  @Get('book/:slug') page(@Res() res: Response) { res.set('Cache-Control', 'no-store').sendFile('index.html', { root: webDirectory }); }
}

@Controller('v1/public/masters')
@UseGuards(OptionalCustomerSessionGuard)
class BookingPublicController {
  constructor(private readonly booking: CustomerBookingService) {}
  @Get(':slug') profile(@Param('slug') slug: string, @Req() req: CustomerRequest) { return this.booking.publicProfile(slug, req.customerPhone); }
  @Get(':slug/availability') availability(@Param('slug') slug: string, @Query('day') day: string, @Query('services') services: string, @Req() req: CustomerRequest) { return this.booking.availability(slug, day, services, req.customerPhone); }
  @Post(':slug/client-access') @HttpCode(200) @UseGuards(CustomerOriginGuard) clientAccess(@Param('slug') slug: string, @Body() body: unknown) { return this.booking.checkClientAccess(slug, body); }
  @Get(':slug/photos/:id') async photo(@Param('slug') slug: string, @Param('id') id: string, @Req() req: CustomerRequest, @Res() res: Response) {
    res.set({ 'Content-Type': 'image/jpeg', 'Cache-Control': 'no-store' }).send(await this.booking.photo(slug, id, req.customerPhone));
  }
}

@Controller('v1/customer/auth')
@UseGuards(CustomerOriginGuard)
class CustomerAuthController {
  constructor(private readonly auth: AuthService) {}
  @Post('request-code') @HttpCode(200) request(@Body() body: unknown, @Req() req: Request) { return this.auth.requestCode(body, req.ip ?? 'unknown', 'customer'); }
  @Post('verify') @HttpCode(200) async verify(@Body() body: unknown, @Res({ passthrough: true }) res: Response) {
    const session = await this.auth.verifyCustomer(body);
    setCustomerCookie(res, session.token, session.expiresAt);
    return { phone: session.customer.phone, expiresAt: session.expiresAt, csrfToken: csrfToken(digest(session.token)) };
  }
}

@Controller('v1/customer')
@UseGuards(CustomerOriginGuard, CustomerSessionGuard)
class CustomerController {
  constructor(private readonly booking: CustomerBookingService, private readonly auth: AuthService) {}
  // CustomerSessionGuard already re-set the cookie with the renewed end.
  @Get('session') session(@Req() req: CustomerRequest) {
    return { phone: req.customerPhone, expiresAt: req.customerExpiresAt, csrfToken: csrfToken(req.customerSessionHash) }; }
  @Delete('session') async logout(@Req() req: CustomerRequest, @Res({ passthrough: true }) res: Response) {
    await this.auth.logout(req.customerSessionHash, 'customer');
    res.clearCookie(customerCookie, { path: '/v1/customer', httpOnly: true, sameSite: 'lax' });
    res.clearCookie(customerCookie, { path: '/v1', httpOnly: true, sameSite: 'lax' });
    return { ok: true };
  }
  @Get('bookings/:id') bookingDetail(@Req() req: CustomerRequest, @Param('id') id: string) { return this.booking.booking(req.customerId, id); }
  @Get('bookings') bookings(@Req() req: CustomerRequest) { return this.booking.bookings(req.customerId); }
  @Post('masters/:slug/bookings') create(@Req() req: CustomerRequest, @Param('slug') slug: string, @Body() body: unknown) { return this.booking.create(slug, req.customerId, req.customerPhone, body); }
  @Put('bookings/:id/cancel') cancel(@Req() req: CustomerRequest, @Param('id') id: string) { return this.booking.cancel(req.customerId, id); }
}


@Catch()
class ApiErrors implements ExceptionFilter {
  catch(error: unknown, host: ArgumentsHost) {
    let status = 500;
    let message = 'Не удалось выполнить запрос. Попробуйте ещё раз.';
    let key: string | undefined;
    if (error instanceof ZodError) { status = 400; message = error.issues.map(i => `${i.path.join('.')}: ${i.message}`).join('; '); }
    else if (error instanceof HttpException) {
      status = error.getStatus(); message = error.message;
      // A localization key lets the apps show the error in the master's language instead of [message].
      const body = error.getResponse();
      if (typeof body === 'object' && body !== null && typeof (body as { key?: unknown }).key === 'string') key = (body as { key: string }).key;
    }
    else if ((error as { code?: string })?.code === '23P01') { status = 409; message = 'Это время уже занято. Выберите другое окно.'; }
    else if ((error as { code?: string })?.code === '23505') { status = 409; message = 'Клиент с таким номером уже существует.'; }
    else if ((error as { type?: string })?.type === 'entity.parse.failed') { status = 400; message = 'Некорректный JSON.'; }
    else if ((error as { type?: string })?.type === 'entity.too.large') { status = 413; message = 'Слишком большой запрос.'; }
    else console.error('Request failed:', error instanceof Error ? error.name : 'unknown error');
    host.switchToHttp().getResponse<Response>().status(status).json(key ? { statusCode: status, message, key } : { statusCode: status, message });
  }
}

@Controller('v1')
class PublicController {
  constructor(private readonly auth: AuthService, private readonly db: Database, private readonly appUpdates: AppUpdatesService, private readonly subscriptions: SubscriptionsService) {}
  /** App Store Server Notifications V2 (App Store Connect → App Information). Apple signs them; nothing else is trusted. */
  @Post('app-store/notifications') @HttpCode(200) async appStoreNotification(@Body() body: unknown) { await this.subscriptions.appleNotification(body); return {}; }
  /** Google Play real-time developer notifications, a Pub/Sub push subscription with authentication on. */
  @Post('google-play/notifications') @HttpCode(200) async googlePlayNotification(@Headers('authorization') authorization: string | undefined, @Body() body: unknown) {
    await this.subscriptions.googleNotification(authorization, body); return {};
  }
  @Get('app-config') appConfig(@Query() query: Record<string, unknown>) { return this.appUpdates.configuration(query); }
  @Get('health') async health() { await this.db.pool.query('SELECT 1'); await this.auth.health(); const config = configuration(); return { status: 'ok', database: 'connected', authDelivery: config.fixedTestAuth ? 'staging-fixed-code' : 'supabase', environment: config.environment }; }
  @Get('support') support() { return supportContacts(); }
  @Post('auth/request-code') @HttpCode(200) requestCode(@Body() body: unknown, @Req() request: Request) { return this.auth.requestCode(body, request.ip ?? 'unknown'); }
  @Post('auth/verify') @HttpCode(200) verify(@Body() body: unknown) { return this.auth.verify(body); }
}

/** The request body exactly as received: the WhatsApp webhook signature is computed over it. */
type RawBodyRequest = Request & { rawBody?: Buffer };

@Controller(whatsappWebhookPath.slice(1))
class WhatsAppWebhookController {
  constructor(private readonly webhook: WhatsAppWebhookService, private readonly replies: WhatsAppRepliesService) {}
  @Get() verify(@Query() query: Record<string, unknown>, @Res() res: Response) { res.type('text/plain').send(this.webhook.challenge(query)); }
  @Post() @HttpCode(200) async receive(@Headers('x-hub-signature-256') signature: string | undefined, @Req() req: RawBodyRequest) {
    await this.replies.handle(this.webhook.receive(signature, req.rawBody));
    return {};
  }
}

@Controller('v1')
@UseGuards(SessionGuard)
class PrivateController {
  constructor(private readonly workspace: WorkspaceService, private readonly notificationFeed: NotificationsService, private readonly auth: AuthService, private readonly photos: PhotoService, private readonly booking: CustomerBookingService, private readonly expenses: ExpensesService, private readonly reports: ReportsService, private readonly accountDeletion: AccountDeletionService, private readonly push: PushService, private readonly subscriptions: SubscriptionsService, private readonly contacts: ClientContactService, private readonly reminderDefaults: ReminderSettingsService) {}
  @Get('photos/:id') async photo(@Req() req: AuthenticatedRequest, @Param('id') id: string, @Res() res: Response) {
    const bytes = await this.photos.get(req.masterId, id);
    res.set({ 'Content-Type': 'image/jpeg', 'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff' }).send(bytes);
  }
  @Put('booking-page') bookingPage(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.booking.setEnabled(req.masterId, body); }
  @Get('subscription') subscription(@Req() req: AuthenticatedRequest) { return this.subscriptions.plan(req.masterId); }
  @Post('subscriptions/apple') @HttpCode(200) applePurchase(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.subscriptions.apple(req.masterId, body); }
  @Post('subscriptions/google') @HttpCode(200) googlePurchase(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.subscriptions.google(req.masterId, body); }
  @Get('workspace') snapshot(@Req() req: AuthenticatedRequest) { return this.workspace.snapshot(req.masterId); }
  @Get('home') home(@Req() req: AuthenticatedRequest) { return this.workspace.home(req.masterId); }
  @Get('marked-days') markedDays(@Req() req: AuthenticatedRequest) { return this.workspace.markedDays(req.masterId); }
  @Get('days/:day') day(@Req() req: AuthenticatedRequest, @Param('day') day: string) { return this.workspace.day(req.masterId, day); }
  @Get('clients') clientList(@Req() req: AuthenticatedRequest) { return this.workspace.clients(req.masterId); }
  @Get('client-groups') clientGroups(@Req() req: AuthenticatedRequest, @Query() query: Record<string, string>) { return this.workspace.clientGroups(req.masterId, query); }
  @Put('client-groups') saveClientGroups(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.workspace.saveClientGroups(req.masterId, body); }
  @Get('clients/:id') clientCard(@Req() req: AuthenticatedRequest, @Param('id') id: string) { return this.workspace.clientCard(req.masterId, id); }
  @Put('clients/:id') updateClient(@Req() req: AuthenticatedRequest, @Param('id') id: string, @Body() body: unknown) { return this.workspace.updateClient(req.masterId, id, body); }
  @Get('clients/:id/visits') clientVisits(@Req() req: AuthenticatedRequest, @Param('id') id: string) { return this.workspace.clientVisits(req.masterId, id); }
  @Get('history') history(@Req() req: AuthenticatedRequest, @Query('period') period?: string, @Query('filter') filter?: string, @Query('limit') limit?: string, @Query('cursor') cursor?: string) { return this.workspace.history(req.masterId, { period, filter, limit, cursor }); }
  @Get('booking-page') bookingPageView(@Req() req: AuthenticatedRequest) { return this.workspace.bookingPageView(req.masterId); }
  @Get('custom-services') customServices(@Req() req: AuthenticatedRequest) { return this.workspace.listCustomServices(req.masterId); }
  @Get('closed-days') closedDays(@Req() req: AuthenticatedRequest) { return this.workspace.listClosedDays(req.masterId); }
  @Get('booking-requests') pendingRequests(@Req() req: AuthenticatedRequest) { return this.workspace.pendingRequests(req.masterId); }
  @Get('notifications') notifications(@Req() req: AuthenticatedRequest, @Query('filter') filter?: string, @Query('limit') limit?: string, @Query('cursor') cursor?: string, @Query('confirmations') confirmations?: string) {
    return this.notificationFeed.feed(req.masterId, { filter, limit, cursor, confirmations });
  }
  @Put('notifications/:id/read') markNotificationRead(@Req() req: AuthenticatedRequest, @Param('id') id: string, @Query('confirmations') confirmations?: string) { return this.notificationFeed.markRead(req.masterId, id, confirmations); }
  @Post('profile/preview') previewProfile(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.workspace.previewProfile(req.masterId, body); }
  @Put('profile') profile(@Req() req: AuthenticatedRequest, @Body() body: unknown, @Query('confirmationToken') token?: string) { return this.workspace.saveProfile(req.masterId, body, token); }
  @Get('promotions') promotions(@Req() req: AuthenticatedRequest) { return this.workspace.promotions(req.masterId); }
  @Post('promotions') createPromotion(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.workspace.savePromotion(req.masterId, body); }
  @Put('promotions/:id') updatePromotion(@Req() req: AuthenticatedRequest, @Param('id') id: string, @Body() body: unknown) { return this.workspace.savePromotion(req.masterId, body, id); }
  @Put('promotions/:id/stop') stopPromotion(@Req() req: AuthenticatedRequest, @Param('id') id: string) { return this.workspace.stopPromotion(req.masterId, id); }
  @Delete('promotions/:id') deletePromotion(@Req() req: AuthenticatedRequest, @Param('id') id: string) { return this.workspace.deletePromotion(req.masterId, id); }
  @Get('expenses') expenseMonth(@Req() req: AuthenticatedRequest, @Query('month') month?: string) { return this.expenses.month(req.masterId, month); }
  @Post('expenses') createExpense(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.expenses.save(req.masterId, body); }
  @Put('expenses/:id') updateExpense(@Req() req: AuthenticatedRequest, @Param('id') id: string, @Body() body: unknown) { return this.expenses.save(req.masterId, body, id); }
  @Put('expenses/:id/stop') stopExpense(@Req() req: AuthenticatedRequest, @Param('id') id: string) { return this.expenses.stop(req.masterId, id); }
  @Delete('expenses/:id') deleteExpense(@Req() req: AuthenticatedRequest, @Param('id') id: string) { return this.expenses.delete(req.masterId, id); }
  @Get('reports/month') reportMonth(@Req() req: AuthenticatedRequest, @Query('month') month?: string) { return this.reports.month(req.masterId, month); }
  @Put('clients/:id/discount') setDiscount(@Req() req: AuthenticatedRequest, @Param('id') id: string, @Body() body: unknown) { return this.workspace.setClientDiscount(req.masterId, id, body); }
  @Delete('clients/:id/discount') removeDiscount(@Req() req: AuthenticatedRequest, @Param('id') id: string) { return this.workspace.setClientDiscount(req.masterId, id, null); }
  @Delete('clients/:id') deleteClient(@Req() req: AuthenticatedRequest, @Param('id') id: string) { return this.workspace.deleteClient(req.masterId, id); }
  @Put('clients/:id/block') blockClient(@Req() req: AuthenticatedRequest, @Param('id') id: string, @Body() body: unknown) { return this.workspace.setClientBlocked(req.masterId, id, body); }
  @Post('clients') clients(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.workspace.addClient(req.masterId, body); }
  @Post('custom-services') customService(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.workspace.addCustomService(req.masterId, body); }
  @Delete('custom-services/:id') deleteCustomService(@Req() req: AuthenticatedRequest, @Param('id') id: string) { return this.workspace.deleteCustomService(req.masterId, id); }
  @Post('bookings') bookings(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.workspace.createBookings(req.masterId, body); }
  @Get('bookings/:id') bookingDetail(@Req() req: AuthenticatedRequest, @Param('id') id: string) { return this.workspace.booking(req.masterId, id); }
  @Put('bookings/:id/confirm') confirm(@Req() req: AuthenticatedRequest, @Param('id') id: string) { return this.workspace.confirm(req.masterId, id); }
  @Put('bookings/:id/cancel') cancel(@Req() req: AuthenticatedRequest, @Param('id') id: string) { return this.workspace.cancel(req.masterId, id); }
  @Put('bookings/:id/restore') restore(@Req() req: AuthenticatedRequest, @Param('id') id: string) { return this.workspace.restore(req.masterId, id); }
  @Put('bookings/:id/attendance') attendance(@Req() req: AuthenticatedRequest, @Param('id') id: string, @Body() body: unknown) { return this.workspace.setAttendance(req.masterId, id, body); }
  @Put('bookings/:id/amount') amount(@Req() req: AuthenticatedRequest, @Param('id') id: string, @Body() body: unknown) { return this.workspace.setAmount(req.masterId, id, body); }
  @Put('bookings/:id/note') note(@Req() req: AuthenticatedRequest, @Param('id') id: string, @Body() body: unknown) { return this.workspace.setNote(req.masterId, id, body); }
  @Post('breaks') breaks(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.workspace.addBreak(req.masterId, body); }
  @Put('closed-days/:day') closed(@Req() req: AuthenticatedRequest, @Param('day') day: string, @Body() body: unknown) { return this.workspace.closeDay(req.masterId, day, body); }
  @Get('availability') availability(@Req() req: AuthenticatedRequest, @Query('day') day: string, @Query('minutes') minutes: string, @Query('buffer') buffer?: string) { return this.workspace.availability(req.masterId, day, minutes, buffer); }
  @Put('push-devices/current') registerPushDevice(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.push.registerDevice(req.masterId, req.sessionHash, body); }
  @Delete('push-devices/current') removePushDevice(@Req() req: AuthenticatedRequest) { return this.push.removeDevice(req.masterId, req.sessionHash); }
  /** The "Write to the master" button in WhatsApp reminders (`client-contact.ts`). */
  /** When reminders go out by default (`reminder-settings.ts`). */
  @Get('reminder-settings') reminderSettings(@Req() req: AuthenticatedRequest) { return this.reminderDefaults.get(req.masterId); }
  @Put('reminder-settings') saveReminderSettings(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.reminderDefaults.save(req.masterId, body); }
  @Get('client-contact') clientContact(@Req() req: AuthenticatedRequest) { return this.contacts.get(req.masterId); }
  @Put('client-contact') saveClientContact(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.contacts.save(req.masterId, body); }
  @Get('push-settings') pushSettings(@Req() req: AuthenticatedRequest) { return this.push.settings(req.masterId); }
  @Put('push-settings') savePushSettings(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.push.saveSettings(req.masterId, body); }
  @Put('auth/session/device') reportDevice(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.auth.reportDevice(req.masterId, req.sessionHash, body); }
  @Delete('auth/session') logout(@Req() req: AuthenticatedRequest) { return this.auth.logout(req.sessionHash); }
  @Post('account/deletion-code') @HttpCode(200) deletionCode(@Req() req: AuthenticatedRequest) { return this.accountDeletion.requestCode(req.masterId, req.ip ?? 'unknown'); }
  @Post('account/delete') @HttpCode(200) deleteAccount(@Req() req: AuthenticatedRequest, @Body() body: unknown) { return this.accountDeletion.confirm(req.masterId, req.sessionHash, body); }
}

export async function createApp(options: { auth?: AuthGateway; database?: Database; quiet?: boolean; pushTransports?: PushTransport[]; reminderSender?: ReminderSender | null; appleRoots?: Buffer[]; googlePlay?: GooglePlay | null; whatsappWebhook?: WhatsAppWebhookConfig | null; whatsappTextSender?: TextSender | null } = {}) {
  // Test overrides use the same controllers, guards and HTTP stack as the app.
  @Module({ controllers: [PublicController, PrivateController, BookingWebController, BookingPublicController, CustomerAuthController, CustomerController, WhatsAppWebhookController, ClientContactLinkController], providers: [
    options.database ? { provide: Database, useValue: options.database } : Database,
    options.auth ? { provide: SupabaseAuth, useValue: options.auth } : SupabaseAuth,
    // Tests pass fake transports; otherwise the env decides (none when push is not configured).
    { provide: PUSH_TRANSPORTS, useFactory: () => options.pushTransports ?? transportsFromEnv() },
    // WhatsApp reminders to clients: off without WHATSAPP_REMINDER_TEMPLATE. Tests pass a fake sender.
    { provide: REMINDER_SENDER, useFactory: () => options.reminderSender !== undefined ? options.reminderSender : reminderSenderFromEnv() },
    // Apple Root CA - G3; tests sign with their own root.
    options.appleRoots ? { provide: APPLE_ROOTS, useValue: options.appleRoots } : appleRootsProvider,
    // Off without GOOGLE_PLAY_SERVICE_ACCOUNT_BASE64; tests pass a fake.
    options.googlePlay !== undefined ? { provide: GOOGLE_PLAY, useValue: options.googlePlay } : googlePlayProvider,
    // Off without WHATSAPP_APP_SECRET; tests pass their own settings.
    { provide: WHATSAPP_WEBHOOK, useFactory: () => options.whatsappWebhook !== undefined ? options.whatsappWebhook : whatsappWebhookConfiguration() },
    // Answers to clients on WhatsApp: off while reminders are off; tests pass a fake.
    { provide: WHATSAPP_TEXT_SENDER, useFactory: () => options.whatsappTextSender !== undefined ? options.whatsappTextSender : textSenderFromEnv() },
    AppUpdatesService, AuthService, AccountDeletionService, SessionGuard, WorkspaceService, ExpensesService, ReportsService, NotificationsService, PhotoService, PushService, ClientRemindersService, SubscriptionsService, WhatsAppWebhookService, WhatsAppRepliesService, ClientContactService, ReminderSettingsService, CustomerBookingService, CustomerOriginGuard, OptionalCustomerSessionGuard, CustomerSessionGuard,
  ] })
  class RuntimeModule {}
  supportContacts(); // A wrong SUPPORT_* setting stops startup instead of failing on the first request.
  const app = await NestFactory.create(RuntimeModule, { bodyParser: false, logger: options.quiet ? false : ['log', 'warn', 'error'] });
  // Render (staging) and Caddy (production) terminate TLS in front of the service. Trust only
  // the nearest proxy, never an arbitrary leftmost address supplied by the client.
  if (configuration().hosted) app.getHttpAdapter().getInstance().set('trust proxy', 1);
  if (configuration().lan) app.use((req: Request, res: Response, next: () => void) => {
    if (!isLocalPeer(req.socket.remoteAddress ?? '')) {
      console.warn(`[LAN] Blocked non-local connection from ${req.socket.remoteAddress ?? 'unknown'}`);
      res.status(403).json({ message: 'Local development network only.' }); return;
    }
    next();
  });
  app.use(helmet({ contentSecurityPolicy: { directives: { 'upgrade-insecure-requests': null } } }));
  app.use('/booking-assets', serveStatic(webDirectory, { index: false, dotfiles: 'deny' }));
  app.use('/v1', (_req: Request, res: Response, next: () => void) => { res.set('Cache-Control', 'no-store'); next(); });
  app.use('/v1/profile', json({ limit: '10mb' }));
  // Meta signs the exact bytes, so keep them next to the parsed body.
  app.use(whatsappWebhookPath, json({ limit: '1mb', verify: (req, _res, buffer) => { (req as RawBodyRequest).rawBody = buffer; } }));
  app.use(json({ limit: '128kb' }));
  app.useGlobalFilters(new ApiErrors());
  app.enableShutdownHooks();
  return app;
}
