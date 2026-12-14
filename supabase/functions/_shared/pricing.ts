export interface PriceCoordinate {
  lat: number;
  lng: number;
}

function haversineKm(from: PriceCoordinate, to: PriceCoordinate): number {
  const toRad = (deg: number) => (deg * Math.PI) / 180;
  const dLat = toRad(to.lat - from.lat);
  const dLng = toRad(to.lng - from.lng);
  const lat1 = toRad(from.lat);
  const lat2 = toRad(to.lat);

  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLng / 2) ** 2;

  return 6371 * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

export function calculateBasePriceEstimate(
  pickup: PriceCoordinate,
  dropoff: PriceCoordinate
): number {
  const distanceKm = haversineKm(pickup, dropoff);
  return Math.round(40 + distanceKm * 6);
}
