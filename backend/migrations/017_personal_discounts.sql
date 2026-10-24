-- "Персональная скидка": a percent or a fixed sum (minor units) for one client.
ALTER TABLE clients ADD COLUMN discount_kind text CHECK (discount_kind IN ('percent','amount'));
ALTER TABLE clients ADD COLUMN discount_value integer;
ALTER TABLE clients ADD COLUMN discount_note text NOT NULL DEFAULT '';
ALTER TABLE clients ADD CONSTRAINT clients_discount_value CHECK (
  (discount_kind IS NULL AND discount_value IS NULL) OR
  (discount_kind='percent' AND discount_value BETWEEN 1 AND 100) OR
  (discount_kind='amount' AND discount_value > 0));

-- What a booking was given; amounts are kept so later changes never rewrite it.
ALTER TABLE calendar_events ADD COLUMN discount_kind text CHECK (discount_kind IN ('percent','amount'));
ALTER TABLE calendar_events ADD COLUMN discount_value integer;
ALTER TABLE calendar_events ADD COLUMN discount_source text CHECK (discount_source IN ('personal','custom'));
ALTER TABLE calendar_events ADD COLUMN discount_minor bigint NOT NULL DEFAULT 0 CHECK (discount_minor >= 0);
