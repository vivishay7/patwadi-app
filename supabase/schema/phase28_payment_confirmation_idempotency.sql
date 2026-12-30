-- ============================================
-- PATWADI Phase 28 - atomic payment confirmation
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================

-- A Razorpay order can only confirm one Patwadi parcel. This also protects
-- older code paths from retry/concurrency duplicate inserts.
CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_razorpay_order_id_unique
  ON orders (razorpay_order_id)
  WHERE razorpay_order_id IS NOT NULL;

CREATE OR REPLACE FUNCTION confirm_razorpay_order(
  p_session_id UUID,
  p_user_id UUID,
  p_razorpay_order_id TEXT,
  p_razorpay_payment_id TEXT,
  p_terms_accepted_at TIMESTAMPTZ DEFAULT NOW()
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_session payment_sessions%ROWTYPE;
  v_order_id UUID;
BEGIN
  SELECT *
  INTO v_session
  FROM payment_sessions
  WHERE id = p_session_id
    AND razorpay_order_id = p_razorpay_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Payment session not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_session.user_id IS DISTINCT FROM p_user_id THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  SELECT id
  INTO v_order_id
  FROM orders
  WHERE razorpay_order_id = p_razorpay_order_id;

  IF v_order_id IS NOT NULL THEN
    IF v_session.used_at IS NULL THEN
      UPDATE payment_sessions
      SET used_at = NOW()
      WHERE id = v_session.id;
    END IF;

    RETURN v_order_id;
  END IF;

  IF v_session.used_at IS NOT NULL THEN
    RAISE EXCEPTION 'Payment session already used';
  END IF;

  INSERT INTO orders (
    customer_id,
    pickup_location,
    dropoff_location,
    weight_kg,
    dimensions,
    contents,
    price_estimate,
    corridor_key,
    payment_status,
    razorpay_order_id,
    razorpay_payment_id,
    terms_accepted_at,
    status
  )
  VALUES (
    v_session.user_id,
    v_session.pickup_location,
    v_session.dropoff_location,
    v_session.weight_kg,
    v_session.dimensions,
    v_session.contents,
    v_session.price_estimate,
    v_session.corridor_key,
    'confirmed',
    p_razorpay_order_id,
    p_razorpay_payment_id,
    p_terms_accepted_at,
    'pending'
  )
  RETURNING id INTO v_order_id;

  UPDATE payment_sessions
  SET used_at = NOW()
  WHERE id = v_session.id;

  RETURN v_order_id;
END;
$$;

REVOKE ALL ON FUNCTION confirm_razorpay_order(UUID, UUID, TEXT, TEXT, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION confirm_razorpay_order(UUID, UUID, TEXT, TEXT, TIMESTAMPTZ) TO service_role;
