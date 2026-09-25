-- Existing confirmed appointments retain their status. New web requests default to review.
ALTER TABLE booking_pages ADD COLUMN auto_confirm boolean NOT NULL DEFAULT false;
ALTER TABLE calendar_events DROP CONSTRAINT calendar_events_status_check;
ALTER TABLE calendar_events ADD CONSTRAINT calendar_events_status_check CHECK(status IN ('pending','scheduled','cancelled'));
DO $$ DECLARE constraint_name text; BEGIN
  SELECT conname INTO constraint_name FROM pg_constraint WHERE conrelid='calendar_events'::regclass AND contype='x';
  EXECUTE format('ALTER TABLE calendar_events DROP CONSTRAINT %I', constraint_name);
END $$;
ALTER TABLE calendar_events ADD CONSTRAINT calendar_events_no_overlap EXCLUDE USING gist (
  master_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&
) WHERE (status IN ('scheduled','pending'));
ALTER TABLE calendar_events ADD CONSTRAINT calendar_events_pending_customer CHECK(status <> 'pending' OR (kind='booking' AND booked_by_customer_id IS NOT NULL));
