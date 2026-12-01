-- ============================================
-- PATWADI Phase 27 — operator_order_view column allowlist
-- Run AFTER phase26_tracking_code.sql
-- ============================================
-- Operators must read assigned parcels through operator_order_view only.
-- A base-table SELECT policy exposes columns the view intentionally omits
-- (customer_id, price_estimate, Razorpay IDs, legacy status).

DROP POLICY IF EXISTS "Operators can read assigned orders" ON orders;

ALTER VIEW public.operator_order_view SET (security_invoker = false);
