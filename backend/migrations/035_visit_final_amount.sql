-- What a completed visit actually came to, when the master changed it after the visit
-- (backend/src/workspace.ts setAmount). Whole tenge in minor units, like prices.
-- NULL: the booked services minus the discount, as until now. The services and the discount
-- stay as booked, so the amount can be reset.
ALTER TABLE calendar_events ADD COLUMN final_minor bigint
  CHECK (final_minor >= 0 AND final_minor <= 1000000000 AND final_minor % 100 = 0);
