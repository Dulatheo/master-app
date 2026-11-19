-- When the WhatsApp reminder goes out (backend/src/reminder-settings.ts, client-reminders.ts):
-- one hour, two or three hours before, the morning of the visit day, the evening before, or
-- 24 hours before.

-- The master's default. No row: two hours before, as until now.
CREATE TABLE reminder_settings (
  master_id uuid PRIMARY KEY REFERENCES masters(id),
  lead text NOT NULL CHECK (lead IN ('hours1', 'hours2', 'hours3', 'morning', 'evening', 'day')),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- The choice for one visit the master booked. NULL: the master's default when the reminder is
-- due (web bookings, and app versions without the choice).
ALTER TABLE calendar_events ADD COLUMN reminder_lead text
  CHECK (reminder_lead IN ('hours1', 'hours2', 'hours3', 'morning', 'evening', 'day'));
