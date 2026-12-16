-- The master's country is owned by the server (backend/src/countries.ts): it decides the currency,
-- the allowed time zones and, later, the sign-in method and reminder channel. Every existing master
-- is in Kazakhstan.
ALTER TABLE masters
  ADD COLUMN country text NOT NULL DEFAULT 'KZ',
  ADD CONSTRAINT masters_country_check CHECK (country IN ('KZ', 'US', 'CA'));
