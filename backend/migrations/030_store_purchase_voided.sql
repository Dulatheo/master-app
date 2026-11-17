-- When Google Play reported the purchase voided (refunded or charged back), from its voided purchase
-- notification (see backend/src/subscriptions.ts). Google may still answer that such a subscription is
-- active, so the purchase counts as refunded from then on, whichever account reports it.
ALTER TABLE store_purchases ADD COLUMN voided_at timestamptz;
