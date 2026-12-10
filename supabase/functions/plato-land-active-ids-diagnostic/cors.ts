export const PLATO_LAND_ORIGINS = [
  "https://platoland.org",
  "https://platoland.xyz",
  "https://platoland.ir",
] as const;

const baseHeaders: Record<string, string> = {
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Cache-Control": "no-store",
  "Vary": "Origin",
};

export function activeIdsCorsHeaders(origin: string | null): Record<string, string> {
  return {
    ...baseHeaders,
    "Access-Control-Allow-Origin": origin && PLATO_LAND_ORIGINS.includes(origin as typeof PLATO_LAND_ORIGINS[number])
      ? origin
      : "https://platoland.org",
  };
}
