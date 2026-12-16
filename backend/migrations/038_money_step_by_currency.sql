-- Amounts are whole tenge in Kazakhstan but may have cents in the US and Canada (backend/src/countries.ts
-- moneyStep). A row does not know its currency, so the whole-unit part of these checks moves to the API;
-- the bounds stay. The names are the ones PostgreSQL gave the inline checks of 019 and 035.
ALTER TABLE expenses DROP CONSTRAINT expenses_amount_minor_check;
ALTER TABLE expenses ADD CONSTRAINT expenses_amount_minor_check CHECK (amount_minor > 0);

ALTER TABLE calendar_events DROP CONSTRAINT calendar_events_final_minor_check;
ALTER TABLE calendar_events ADD CONSTRAINT calendar_events_final_minor_check
  CHECK (final_minor >= 0 AND final_minor <= 1000000000);
