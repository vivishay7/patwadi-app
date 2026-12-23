// Supabase Edge Function: create-razorpay-order
// Creates a Razorpay order server-side and persists razorpay_order_id to payment_sessions.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsJson, handleCorsPreflight } from "../_shared/cors.ts";
import { checkRateLimit, rateLimitResponse } from "../_shared/rateLimit.ts";

const RATE_LIMIT_MAX = 20;
const RATE_LIMIT_WINDOW_MS = 60 * 60 * 1000;
const AMOUNT_TOLERANCE_PAISE = 100;
const DEFAULT_ENDPOINT_RADIUS_KM = 60;
const ENDPOINT_RADIUS_BY_CITY: Record<string, number> = {
  delhi: 55,
  chandigarh: 40,
  mumbai: 40,
  pune: 35,
  mandi: 25,
  shimla: 25,
  manali: 25,
};
const ALLOWED_PACKAGING_CHARGES = new Set([0, 15, 20, 25, 35]);
const ALLOWED_DISCOUNTS = new Set([0, 5]);

type CorridorRow = {
  key: string;
  origin_city: string;
  origin_lat: number;
  origin_lng: number;
  destination_city: string;
  destination_lat: number;
  destination_lng: number;
  active: boolean;
};

function getRequired(name: string): string {
  const v = Deno.env.get(name);
  if (!v) throw new Error(`Missing env: ${name}`);
  return v;
}

function numberFromBody(value: unknown): number | null {
  const n = typeof value === "number" ? value : Number(value);
  return Number.isFinite(n) ? n : null;
}

function normalizeCity(city: string): string {
  return city.trim().toLowerCase();
}

function endpointRadiusKm(city: string): number {
  return ENDPOINT_RADIUS_BY_CITY[normalizeCity(city)] ?? DEFAULT_ENDPOINT_RADIUS_KM;
}

function haversineKm(lat1: number, lng1: number, lat2: number, lng2: number): number {
  const toRad = (deg: number) => (deg * Math.PI) / 180;
  const dLat = toRad(lat2 - lat1);
  const dLng = toRad(lng2 - lng1);
  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLng / 2) ** 2;
  return 6371 * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

function isNearEndpoint(
  point: { lat: number; lng: number },
  endpoint: { city: string; lat: number; lng: number }
): boolean {
  return haversineKm(point.lat, point.lng, endpoint.lat, endpoint.lng) <= endpointRadiusKm(endpoint.city);
}

function calculateBasePriceRupees(
  pickup: { lat: number; lng: number },
  dropoff: { lat: number; lng: number }
): number {
  return Math.round(40 + haversineKm(pickup.lat, pickup.lng, dropoff.lat, dropoff.lng) * 6);
}

function validateCorridorCoordinates(
  corridor: CorridorRow,
  pickup: { lat: number; lng: number },
  dropoff: { lat: number; lng: number }
): boolean {
  const origin = {
    city: corridor.origin_city,
    lat: Number(corridor.origin_lat),
    lng: Number(corridor.origin_lng),
  };
  const destination = {
    city: corridor.destination_city,
    lat: Number(corridor.destination_lat),
    lng: Number(corridor.destination_lng),
  };

  const forward = isNearEndpoint(pickup, origin) && isNearEndpoint(dropoff, destination);
  const reverse = isNearEndpoint(pickup, destination) && isNearEndpoint(dropoff, origin);
  return forward || reverse;
}

