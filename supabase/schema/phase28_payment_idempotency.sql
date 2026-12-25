-- ============================================
-- PATWADI Phase 28 — Payment verification idempotency
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================

-- A Razorpay order may only create one Patwadi order. This backs the
-- verify-razorpay-payment retry path and closes concurrent double-submit races.
CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_razorpay_order_id_unique
  ON orders (razorpay_order_id)
  WHERE razorpay_order_id IS NOT NULL;

