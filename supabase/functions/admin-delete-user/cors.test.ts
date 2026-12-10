import { adminDeleteCorsHeaders, PLATO_LAND_ORIGINS } from "./cors.ts";

Deno.test("admin delete CORS echoes only the three official origins", () => {
  for (const origin of PLATO_LAND_ORIGINS) {
    const headers = adminDeleteCorsHeaders(origin);
    if (headers?.["Access-Control-Allow-Origin"] !== origin) throw new Error("official origin was not echoed");
    if (headers?.["Vary"] !== "Origin") throw new Error("Origin cache variance missing");
  }
});

Deno.test("admin delete CORS rejects untrusted and lookalike origins", () => {
  for (const origin of ["https://evil.example", "https://platoland.org.evil.example", "http://platoland.org"]) {
    if (adminDeleteCorsHeaders(origin) !== null) throw new Error("untrusted origin was granted");
  }
});
