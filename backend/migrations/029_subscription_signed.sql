-- What the store last said about each subscription (see backend/src/subscriptions.ts): the end of
-- its latest period and when the store signed that. Kept apart from masters and not removed with an
-- account, so a purchase saved before a refund stays stale after the subscription moves to another
-- plan or another account. It holds no master id and nothing about the person.
CREATE TABLE store_purchases (
  store text NOT NULL CHECK (store IN ('apple', 'google')),
  store_subscription_id text NOT NULL CHECK (length(store_subscription_id) BETWEEN 1 AND 4096),
  expires_at timestamptz NOT NULL,
  signed_at timestamptz NOT NULL,
  PRIMARY KEY (store, store_subscription_id)
);
-- When the store signed the renewal info the row's `auto_renew` comes from: renewal info signed
-- earlier arrives late and cannot turn renewal back on.
ALTER TABLE subscriptions ADD COLUMN renewal_signed_at timestamptz;
