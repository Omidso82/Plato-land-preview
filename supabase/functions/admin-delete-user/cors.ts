export const PLATO_LAND_ORIGINS = [
  "https://platoland.org",
  "https://platoland.xyz",
  "https://platoland.ir",
] as const;

export function adminDeleteCorsHeaders(origin: string | null): Record<string, string> | null {
  if (origin && !PLATO_LAND_ORIGINS.includes(origin as typeof PLATO_LAND_ORIGINS[number])) return null;
  return {
    "Access-Control-Allow-Origin": origin ?? "https://platoland.org",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
    "Cache-Control": "no-store",
  };
}
