-- The "Write to the master" button in WhatsApp reminders (backend/src/client-contact.ts).
-- The button opens https://jazu.me/c/<code>, which sends the client to the master's WhatsApp
-- while the master keeps it on. The code is random and never changes, so reminders already sent
-- follow the master's current choice and number.
CREATE TABLE client_contact (
  master_id uuid PRIMARY KEY REFERENCES masters(id),
  enabled boolean NOT NULL DEFAULT false,
  phone text NOT NULL CHECK (phone ~ '^\+[1-9][0-9]{6,14}$'),
  code text NOT NULL UNIQUE CHECK (code ~ '^[A-Za-z0-9]{12}$'),
  updated_at timestamptz NOT NULL DEFAULT now()
);
