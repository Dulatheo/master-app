-- Jazu Premium: a master's store subscription (see backend/src/subscriptions.ts).
--
-- One row per master, written from what Apple or Google report about the purchase: the server
-- never grants Premium on the app's word. The free month is the store's introductory offer, so a
-- trial is just a subscription period with `in_trial` set. A master without a row, or whose
-- `expires_at` has passed, or whose purchase was refunded (`revoked_at`), is on Free.
CREATE TABLE subscriptions (
  master_id uuid PRIMARY KEY REFERENCES masters(id),
  store text NOT NULL CHECK (store IN ('apple', 'google')),
  product_id text NOT NULL CHECK (length(product_id) BETWEEN 1 AND 200),
  -- Apple's originalTransactionId or Google's purchase token: what the store's notifications
  -- name. Unique, so one purchase unlocks one master only.
  store_subscription_id text NOT NULL CHECK (length(store_subscription_id) BETWEEN 1 AND 4096),
  in_trial boolean NOT NULL DEFAULT false,
  expires_at timestamptz NOT NULL,
  auto_renew boolean NOT NULL DEFAULT true,
  revoked_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (store, store_subscription_id)
);
