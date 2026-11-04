-- "Расходы": what the master spends. A monthly expense repeats on the day of the month of
-- spent_on (the month's last day in a shorter month). "Больше не повторять" sets stopped_on:
-- the month it was stopped in still has its occurrence, later months do not.
CREATE TABLE expenses (
  id uuid NOT NULL,
  master_id uuid NOT NULL REFERENCES masters(id),
  -- Whole tenge in minor units, like prices.
  amount_minor integer NOT NULL CHECK (amount_minor > 0 AND amount_minor % 100 = 0),
  category text NOT NULL CHECK (category IN ('materials','rent','advertising','education','tools','transport','other')),
  spent_on date NOT NULL,
  note text NOT NULL DEFAULT '' CHECK (length(note) <= 200),
  repeat_monthly boolean NOT NULL DEFAULT false,
  stopped_on date CHECK (stopped_on IS NULL OR repeat_monthly),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (master_id, id)
);
CREATE INDEX expenses_master_day ON expenses(master_id, spent_on);
