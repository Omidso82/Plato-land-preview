import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { predictionAllowedOrigins, predictionCorsHeaders } from "./cors.ts";

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("Origin");
  const headers = predictionCorsHeaders(origin);
  const reply = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), { status, headers });
  if (origin && !predictionAllowedOrigins.has(origin)) return reply({ error: "Origin not allowed." }, 403);
  if (req.method === "OPTIONS") return new Response("ok", { headers });
  if (req.method !== "POST") return reply({ error: "Method not allowed." }, 405);

  try {
    const url = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !serviceKey) return reply({ error: "Service configuration unavailable." }, 500);
    const body = await req.json().catch(() => null);
    const campaignId = typeof body?.campaign_id === "string" ? body.campaign_id : "";
    const voter = typeof body?.plato_id === "string" ? body.plato_id.trim() : "";
    const response = body?.response;
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(campaignId)) {
      return reply({ error: "شناسه پیش‌بینی معتبر نیست." }, 400);
    }
    if (!/^[A-Za-z0-9_-]{2,80}$/.test(voter)) return reply({ error: "Plato ID معتبر نیست." }, 400);
    if (!response || typeof response !== "object" || Array.isArray(response) || JSON.stringify(response).length > 12000) {
      return reply({ error: "پاسخ پیش‌بینی معتبر نیست." }, 400);
    }

    const admin = createClient(url, serviceKey, { auth: { autoRefreshToken: false, persistSession: false } });
    const { data: campaign, error: campaignError } = await admin
      .from("plato_land_prediction_campaigns")
      .select("id,event_key,status,is_open,opens_at,closes_at,questions")
      .eq("id", campaignId).maybeSingle();
    if (campaignError) throw campaignError;
    if (!campaign || campaign.status !== "published") return reply({ error: "این پیش‌بینی در دسترس نیست." }, 404);

    if (!/^series[1-9][0-9]*$/.test(campaign.event_key)) {
      return reply({ error: "این پیش‌بینی به یک سری رسمی متصل نیست." }, 409);
    }
    const { data: series, error: seriesError } = await admin.rpc(
      "plato_public_prediction_series_status",
      { p_event_key: campaign.event_key },
    );
    if (seriesError) throw seriesError;
    if (!series || series.lifecycle_status === "archived") {
      return reply({ error: "سری این پیش‌بینی بایگانی شده یا در فهرست رسمی نیست." }, 409);
    }

    const now = Date.now();
    if (!campaign.is_open || (campaign.opens_at && now < Date.parse(campaign.opens_at)) ||
        (campaign.closes_at && now >= Date.parse(campaign.closes_at))) {
      return reply({ error: "مهلت ثبت پیش‌بینی باز نیست یا به پایان رسیده است." }, 409);
    }

    const questions = Array.isArray(campaign.questions) ? campaign.questions : [];
    const questionIds = questions.map((q: any) => typeof q?.id === "string" ? q.id : "").filter(Boolean);
    if (questionIds.length !== questions.length || new Set(questionIds).size !== questionIds.length) {
      return reply({ error: "تعریف سؤال‌های این پیش‌بینی معتبر نیست؛ لطفاً با مدیریت تماس بگیرید." }, 503);
    }
    const submittedKeys = Object.keys(response);
    if (submittedKeys.length !== questionIds.length || questionIds.some((id: string) => !(id in response)) ||
        submittedKeys.some((key: string) => !questionIds.includes(key))) {
      return reply({ error: "لطفاً به همه سؤال‌های پیش‌بینی پاسخ بدهید." }, 400);
    }
    for (const q of questions) {
      const value = response[q.id];
      if (campaignId === "1afedb6b-a6d6-4b7e-9dcf-3398faf95ec4" && q?.exactScore) {
        const cfg = q.exactScore;
        const players = Array.isArray(cfg.players) ? cfg.players : [];
        const match = typeof value === "string" ? value.trim().match(/^(.+?)\\s*\\|\\s*(\\d+)-(\\d+)$/) : null;
        const winner = match?.[1]?.trim();
        const high = match ? Number(match[2]) : NaN;
        const low = match ? Number(match[3]) : NaN;
        if (campaign.event_key !== "series4" || q.match?.matchId !== "R2-1" ||
            players.length !== 2 || players[0] !== "_Rz_" || players[1] !== "ghashang" ||
            cfg.target !== 5 || cfg.maxScore !== 7 || !match ||
            !players.includes(winner) || !Number.isSafeInteger(high) || !Number.isSafeInteger(low) ||
            high < 5 || high > 7 || low < 0 || low > 4 || high <= low ||
            !Array.isArray(q.options) || !q.options.includes(value.trim())) {
          return reply({ error: "نتیجه باید دو امتیاز معتبر مطابق قانون مسابقه باشد." }, 400);
        }
      }
      if (typeof value !== "string" && typeof value !== "number") return reply({ error: "یکی از پاسخ‌ها قالب نامعتبر دارد." }, 400);
      const normalized = String(value).trim();
      if (!normalized || normalized.length > 500) return reply({ error: "همه پاسخ‌ها باید کامل و حداکثر ۵۰۰ نویسه باشند." }, 400);
      if (q.type === "select" && (!Array.isArray(q.options) || !q.options.includes(normalized))) {
        return reply({ error: "یکی از گزینه‌های انتخابی معتبر نیست." }, 400);
      }
    }

    const { error: insertError } = await admin.from("plato_land_prediction_entries").insert({
      campaign_id: campaignId,
      voter_plato_id: voter,
      voter_plato_id_normalized: voter.toLowerCase(),
      response,
    });
    if (insertError?.code === "23505") return reply({ error: "این Plato ID قبلاً در این پیش‌بینی شرکت کرده است." }, 409);
    if (insertError?.code === "55000") return reply({ error: "مهلت ثبت پاسخ پایان یافته یا سری بایگانی شده است." }, 409);
    if (insertError) throw insertError;
    return reply({ saved: true, message: "پیش‌بینی شما با موفقیت ثبت شد." }, 201);
  } catch (error) {
    console.error("plato-land-predictions-submit", error);
    return reply({ error: "ثبت پیش‌بینی انجام نشد. لطفاً کمی بعد دوباره تلاش کنید." }, 500);
  }
});
