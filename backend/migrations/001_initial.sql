CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE TABLE masters (
  id uuid PRIMARY KEY,
  phone text NOT NULL UNIQUE,
  profile jsonb NOT NULL DEFAULT '{}',
  profile_complete boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE auth_challenges (
  id uuid PRIMARY KEY,
  phone text NOT NULL,
  code_hash text NOT NULL,
  ip_hash text NOT NULL,
  attempts integer NOT NULL DEFAULT 0,
  consumed_at timestamptz,
  expires_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX auth_challenges_phone_created ON auth_challenges(phone, created_at);
CREATE INDEX auth_challenges_ip_created ON auth_challenges(ip_hash, created_at);

CREATE TABLE sessions (
  token_hash text PRIMARY KEY,
  master_id uuid NOT NULL REFERENCES masters(id),
  expires_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE clients (
  id uuid NOT NULL,
  master_id uuid NOT NULL REFERENCES masters(id),
  name text NOT NULL,
  phone text NOT NULL,
  note text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(master_id, id),
  UNIQUE(master_id, phone)
);

-- Appointments and breaks share a resource calendar so the database also
-- prevents appointment/break overlaps under concurrent requests.
CREATE TABLE calendar_events (
  id uuid NOT NULL,
  master_id uuid NOT NULL REFERENCES masters(id),
  kind text NOT NULL CHECK(kind IN ('booking', 'break')),
  client_id uuid,
  starts_at timestamptz NOT NULL,
  ends_at timestamptz NOT NULL CHECK(ends_at > starts_at),
  services jsonb NOT NULL DEFAULT '[]',
  note text NOT NULL DEFAULT '',
  remind_client boolean NOT NULL DEFAULT false,
  status text NOT NULL DEFAULT 'scheduled' CHECK(status IN ('scheduled', 'cancelled')),
  series_id uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(master_id, id),
  FOREIGN KEY(master_id, client_id) REFERENCES clients(master_id, id),
  CHECK((kind='booking' AND client_id IS NOT NULL) OR (kind='break' AND client_id IS NULL)),
  EXCLUDE USING gist (
    master_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&
  ) WHERE (status='scheduled')
);
CREATE INDEX calendar_events_master_start ON calendar_events(master_id, starts_at);

CREATE TABLE closed_days (
  master_id uuid NOT NULL REFERENCES masters(id),
  day date NOT NULL,
  PRIMARY KEY(master_id, day)
);

-- Idempotency is scoped to the authenticated master and route. A key cannot
-- silently be reused with a different payload.
CREATE TABLE request_results (
  master_id uuid NOT NULL REFERENCES masters(id),
  route text NOT NULL,
  request_id uuid NOT NULL,
  payload_hash text NOT NULL,
  response jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(master_id, route, request_id)
);
