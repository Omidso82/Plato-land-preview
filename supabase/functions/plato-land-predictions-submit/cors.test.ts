import { predictionAllowedOrigins, predictionCorsHeaders } from "./cors.ts";

Deno.test("prediction endpoint allows only the approved ORG and IR origins", () => {
  for (const origin of predictionAllowedOrigins) {
    const headers = predictionCorsHeaders(origin);
    if (headers.get("Access-Control-Allow-Origin") !== origin) {
      throw new Error(`expected exact allow-origin for ${origin}`);
    }
    if (headers.get("Access-Control-Allow-Methods") !== "POST, OPTIONS") {
      throw new Error("unexpected CORS methods");
    }
  }
  for (const origin of ["https://platoland.xyz", "https://evil.example", null]) {
    if (predictionCorsHeaders(origin).has("Access-Control-Allow-Origin")) {
      throw new Error(`unapproved origin received CORS access: ${origin}`);
    }
  }
});

Deno.test("prediction endpoint varies its CORS response by Origin", () => {
  if (predictionCorsHeaders("https://platoland.ir").get("Vary") !== "Origin") {
    throw new Error("Vary: Origin is required");
  }
});
