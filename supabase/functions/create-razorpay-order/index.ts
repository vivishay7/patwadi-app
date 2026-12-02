// Supabase Edge Function: create-razorpay-order
// Creates a Razorpay order server-side and persists razorpay_order_id to payment_sessions.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsJson, handleCorsPreflight } from "../_shared/cors.ts";
import { checkRateLimit, rateLimitResponse } from "../_shared/rateLimit.ts";

const RATE_LIMIT_MAX = 20;
const RATE_LIMIT_WINDOW_MS = 60 * 60 * 1000;
const DEFAULT_CURRENCY = "INR";

type PackagingType = "mailer" | "box-small" | "box-medium" | "box-large";

function calculatePriceEstimate(
  pickup: { lat: number; lng: number },
  dropoff: { lat: number; lng: number }
): number {
  const R = 6371;
  const dLat = ((dropoff.lat - pickup.lat) * Math.PI) / 180;
  const dLng = ((dropoff.lng - pickup.lng) * Math.PI) / 180;
  const lat1 = (pickup.lat * Math.PI) / 180;
  const lat2 = (dropoff.lat * Math.PI) / 180;

  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLng / 2) ** 2;
  const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  const distanceKm = R * c;

  return Math.round(40 + distanceKm * 6);
}

function autoSelectPackaging(
  length: number,
  width: number,
  height: number,
  unit: "cm" | "inches",
  isFragile: boolean
): PackagingType {
  const volume = length * width * height;
  const volumeCm3 = unit === "inches" ? volume * 16.387 : volume;

  if (isFragile) {
    if (volumeCm3 < 1000) return "box-small";
    if (volumeCm3 < 5000) return "box-medium";
    return "box-large";
  }

  const mailerMax =
    unit === "inches"
      ? { length: 10, width: 6, height: 1 }
      : { length: 25, width: 15, height: 2.5 };

  if (length <= mailerMax.length && width <= mailerMax.width && height <= mailerMax.height) {
    return "mailer";
  }

  if (volumeCm3 < 1000) return "box-small";
  if (volumeCm3 < 5000) return "box-medium";
  return "box-large";
}

function getPackagingCharge(packagingType: PackagingType): number {
  const charges: Record<PackagingType, number> = {
    mailer: 15,
    "box-small": 20,
    "box-medium": 25,
    "box-large": 35,
  };
  return charges[packagingType];
}

function calculatePackagingCharge(body: any): number {
  if (body.needsPackaging !== true) return 0;

  const dimensions = body.dimensions ?? {};
  const length = Number(dimensions.length);
  const width = Number(dimensions.width);
  const height = Number(dimensions.height);
  if (![length, width, height].every((v) => Number.isFinite(v) && v > 0)) {
    throw new Error("Missing valid dimensions for packaging");
  }

  const unit = body.unit === "inches" ? "inches" : "cm";
  const isFragile = body.packageType === "fragile";
  return getPackagingCharge(autoSelectPackaging(length, width, height, unit, isFragile));
}

function getRequired(name: string): string {
  const v = Deno.env.get(name);
  if (!v) throw new Error(`Missing env: ${name}`);
  return v;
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
    const currency = DEFAULT_CURRENCY;
    const corridorKey: string = body.corridorKey;
    const pickup_location: string = body.pickup_location;
    const dropoff_location: string = body.dropoff_location;
    const weight_kg: number | undefined = body.weight_kg;
    const dimensions: any | undefined = body.dimensions;
    const contents: string | undefined = body.contents;
    const priority: string | undefined = body.priority;

    if (!corridorKey || !pickup_location || !dropoff_location) {
      return corsJson({ error: "Missing required booking/payment fields" }, { status: 400 });
    }

    const { data: corridor, error: corridorErr } = await supabase
      .from("corridors")
      .select("origin_lat, origin_lng, destination_lat, destination_lng, active")
      .eq("key", corridorKey)
      .eq("active", true)
      .maybeSingle();

    if (corridorErr) {
      return corsJson({ error: corridorErr.message }, { status: 500 });
    }
    if (!corridor) {
      return corsJson({ error: "Corridor not supported" }, { status: 400 });
    }

    // The client still displays an estimate, but the payable amount must be server-authoritative.
    const basePrice = calculatePriceEstimate(
      { lat: Number(corridor.origin_lat), lng: Number(corridor.origin_lng) },
      { lat: Number(corridor.destination_lat), lng: Number(corridor.destination_lng) }
    );
    const packagingCharge = calculatePackagingCharge(body);
    const discount = priority === "48hrs" ? 5 : 0;
    const serverPriceEstimate = Math.max(0, basePrice + packagingCharge - discount);
    const amountInPaise = Math.round(serverPriceEstimate * 100);
    if (amountInPaise < 100) {
      return corsJson({ error: "Amount below minimum" }, { status: 400 });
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
        price_estimate: serverPriceEstimate,
      })
      .select("id")
      .single();

    if (sessionErr || !session) {
      return corsJson({ error: sessionErr?.message || "Failed to create payment session" }, { status: 500 });
    }

    return corsJson({
      razorpayOrderId,
      paymentSessionId: session.id,
      amountInPaise,
      priceEstimate: serverPriceEstimate,
    });
  } catch (e) {
    const msg = e instanceof Error ? e.message : "Unknown error";
    return corsJson({ error: msg }, { status: 500 });
  }
});

