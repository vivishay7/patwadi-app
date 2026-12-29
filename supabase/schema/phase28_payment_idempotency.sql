-- ============================================
-- PATWADI Phase 28 - Payment verification idempotency
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================
-- Razorpay IDs identify a single paid parcel. Keep retries/concurrent
-- verification calls from creating multiple orders for one payment.
-- Older dev-skip smoke orders used the literal "dev_skip" payment id.

CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_razorpay_order_id_unique
  ON orders (razorpay_order_id)
  WHERE razorpay_order_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_razorpay_payment_id_unique
  ON orders (razorpay_payment_id)
  WHERE razorpay_payment_id IS NOT NULL
    AND razorpay_payment_id <> 'dev_skip';
