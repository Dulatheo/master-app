CREATE TABLE booking_pages (
  master_id uuid PRIMARY KEY REFERENCES masters(id),
  slug text NOT NULL UNIQUE,
  enabled boolean NOT NULL DEFAULT false
);
INSERT INTO booking_pages(master_id,slug)
SELECT id, 'm-' || replace(gen_random_uuid()::text,'-','') FROM masters;

ALTER TABLE auth_challenges ADD COLUMN audience text NOT NULL DEFAULT 'master'
  CHECK(audience IN ('master','customer'));

CREATE TABLE customers (
  id uuid PRIMARY KEY,
  phone text NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE customer_sessions (
  token_hash text PRIMARY KEY,
  customer_id uuid NOT NULL REFERENCES customers(id),
  expires_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE calendar_events ADD COLUMN booked_by_customer_id uuid REFERENCES customers(id);
ALTER TABLE calendar_events ADD COLUMN customer_note text NOT NULL DEFAULT '';
CREATE INDEX calendar_events_customer_start ON calendar_events(booked_by_customer_id,starts_at)
  WHERE booked_by_customer_id IS NOT NULL;
