import { PLATO_LAND_ORIGINS, telegramCorsHeaders } from "./cors.ts";

function assertEqual(actual: unknown, expected: unknown) {
  if (actual !== expected) throw new Error(`Expected ${String(expected)}, received ${String(actual)}`);
}

Deno.test("Telegram CORS allows the three exact official origins", () => {
  for (const origin of PLATO_LAND_ORIGINS) {
    const headers = telegramCorsHeaders(origin);
    assertEqual(headers?.["Access-Control-Allow-Origin"], origin);
    assertEqual(headers?.["Access-Control-Allow-Methods"], "POST, OPTIONS");
    assertEqual(headers?.["Vary"], "Origin");
  }
});

Deno.test("Telegram CORS rejects untrusted, lookalike, and missing origins", () => {
  for (const origin of ["https://evil.example", "https://platoland.org.evil.example", "http://platoland.org", null]) {
    assertEqual(telegramCorsHeaders(origin), null);
  }
});
