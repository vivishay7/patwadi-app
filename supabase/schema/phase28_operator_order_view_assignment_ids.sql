-- ============================================
-- PATWADI Phase 28 — expose assignment ids needed by operator handoff UI
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================
-- The mobile app derives the next custody action from the current user's
-- assignment slot. Keep the sensitive customer/payment columns excluded, but
-- include assignment ids so assigned operators can confirm handoffs.

CREATE OR REPLACE VIEW operator_order_view
WITH (security_barrier, security_invoker = true) AS
SELECT
  id,
  corridor_key,
  pickup_location,
  dropoff_location,
  weight_kg,
  dimensions,
  contents,
  payment_status,
  blocked_exception,
  lmp_pickup_id,
  linehaul_id,
  lmp_delivery_id,
  trip_id,
  recovery_of_trip_id,
  recovered_by_trip_id,
  created_at
FROM orders
WHERE auth.uid() IN (lmp_pickup_id, linehaul_id, lmp_delivery_id);

REVOKE ALL ON operator_order_view FROM PUBLIC;
REVOKE ALL ON operator_order_view FROM anon;
GRANT SELECT ON operator_order_view TO authenticated;
