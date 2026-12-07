-- ============================================
-- PATWADI Phase 28 - Razorpay verification idempotency
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================

-- A single Razorpay order/payment pair must map to at most one Patwadi order.
-- The verify edge function treats these constraints as the idempotency boundary
-- for retries and concurrent webhook/app calls after payment capture.
CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_razorpay_order_id_unique
  ON orders (razorpay_order_id)
  WHERE razorpay_order_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_razorpay_payment_id_unique
  ON orders (razorpay_payment_id)
  WHERE razorpay_payment_id IS NOT NULL;
