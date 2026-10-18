-- One row is one thing a client did. The calendar keeps the visit's current status.
CREATE TABLE notifications (
  id uuid NOT NULL,
  master_id uuid NOT NULL REFERENCES masters(id),
  event_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind IN ('booking_request', 'request_cancelled', 'booking_cancelled')),
  created_at timestamptz NOT NULL DEFAULT now(),
  read_at timestamptz,
  PRIMARY KEY (master_id, id),
  FOREIGN KEY (master_id, event_id) REFERENCES calendar_events (master_id, id)
);
CREATE INDEX notifications_feed ON notifications (master_id, created_at DESC, id DESC);
CREATE INDEX notifications_unread ON notifications (master_id) WHERE read_at IS NULL;

-- A visit the client created is a request, including one the master has since confirmed.
-- A past cancellation is skipped: the calendar does not record whether the client or the master cancelled it.
INSERT INTO notifications (id, master_id, event_id, kind, created_at)
SELECT gen_random_uuid(), master_id, id, 'booking_request', created_at
FROM calendar_events
WHERE booked_by_customer_id IS NOT NULL AND status IN ('pending', 'scheduled');
