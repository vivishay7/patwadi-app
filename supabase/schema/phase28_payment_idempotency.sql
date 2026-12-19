-- ============================================
-- PATWADI Phase 28 — Razorpay payment idempotency
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================
-- A verified Razorpay payment must map to exactly one parcel/order. The Edge
-- Function also handles duplicate-key conflicts, but this index closes the
-- concurrent retry race at the database boundary. Keep this on Razorpay order
-- id rather than payment id because dev-skip rows use a shared payment marker.

CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_razorpay_order_id_unique
  ON orders (razorpay_order_id)
  WHERE razorpay_order_id IS NOT NULL;
