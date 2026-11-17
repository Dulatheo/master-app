-- Google Play orders reported voided (refunded or charged back), from its voided purchase
-- notifications (see backend/src/subscriptions.ts). A subscription keeps its purchase token across
-- renewals and every renewal is a new order, so a refund ends only the period it paid for: the
-- master loses Premium while the voided order is the subscription's latest one, and a later paid
-- renewal brings it back. Google may still call such a subscription active, so the order is kept
-- here, apart from masters and not removed with an account. It holds nothing about the person.
CREATE TABLE google_voided_orders (
  order_id text PRIMARY KEY CHECK (length(order_id) BETWEEN 1 AND 200),
  voided_at timestamptz NOT NULL
);
