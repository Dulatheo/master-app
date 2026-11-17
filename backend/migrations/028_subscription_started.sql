-- When the master first subscribed (the store's original purchase date), shown on the app's
-- Subscription screen. Null until the purchase is verified with the store.
ALTER TABLE subscriptions ADD COLUMN started_at timestamptz;
