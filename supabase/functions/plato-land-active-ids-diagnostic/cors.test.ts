import { activeIdsCorsHeaders, PLATO_LAND_ORIGINS } from "./cors.ts";

Deno.test("active IDs CORS echoes each exact official origin", () => {
  for (const origin of PLATO_LAND_ORIGINS) {
    const headers = activeIdsCorsHeaders(origin);
    if (headers["Access-Control-Allow-Origin"] !== origin) throw new Error("origin was not echoed");
    if (headers["Vary"] !== "Origin") throw new Error("Origin cache variance missing");
    if (headers["Access-Control-Allow-Methods"] !== "POST, OPTIONS") throw new Error("methods mismatch");
  }
});

Deno.test("active IDs CORS does not grant untrusted origins", () => {
  for (const origin of ["https://evil.example", "https://platoland.ir.evil.example", "http://platoland.ir"]) {
    const headers = activeIdsCorsHeaders(origin);
    if (headers["Access-Control-Allow-Origin"] === origin) throw new Error("untrusted origin was granted");
  }
});
