-- ============================================
-- PATWADI Phase 27 - operator_order_view projection boundary
-- Run AFTER phase26_tracking_code.sql
-- ============================================
-- Keep the operator read path on the view projection. A base-table SELECT policy
-- for assigned operators would also allow direct reads of excluded orders columns
-- such as customer_id, price_estimate, and Razorpay identifiers.

DROP POLICY IF EXISTS "Operators can read assigned orders" ON orders;

ALTER VIEW public.operator_order_view SET (
  security_barrier = true,
  security_invoker = false
);
