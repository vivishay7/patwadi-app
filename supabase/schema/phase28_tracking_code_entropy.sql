-- ============================================
-- PATWADI Phase 28 — Rotate enumerable public tracking codes
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================
-- Phase 26 originally encoded date + daily sequence + corridor initials in
-- tracking_code. Because public tracking treats the code as a bearer token,
-- deterministic codes are enumerable. Replace the generator and rotate rows
-- that still have the old deterministic shape.

CREATE OR REPLACE FUNCTION generate_tracking_code(
  p_created_at TIMESTAMPTZ,
  p_corridor_key TEXT
)
RETURNS TEXT
LANGUAGE plpgsql
AS $$
DECLARE
  v_candidate TEXT;
  v_attempt INTEGER;
BEGIN
  -- Public tracking codes are bearer tokens; keep them unguessable.
  FOR v_attempt IN 1..20 LOOP
    v_candidate :=
      'P'
      || substr('ABCDEFGHJKLMNPQRSTUVWXYZ', 1 + floor(random() * 24)::INTEGER, 1)
      || upper(substr(replace(gen_random_uuid()::TEXT, '-', ''), 1, 14));

    IF NOT EXISTS (
      SELECT 1 FROM orders WHERE tracking_code = v_candidate
    ) THEN
      RETURN v_candidate;
    END IF;
  END LOOP;

  RAISE EXCEPTION 'Unable to generate unique tracking code';
END;
$$;

DO $$
DECLARE
  r RECORD;
BEGIN
  FOR r IN
    SELECT id, created_at, corridor_key
    FROM orders
    WHERE payment_status = 'confirmed'
      AND tracking_code ~ '^P[0-9]{9}[A-Z]{2}$'
    ORDER BY created_at ASC
  LOOP
    UPDATE orders
    SET tracking_code = generate_tracking_code(r.created_at, r.corridor_key)
    WHERE id = r.id;
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION generate_tracking_code FROM PUBLIC;
GRANT EXECUTE ON FUNCTION generate_tracking_code TO service_role;
