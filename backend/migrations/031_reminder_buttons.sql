-- "Confirm" and "Cancel" buttons in WhatsApp reminders (backend/src/whatsapp-replies.ts).

-- The buttons' payloads carry this token, not the visit id: only the person who got the reminder
-- has it. It is random (122 bits) and unique.
ALTER TABLE client_reminders ADD COLUMN button_token text NOT NULL DEFAULT replace(gen_random_uuid()::text, '-', '');
CREATE UNIQUE INDEX client_reminders_button_token ON client_reminders (button_token);

-- The client's answer to this reminder. It belongs to the visit start the reminder was for: a visit
-- moved to another time is no longer confirmed.
ALTER TABLE client_reminders
  ADD COLUMN client_reply text CHECK (client_reply IN ('confirmed', 'cancelled')),
  ADD COLUMN client_replied_at timestamptz;
