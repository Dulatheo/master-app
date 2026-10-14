-- A finished visit the client did not attend. Only past confirmed bookings
-- move here (and back); it never reserves time, so overlap rules ignore it.
ALTER TABLE calendar_events DROP CONSTRAINT calendar_events_status_check;
ALTER TABLE calendar_events ADD CONSTRAINT calendar_events_status_check CHECK(status IN ('pending','scheduled','cancelled','no_show'));
