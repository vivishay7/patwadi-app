-- ============================================
-- PATWADI Phase 28 — operator_order_view handoff assignments
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================
-- The mobile operator detail screen derives the next custody handoff from
-- lmp_pickup_id, linehaul_id, and lmp_delivery_id. Keep customer_id and
-- payment-provider fields hidden, but expose assigned operator ids so parcels
-- do not get stuck after pickup.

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
  trip_id,
  recovery_of_trip_id,
  recovered_by_trip_id,
  created_at,
  lmp_pickup_id,
  linehaul_id,
  lmp_delivery_id
FROM orders
WHERE auth.uid() IN (lmp_pickup_id, linehaul_id, lmp_delivery_id);

REVOKE ALL ON operator_order_view FROM PUBLIC;
REVOKE ALL ON operator_order_view FROM anon;
GRANT SELECT ON operator_order_view TO authenticated;
