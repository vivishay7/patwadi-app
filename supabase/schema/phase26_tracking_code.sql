-- ============================================
-- PATWADI Phase 26 — Public parcel tracking code
-- Format: P + 9 random digits + OO
-- Example: P482039174DC = random public lookup code, Delhi→Chandigarh (D+C)
-- Run AFTER phase25_operator_agreement.sql
-- ============================================

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

ALTER TABLE orders
  ADD COLUMN IF NOT EXISTS tracking_code TEXT;

CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_tracking_code
  ON orders (tracking_code)
  WHERE tracking_code IS NOT NULL;

-- First letter of origin + first letter of destination from corridor_key slug
CREATE OR REPLACE FUNCTION corridor_city_initials(p_corridor_key TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  normalized TEXT;
  origin_slug TEXT;
  dest_slug TEXT;
BEGIN
  IF p_corridor_key IS NULL OR btrim(p_corridor_key) = '' THEN
    RETURN 'XX';
  END IF;

  normalized := lower(regexp_replace(btrim(p_corridor_key), '-', '_', 'g'));
  origin_slug := split_part(normalized, '_', 1);
  dest_slug := split_part(normalized, '_', 2);

  IF dest_slug = '' OR dest_slug IS NULL THEN
    dest_slug := origin_slug;
  END IF;

  RETURN upper(left(origin_slug, 1)) || upper(left(dest_slug, 1));
END;
$$;

CREATE OR REPLACE FUNCTION random_tracking_digits()
RETURNS TEXT
LANGUAGE plpgsql
AS $$
DECLARE
  v_bytes BYTEA;
  v_random BIGINT;
BEGIN
  -- 9 decimal digits gives 1B possible public lookup codes; use pgcrypto so
  -- paid shipments cannot be enumerated from dates and daily order counts.
  v_bytes := extensions.gen_random_bytes(4);
  v_random := (
    (get_byte(v_bytes, 0)::BIGINT << 24)
    | (get_byte(v_bytes, 1)::BIGINT << 16)
    | (get_byte(v_bytes, 2)::BIGINT << 8)
    | get_byte(v_bytes, 3)::BIGINT
  ) % 1000000000;
  RETURN lpad(v_random::TEXT, 9, '0');
END;
$$;

CREATE OR REPLACE FUNCTION generate_tracking_code(
  p_created_at TIMESTAMPTZ,
  p_corridor_key TEXT
)
RETURNS TEXT
LANGUAGE plpgsql
AS $$
DECLARE
  v_code TEXT;
  v_attempts INTEGER := 0;
BEGIN
  LOOP
    v_code := 'P' || random_tracking_digits() || corridor_city_initials(p_corridor_key);

    IF NOT EXISTS (
      SELECT 1 FROM orders WHERE tracking_code = v_code
    ) THEN
      RETURN v_code;
    END IF;

    v_attempts := v_attempts + 1;
    IF v_attempts >= 10 THEN
      RAISE EXCEPTION 'Unable to allocate unique tracking code';
    END IF;
  END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION set_order_tracking_code()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.payment_status = 'confirmed' AND NEW.tracking_code IS NULL THEN
    NEW.tracking_code := generate_tracking_code(
      COALESCE(NEW.created_at, NOW()),
      NEW.corridor_key
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_set_order_tracking_code ON orders;
CREATE TRIGGER trg_set_order_tracking_code
  BEFORE INSERT OR UPDATE OF payment_status, corridor_key ON orders
  FOR EACH ROW
  EXECUTE FUNCTION set_order_tracking_code();

-- Backfill/rotate confirmed orders so any codes created by the old predictable
-- date + daily sequence scheme are no longer valid public bearer identifiers.
DO $$
DECLARE
  r RECORD;
BEGIN
  FOR r IN
    SELECT id, created_at, corridor_key
    FROM orders
    WHERE payment_status = 'confirmed'
      AND (
        tracking_code IS NULL
        OR (
          tracking_code ~ '^P[0-9]{9}[A-Z]{2}$'
          AND substr(tracking_code, 2, 6) = to_char(COALESCE(created_at, NOW()) AT TIME ZONE 'Asia/Kolkata', 'YYDDMM')
          AND substr(tracking_code, 11, 2) = corridor_city_initials(corridor_key)
        )
      )
    ORDER BY created_at ASC
  LOOP
    UPDATE orders
    SET tracking_code = generate_tracking_code(r.created_at, r.corridor_key)
    WHERE id = r.id;
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION random_tracking_digits FROM PUBLIC;
GRANT EXECUTE ON FUNCTION random_tracking_digits TO service_role;
