-- ============================================
-- PATWADI Phase 28 — Payment idempotency + public tracking hardening
-- Run AFTER phase27_operator_order_view_security_invoker.sql
-- ============================================

-- A Razorpay order/payment must create at most one parcel, even if the
-- verification edge function is retried or two calls race.
CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_razorpay_order_id_unique
  ON orders (razorpay_order_id)
  WHERE razorpay_order_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_razorpay_payment_id_unique
  ON orders (razorpay_payment_id)
  WHERE razorpay_payment_id IS NOT NULL;

-- The old date/counter generator used this table. New codes do not, and
-- clients should not be able to inspect or manipulate issuance counters.
ALTER TABLE tracking_code_daily_seq ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tracking_code_daily_seq FROM PUBLIC;
REVOKE ALL ON tracking_code_daily_seq FROM anon;
REVOKE ALL ON tracking_code_daily_seq FROM authenticated;
GRANT SELECT, INSERT, UPDATE ON tracking_code_daily_seq TO service_role;

-- Keep the existing P + 9 digits + corridor initials shape, but stop encoding
-- the shipment date and daily counter. Public tracking codes should not be
-- enumerable from a known corridor/date.
CREATE OR REPLACE FUNCTION generate_tracking_code(
  p_created_at TIMESTAMPTZ,
  p_corridor_key TEXT
)
RETURNS TEXT
LANGUAGE plpgsql
AS $$
DECLARE
  v_initials TEXT;
  v_digits TEXT;
  v_candidate TEXT;
BEGIN
  v_initials := corridor_city_initials(p_corridor_key);

  FOR _attempt IN 1..20 LOOP
    v_digits := substring(
      regexp_replace(
        gen_random_uuid()::TEXT || gen_random_uuid()::TEXT,
        '[^0-9]',
        '',
        'g'
      )
      FROM 1 FOR 9
    );

    IF length(v_digits) < 9 THEN
      CONTINUE;
    END IF;

    v_candidate := 'P' || v_digits || v_initials;
    IF NOT EXISTS (SELECT 1 FROM orders WHERE tracking_code = v_candidate) THEN
      RETURN v_candidate;
    END IF;
  END LOOP;

  RAISE EXCEPTION 'TRACKING_CODE_GENERATION_FAILED';
END;
$$;

-- Rotate codes that look like the previous YY/DD/MM/daily-counter format once.
-- Without rotation, already-issued public codes remain enumerable.
CREATE TABLE IF NOT EXISTS tracking_code_hardening_runs (
  name TEXT PRIMARY KEY,
  ran_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE tracking_code_hardening_runs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tracking_code_hardening_runs FROM PUBLIC;
REVOKE ALL ON tracking_code_hardening_runs FROM anon;
REVOKE ALL ON tracking_code_hardening_runs FROM authenticated;
GRANT SELECT, INSERT ON tracking_code_hardening_runs TO service_role;

WITH hardening_run AS (
  INSERT INTO tracking_code_hardening_runs (name)
  VALUES ('phase28_rotate_tracking_codes')
  ON CONFLICT (name) DO NOTHING
  RETURNING 1
)
UPDATE orders
SET tracking_code = generate_tracking_code(created_at, corridor_key)
WHERE EXISTS (SELECT 1 FROM hardening_run)
  AND payment_status = 'confirmed'
  AND tracking_code ~ '^P[0-9]{9}[A-Z]{2}$'
  AND substring(tracking_code FROM 4 FOR 2)::INTEGER BETWEEN 1 AND 31
  AND substring(tracking_code FROM 6 FOR 2)::INTEGER BETWEEN 1 AND 12;
