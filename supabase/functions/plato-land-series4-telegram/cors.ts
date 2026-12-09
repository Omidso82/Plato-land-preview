export const PLATO_LAND_ORIGINS = [
  "https://platoland.org",
  "https://platoland.xyz",
  "https://platoland.ir",
] as const;

export function telegramCorsHeaders(origin: string | null): Record<string, string> | null {
  if (!origin || !PLATO_LAND_ORIGINS.includes(origin as typeof PLATO_LAND_ORIGINS[number])) return null;
  return {
    "Access-Control-Allow-Origin": origin,
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info, x-supabase-api-version",
    "Cache-Control": "no-store",
    "Vary": "Origin",
  };
}