Deno.serve(async (req) => {
  const preflight = handleCorsPreflight(req);
  if (preflight) return preflight;

  try {
    const supabaseUrl = getRequired("SUPABASE_URL");
    const serviceRoleKey = getRequired("SUPABASE_SERVICE_ROLE_KEY");
    const razorpayKeyId = getRequired("RAZORPAY_KEY_ID");
    const razorpayKeySecret = getRequired("RAZORPAY_KEY_SECRET");

    const supabase = createClient(supabaseUrl, serviceRoleKey);

    // Require authenticated user (customer)
    const authHeader = req.headers.get("Authorization") || "";
    const token = authHeader.replace("Bearer ", "");
    const authed = createClient(
      supabaseUrl,
      Deno.env.get("SUPABASE_ANON_KEY") || "",
      { global: { headers: { Authorization: `Bearer ${token}` } } }
    );
    const {
      data: { user },
      error: userError,
    } = await authed.auth.getUser();
    if (userError || !user) {
      return corsJson({ error: "Unauthorized" }, { status: 401 });
    }

    const body = await req.json();
    const currency: string = body.currency || "INR";
    const corridorKey: string = body.corridorKey;
    const pickup_location: string = body.pickup_location;
    const dropoff_location: string = body.dropoff_location;
    const pickupLat = numberFromBody(body.pickup_lat);
    const pickupLng = numberFromBody(body.pickup_lng);
    const dropoffLat = numberFromBody(body.dropoff_lat);
    const dropoffLng = numberFromBody(body.dropoff_lng);
    const weight_kg: number | undefined = body.weight_kg;
    const dimensions: any | undefined = body.dimensions;
    const contents: string | undefined = body.contents;
    const clientAmountInPaise = numberFromBody(body.amountInPaise);
    const packagingCharge = Math.round(numberFromBody(body.packaging_charge) ?? 0);
    const discount = Math.round(numberFromBody(body.discount) ?? 0);

    if (!corridorKey || !pickup_location || !dropoff_location) {
      return corsJson({ error: "Missing required booking/payment fields" }, { status: 400 });
    }
    if (currency !== "INR") {
      return corsJson({ error: "Unsupported currency" }, { status: 400 });
    }
    if (pickupLat == null || pickupLng == null || dropoffLat == null || dropoffLng == null) {
      return corsJson({ error: "Missing pickup/dropoff coordinates" }, { status: 400 });
    }
    if (!ALLOWED_PACKAGING_CHARGES.has(packagingCharge)) {
      return corsJson({ error: "Invalid packaging charge" }, { status: 400 });
    }
    if (!ALLOWED_DISCOUNTS.has(discount)) {
      return corsJson({ error: "Invalid discount" }, { status: 400 });
    }

    const { data: corridor, error: corridorErr } = await supabase
      .from("corridors")
      .select("key, origin_city, origin_lat, origin_lng, destination_city, destination_lat, destination_lng, active")
      .eq("key", corridorKey)
      .eq("active", true)
      .maybeSingle();

    if (corridorErr) {
      return corsJson({ error: corridorErr.message || "Could not validate corridor" }, { status: 500 });
    }
    if (!corridor) {
      return corsJson({ error: "Unsupported corridor" }, { status: 400 });
    }

    const pickupPoint = { lat: pickupLat, lng: pickupLng };
    const dropoffPoint = { lat: dropoffLat, lng: dropoffLng };
    if (!validateCorridorCoordinates(corridor as CorridorRow, pickupPoint, dropoffPoint)) {
      return corsJson({ error: "Pickup/dropoff coordinates do not match corridor" }, { status: 400 });
    }

    const priceEstimate = Math.max(
      0,
      calculateBasePriceRupees(pickupPoint, dropoffPoint) + packagingCharge - discount
    );
    const amountInPaise = Math.round(priceEstimate * 100);
    if (amountInPaise < 100) {
      return corsJson({ error: "Amount below minimum" }, { status: 400 });
    }
    if (
      clientAmountInPaise == null ||
      Math.abs(clientAmountInPaise - amountInPaise) > AMOUNT_TOLERANCE_PAISE
    ) {
      return corsJson({ error: "Payment amount mismatch" }, { status: 400 });
    }

    const rateLimit = await checkRateLimit(
      supabase,
      `create-razorpay-order:user:${user.id}`,
      RATE_LIMIT_MAX,
      RATE_LIMIT_WINDOW_MS
    );
    if (!rateLimit.allowed) return rateLimitResponse(rateLimit.retryAfterSec);

    // Create Razorpay order
    const auth = btoa(`${razorpayKeyId}:${razorpayKeySecret}`);
    const rpRes = await fetch("https://api.razorpay.com/v1/orders", {
      method: "POST",
      headers: {
        Authorization: `Basic ${auth}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        amount: amountInPaise,
        currency,
        receipt: `pw_${Date.now().toString(36)}`,
        payment_capture: 1,
      }),
    });

    const rpJson = await rpRes.json();
    if (!rpRes.ok) {
      return corsJson({ error: rpJson?.error?.description || "Razorpay order create failed" }, { status: 502 });
    }

    const razorpayOrderId = rpJson.id as string;
    const { data: session, error: sessionErr } = await supabase
      .from("payment_sessions")
      .insert({
        user_id: user.id,
        corridor_key: corridorKey,
        amount_in_paise: amountInPaise,
        currency,
        razorpay_order_id: razorpayOrderId,
        pickup_location,
        dropoff_location,
        weight_kg: weight_kg ?? null,
        dimensions: dimensions ?? null,
        contents: contents ?? null,
        price_estimate: priceEstimate,
      })
      .select("id")
      .single();

    if (sessionErr || !session) {
      return corsJson({ error: sessionErr?.message || "Failed to create payment session" }, { status: 500 });
    }

    return corsJson({ razorpayOrderId, paymentSessionId: session.id, amountInPaise });
  } catch (e) {
    const msg = e instanceof Error ? e.message : "Unknown error";
    return corsJson({ error: msg }, { status: 500 });
  }
});

