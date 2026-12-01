-- ============================================
-- PATWADI Phase 28 — restore operator order column boundary
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================
-- Assigned operators must use operator_order_view for tier-2 parcel reads.
-- Do not grant direct SELECT on orders: RLS is row-scoped only and would expose
-- customer/payment columns intentionally omitted from the view.

DROP POLICY IF EXISTS "Operators can read assigned orders" ON orders;

ALTER VIEW public.operator_order_view SET (security_invoker = false);
