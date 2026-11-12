import { BadRequestException, Injectable, NotFoundException } from '@nestjs/common';
import { randomUUID } from 'node:crypto';
import { PoolClient } from 'pg';
import { z } from 'zod';
import { Database } from './database';
import { eventColumns } from './workspace';

export const notificationKinds = ['booking_request', 'request_cancelled', 'booking_cancelled'] as const;
export type NotificationKind = (typeof notificationKinds)[number];

const filters = ['all', 'requests', 'cancellations'] as const;
const cursorTime = z.string().regex(/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{6}$/);

/**
 * The inbox is the client's actions, not the calendar's current status.
 * A request the master later confirms stays in the list. Cancelling a request
 * and cancelling a confirmed visit are different rows, because both end as
 * `cancelled` on the visit itself.
 */
@Injectable()
export class NotificationsService {
  constructor(private readonly db: Database) {}

  async record(client: PoolClient, masterId: string, eventId: string, kind: NotificationKind) {
    await client.query('INSERT INTO notifications(id,master_id,event_id,kind) VALUES($1,$2,$3,$4)', [randomUUID(), masterId, eventId, kind]);
  }

  async feed(masterId: string, raw: { filter?: string; limit?: string; cursor?: string }) {
    const filter = z.enum(filters).parse(raw.filter ?? 'all');
    const limit = z.coerce.number().int().min(1).max(50).parse(raw.limit ?? 20);
    const cursor = raw.cursor ? decodeCursor(raw.cursor) : null;
    const kinds = filter === 'requests' ? ['booking_request'] : filter === 'cancellations' ? ['request_cancelled', 'booking_cancelled'] : [...notificationKinds];
    const rows = (await this.db.pool.query(
      `SELECT n.id AS "notificationId", n.kind AS "notificationKind", n.created_at AS "notifiedAt", n.read_at AS "readAt",
         to_char(n.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS.US') AS "cursorStart", ${eventColumns}
       FROM notifications n
       JOIN calendar_events e ON e.master_id=n.master_id AND e.id=n.event_id
       LEFT JOIN clients c ON c.master_id=e.master_id AND c.id=e.client_id
       WHERE n.master_id=$1 AND n.kind = ANY($2::text[])
         AND ($3::text IS NULL OR (n.created_at AT TIME ZONE 'UTC', n.id) < ($3::timestamp, $4::uuid))
       ORDER BY n.created_at DESC, n.id DESC
       LIMIT $5`,
      [masterId, kinds, cursor?.start ?? null, cursor?.id ?? null, limit + 1],
    )).rows as Array<Record<string, unknown> & { notificationId: string; notificationKind: string; notifiedAt: Date; readAt: Date | null; cursorStart: string }>;
    const unreadCount = Number((await this.db.pool.query('SELECT count(*) FROM notifications WHERE master_id=$1 AND read_at IS NULL', [masterId])).rows[0].count);
    const pendingCount = Number((await this.db.pool.query(
      `SELECT count(*) FROM notifications n JOIN calendar_events e ON e.master_id=n.master_id AND e.id=n.event_id
       WHERE n.master_id=$1 AND n.kind='booking_request' AND e.status='pending'`, [masterId])).rows[0].count);
    const hasMore = rows.length > limit;
    const page = hasMore ? rows.slice(0, limit) : rows;
    const last = page.at(-1);
    const items = page.map(({ notificationId, notificationKind, notifiedAt, readAt, cursorStart: _cursorStart, ...event }) => ({
      id: notificationId, kind: notificationKind, createdAt: notifiedAt, readAt, event,
    }));
    // This response still reports the rows as they were. The next request sees them as read.
    const delivered = page.map(row => row.notificationId);
    if (delivered.length) {
      await this.db.pool.query('UPDATE notifications SET read_at=now() WHERE master_id=$1 AND id = ANY($2::uuid[]) AND read_at IS NULL', [masterId, delivered]);
    }
    return { items, nextCursor: hasMore && last ? encodeCursor(last.cursorStart, last.notificationId) : null, unreadCount, pendingCount };
  }

  /**
   * Marks one notification read (the master tapped its push). Repeating it is harmless. Returns
   * the unread count left, for the app icon badge.
   */
  async markRead(masterId: string, id: string) {
    z.string().uuid().parse(id);
    const found = (await this.db.pool.query(
      'UPDATE notifications SET read_at=coalesce(read_at, now()) WHERE master_id=$1 AND id=$2 RETURNING id', [masterId, id.toLowerCase()])).rowCount;
    if (!found) throw new NotFoundException('Уведомление не найдено.');
    const unreadCount = Number((await this.db.pool.query('SELECT count(*) FROM notifications WHERE master_id=$1 AND read_at IS NULL', [masterId])).rows[0].count);
    return { unreadCount };
  }
}

function encodeCursor(start: string, id: string) {
  return Buffer.from(`${start}|${id}`, 'utf8').toString('base64url');
}

function decodeCursor(value: string) {
  let raw = '';
  try { raw = Buffer.from(value, 'base64url').toString('utf8'); } catch { /* rejected below */ }
  const split = raw.lastIndexOf('|');
  const start = raw.slice(0, split);
  const id = raw.slice(split + 1).toLowerCase();
  if (!cursorTime.safeParse(start).success || !z.string().uuid().safeParse(id).success) {
    throw new BadRequestException('Некорректный курсор.');
  }
  return { start, id };
}
