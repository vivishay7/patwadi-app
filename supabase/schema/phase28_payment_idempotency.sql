-- ============================================
-- PATWADI Phase 28 — Payment verification idempotency
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================
-- A Razorpay payment session represents exactly one parcel. These indexes
-- prevent client retries or concurrent verification calls from creating more
-- than one confirmed order for the same Razorpay identifiers.

CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_razorpay_order_id_unique
  ON orders (razorpay_order_id)
  WHERE razorpay_order_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_razorpay_payment_id_unique
  ON orders (razorpay_payment_id)
  WHERE razorpay_payment_id IS NOT NULL
    AND razorpay_payment_id <> 'dev_skip';
