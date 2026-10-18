-- The alerts feed pages pending requests and cancellations by appointment start.
CREATE INDEX calendar_events_notification_feed ON calendar_events (master_id, starts_at DESC, id DESC)
  WHERE status IN ('pending', 'cancelled');
