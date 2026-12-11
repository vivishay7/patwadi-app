-- ============================================
-- PATWADI Phase 28 — payment verification idempotency
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================
-- A Razorpay order maps to one Patwadi order. This prevents duplicate parcel
-- rows if a verified payment callback is retried or submitted concurrently.

CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_razorpay_order_id_unique
  ON orders (razorpay_order_id)
  WHERE razorpay_order_id IS NOT NULL;
