-- "Перерыв после услуги": a break right after a booking, owned by it. It blocks the time
-- like any break (online booking included). Cancelling the booking removes the break;
-- restoring the booking recreates it from buffer_minutes.
ALTER TABLE calendar_events ADD COLUMN parent_id uuid;
ALTER TABLE calendar_events ADD COLUMN buffer_minutes integer NOT NULL DEFAULT 0 CHECK (buffer_minutes BETWEEN 0 AND 120);
ALTER TABLE calendar_events ADD CONSTRAINT calendar_events_parent FOREIGN KEY (master_id, parent_id)
  REFERENCES calendar_events(master_id, id) ON DELETE CASCADE;
CREATE INDEX calendar_events_parent ON calendar_events(master_id, parent_id) WHERE parent_id IS NOT NULL;
