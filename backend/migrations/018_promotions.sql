-- "Акции": a discount for all clients on visits within a period (inclusive, master's calendar days).
CREATE TABLE promotions (
  id uuid NOT NULL,
  master_id uuid NOT NULL REFERENCES masters(id),
  name text NOT NULL CHECK (length(name) BETWEEN 1 AND 80),
  kind text NOT NULL CHECK (kind IN ('percent','amount')),
  value integer NOT NULL CHECK ((kind='percent' AND value BETWEEN 1 AND 100) OR (kind='amount' AND value > 0)),
  starts_on date NOT NULL,
  ends_on date NOT NULL CHECK (ends_on >= starts_on),
  -- "Завершить акцию": it no longer applies to new bookings, whatever its dates.
  stopped_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (master_id, id)
);
CREATE INDEX promotions_master_dates ON promotions(master_id, starts_on, ends_on) WHERE stopped_at IS NULL;

-- Bookings may now carry a promotion's discount, with its name kept for display.
ALTER TABLE calendar_events DROP CONSTRAINT calendar_events_discount_source_check;
ALTER TABLE calendar_events ADD CONSTRAINT calendar_events_discount_source_check CHECK (discount_source IN ('personal','custom','promotion'));
ALTER TABLE calendar_events ADD COLUMN discount_label text;
