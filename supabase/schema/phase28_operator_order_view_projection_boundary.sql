-- ============================================
-- PATWADI Phase 28 - restore operator_order_view projection boundary
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================
-- Phase 27 briefly made operator_order_view security_invoker and added an
-- assigned-operator SELECT policy on orders. That policy is unsafe because RLS
-- scopes rows, not columns: assigned operators could query orders directly and
-- read fields intentionally excluded from operator_order_view.

DROP POLICY IF EXISTS "Operators can read assigned orders" ON orders;

ALTER VIEW public.operator_order_view SET (
  security_barrier = true,
  security_invoker = false
);

COMMENT ON VIEW public.operator_order_view IS
  'Tier-2 operator parcel projection. SECURITY DEFINER is intentional: auth.uid() scopes assigned rows while the view preserves the operator column allowlist.';
