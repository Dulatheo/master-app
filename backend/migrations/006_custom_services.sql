-- A master's own service names. IDs are issued by the server and every
-- lookup is scoped to the owning master, so other masters never see them.
CREATE TABLE custom_services (
  master_id uuid NOT NULL REFERENCES masters(id),
  id uuid NOT NULL,
  name text NOT NULL CHECK(char_length(name) BETWEEN 1 AND 200),
  -- Case-folded by the API: database lower() ignores Cyrillic under the C locale.
  name_key text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(master_id, id),
  UNIQUE(master_id, name_key)
);

-- New booking pages are published by default.
ALTER TABLE booking_pages ALTER COLUMN enabled SET DEFAULT true;
