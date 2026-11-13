-- WhatsApp reminders to clients, two hours before a visit (see backend/src/client-reminders.ts).

-- One row per reminder taken for sending. The key includes the visit start, so a visit moved to
-- another time gets a reminder for the new time, while the same start is never reminded twice:
-- a row is inserted (and committed) before the message goes out, and a second instance or a
-- restart finds it taken. A row left in 'sending' after a crash is not retried (at most once).
-- 'skipped': the visit changed between the claim and the send, so nothing was sent.
CREATE TABLE client_reminders (
  master_id uuid NOT NULL,
  event_id uuid NOT NULL,
  starts_at timestamptz NOT NULL,
  status text NOT NULL DEFAULT 'sending' CHECK (status IN ('sending', 'sent', 'failed', 'skipped')),
  -- WhatsApp message id (wamid) on success, Meta's numeric error code on failure. Never the phone.
  provider_message_id text,
  error_code text,
  claimed_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  PRIMARY KEY (master_id, event_id, starts_at),
  FOREIGN KEY (master_id, event_id) REFERENCES calendar_events(master_id, id) ON DELETE CASCADE
);

-- The job's scan: confirmed visits that asked for a reminder, by start time.
CREATE INDEX calendar_events_reminder_due ON calendar_events (starts_at)
  WHERE kind = 'booking' AND status = 'scheduled' AND remind_client;

-- New rule: visits booked by the client on the web page are always reminded; a visit the master
-- books is reminded only when the master turns the switch on (it is now off by default). Until
-- now the switch sent nothing, and iOS had it on by default, so future visits follow the new rule
-- instead of the old default: nobody gets a message the master never meant to send.
UPDATE calendar_events SET remind_client = (booked_by_customer_id IS NOT NULL)
  WHERE kind = 'booking' AND starts_at > now();
