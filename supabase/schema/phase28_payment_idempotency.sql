-- ============================================
-- PATWADI Phase 28 — Payment verification idempotency
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================

-- A single Razorpay order represents one checkout session and must never create
-- more than one parcel, even if the verify endpoint is retried concurrently.
CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_razorpay_order_id_unique
  ON orders (razorpay_order_id)
  WHERE razorpay_order_id IS NOT NULL;
