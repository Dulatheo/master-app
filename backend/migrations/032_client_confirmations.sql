-- The master's notification when a client taps "Confirm" in the WhatsApp reminder.

ALTER TABLE notifications DROP CONSTRAINT notifications_kind_check;
ALTER TABLE notifications ADD CONSTRAINT notifications_kind_check
  CHECK (kind IN ('booking_request', 'request_cancelled', 'booking_cancelled', 'booking_confirmed'));

-- App versions released before this one do not know the new kind: the feed shows it, and a
-- push carries it, only to installs that say they do. Existing installs say nothing: false.
ALTER TABLE push_devices ADD COLUMN confirmations boolean NOT NULL DEFAULT false;

-- The master's switch for these pushes, on by default like the others.
ALTER TABLE push_settings ADD COLUMN confirmations boolean NOT NULL DEFAULT true;
