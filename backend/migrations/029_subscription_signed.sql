-- When the store signed what the row holds (see backend/src/subscriptions.ts): the transaction
-- (`signed_at`) and the renewal info (`renewal_signed_at`). Something signed earlier than what is
-- stored is stale (a replayed or delayed message), so it cannot undo a refund or a cancellation.
ALTER TABLE subscriptions ADD COLUMN signed_at timestamptz, ADD COLUMN renewal_signed_at timestamptz;
