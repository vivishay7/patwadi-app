-- ============================================
-- PATWADI Phase 28 — Atomic Razorpay order finalization
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================

CREATE OR REPLACE FUNCTION finalize_razorpay_order(
  p_session_id UUID,
  p_user_id UUID,
  p_razorpay_order_id TEXT,
  p_razorpay_payment_id TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_session payment_sessions%ROWTYPE;
  v_existing_order_id UUID;
  v_order_id UUID;
  v_terms_accepted_at TIMESTAMPTZ := NOW();
BEGIN
  SELECT * INTO v_session
  FROM payment_sessions
  WHERE id = p_session_id
    AND user_id = p_user_id
    AND razorpay_order_id = p_razorpay_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'PAYMENT_SESSION_NOT_FOUND';
  END IF;

  SELECT id INTO v_existing_order_id
  FROM orders
  WHERE razorpay_order_id = p_razorpay_order_id
    AND razorpay_payment_id = p_razorpay_payment_id
  ORDER BY created_at ASC
  LIMIT 1;

  IF v_existing_order_id IS NOT NULL THEN
    UPDATE payment_sessions
    SET used_at = COALESCE(used_at, v_terms_accepted_at)
    WHERE id = v_session.id;

    RETURN jsonb_build_object('ok', true, 'parcelId', v_existing_order_id);
  END IF;

  IF v_session.used_at IS NOT NULL THEN
    RAISE EXCEPTION 'PAYMENT_SESSION_ALREADY_USED';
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
    status,
    terms_accepted_at
  ) VALUES (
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
    'pending',
    v_terms_accepted_at
  )
  RETURNING id INTO v_order_id;

  UPDATE payment_sessions
  SET used_at = v_terms_accepted_at
  WHERE id = v_session.id;

  RETURN jsonb_build_object('ok', true, 'parcelId', v_order_id);
END;
$$;

REVOKE ALL ON FUNCTION finalize_razorpay_order(UUID, UUID, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION finalize_razorpay_order(UUID, UUID, TEXT, TEXT) TO service_role;
