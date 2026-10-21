-- Thresholds for the master's client groups. No row means the defaults (30 / 3 in 90 / 60).
CREATE TABLE client_group_settings (
  master_id uuid PRIMARY KEY REFERENCES masters(id),
  new_days integer NOT NULL CHECK (new_days BETWEEN 7 AND 90),
  regular_visits integer NOT NULL CHECK (regular_visits BETWEEN 2 AND 12),
  regular_days integer NOT NULL CHECK (regular_days BETWEEN 30 AND 365),
  lapsed_days integer NOT NULL CHECK (lapsed_days BETWEEN 14 AND 365),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (lapsed_days > new_days)
);
