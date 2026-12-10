import assert from "node:assert/strict";
import { chromium } from "playwright";

const base = "http://127.0.0.1:4173";
const projectRef = "dfrppbapaaydbjeflozw";
const syntheticId = "00000000-0000-4000-8000-000000000001";
const syntheticUser = (role) => ({
  id: syntheticId,
  aud: "authenticated",
  role: "authenticated",
  email: "r127-"+role+"@example.test",
  email_confirmed_at: "2026-01-01T00:00:00Z",
  app_metadata: { provider: "email", providers: ["email"] },
  user_metadata: { display_name: "Synthetic "+role, plato_id: "R127_"+role },
  identities: [],
  created_at: "2026-01-01T00:00:00Z",
});
const dbWrites = [];
const apiCalls = [];
const browser = await chromium.launch({ headless: true });
async function openRole(role, path = "/account?page=admin&section=overview", mobile = true) {
  const context = await browser.newContext({
    viewport: mobile ? { width: 390, height: 844 } : { width: 1280, height: 900 },
    isMobile: mobile, hasTouch: mobile, deviceScaleFactor: mobile ? 2 : 1,
  });
  const user = syntheticUser(role);
  const session = {
    access_token: "synthetic-only-token",
    token_type: "bearer",
    expires_in: 3600,
    expires_at: 4102444800,
    refresh_token: "synthetic-only-refresh",
    user,
  };
  await context.addInitScript(({ projectRef, session }) => {
    localStorage.setItem("sb-" + projectRef + "-auth-token", JSON.stringify(session));
  }, { projectRef, session });
  await context.route("https://"+projectRef+".supabase.co/**", async route => {
    const req = route.request();
    const url = new URL(req.url());
    apiCalls.push({role,method:req.method(),path:url.pathname});
    if (url.pathname === "/auth/v1/user") {
      return route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(user) });
    }
    if (url.pathname === "/rest/v1/rpc/current_user_role") {
      const value = role === "owner" ? "owner" : role === "tournament_admin" ? "tournament_admin" : role === "scanner_operator" ? "tournament_admin" : "player";
      return route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(value) });
    }
    if (url.pathname === "/rest/v1/profiles") {
      return route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify({
        display_name: "Synthetic "+role, plato_id: "R127_"+role, avatar_url: null, id: syntheticId,
      }), headers: { "content-range": "0-0/1" } });
    }
    if (url.pathname === "/rest/v1/plato_id_scanner_access" && req.method() === "GET") {
      const row = role === "scanner_operator" ? {
        user_id: syntheticId, email: user.email, status: "approved",
        requested_at: "2026-01-01T00:00:00Z", reviewed_at: "2026-01-01T00:00:00Z",
      } : null;
      return route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(row), headers: { "content-range": row ? "0-0/1" : "*/0" } });
    }
    if (url.pathname.startsWith("/rest/v1/") && !["GET","HEAD","OPTIONS"].includes(req.method())) {
      dbWrites.push({role,method:req.method(),path:url.pathname});
      return route.fulfill({ status: 403, contentType: "application/json", body: JSON.stringify({ message: "Synthetic read-only fixture" }) });
    }
    if (url.pathname.startsWith("/rest/v1/")) {
      return route.fulfill({ status: 200, contentType: "application/json", body: "[]", headers: { "content-range": "*/0" } });
    }
    if (url.pathname.startsWith("/functions/v1/")) {
      if (url.pathname.endsWith("/plato-land-active-ids-diagnostic")) {
        if (req.method() === "OPTIONS") return route.fulfill({ status: 204, headers: {
          "access-control-allow-origin": req.headers().origin || base,
          "access-control-allow-methods": "POST, OPTIONS",
          "access-control-allow-headers": "authorization, apikey, content-type, x-client-info",
          "vary": "Origin",
        }});
        let body = {};
        try { body = req.postDataJSON(); } catch {}
        if (body.action === "activate_webhook") apiCalls.push({role,method:"ACTIVATE",path:url.pathname});
        return route.fulfill({ status: 403, contentType: "application/json", headers: { "access-control-allow-origin": req.headers().origin || base, "vary": "Origin" }, body: JSON.stringify({ error: "Forbidden" }) });
      }
      return route.fulfill({ status: 401, contentType: "application/json", body: JSON.stringify({ error: "Synthetic test fixture" }) });
    }
    return route.fulfill({ status: 200, contentType: "application/json", body: "[]" });
  });
  const page = await context.newPage();
  await page.goto(base + path, { waitUntil: "domcontentloaded" });
  return { context, page };
}
try {
  const owner = await openRole("owner");
  const { page } = owner;
  const nav = page.getByRole("navigation", { name: "بخش‌های مدیریت" });
  try { await nav.waitFor({ timeout: 15000 }); }
  catch (error) {
    console.log("DEBUG URL", page.url());
    console.log("DEBUG BODY", (await page.locator("body").innerText()).slice(0, 5000));
    console.log("DEBUG SESSION", await page.evaluate(key => localStorage.getItem(key), "sb-"+projectRef+"-auth-token"));
    console.log("DEBUG API CALLS", JSON.stringify(apiCalls));
    throw error;
  }
  await page.getByRole("heading", { name: "داشبورد مالک" }).waitFor();
  assert.ok(await nav.getByRole("button").count() >= 13, "owner dashboard should expose all management sections");
  const width = await page.evaluate(() => ({ inner: innerWidth, doc: document.documentElement.scrollWidth }));
  assert.ok(width.doc <= width.inner, "390px mobile page should not overflow horizontally");
  const columns = await nav.evaluate(el => getComputedStyle(el).gridTemplateColumns.split(" ").length);
  assert.equal(columns, 2, "admin cards should use two mobile columns");

  const cardCount = await nav.getByRole("button").count();
  const labels = await nav.getByRole("button").allTextContents();
  for (let i = 1; i < cardCount; i++) {
    await nav.getByRole("button").nth(i).click();
    await page.waitForURL(url => new URL(url).searchParams.get("section") !== "overview");
    const openedSection = new URL(page.url()).searchParams.get("section");
    assert.ok(openedSection, "every dashboard card must open an internal section: "+labels[i]);
    assert.ok(await page.getByRole("button", { name: "بازگشت به داشبورد" }).isVisible(),
      "each card view must show the fixed return control: "+labels[i]);
    assert.equal(await nav.isVisible(), false, "dashboard cards should not remain below the detail view: "+labels[i]);
    await page.getByRole("button", { name: "بازگشت به داشبورد" }).click();
    await page.waitForURL(url => new URL(url).searchParams.get("section") === "overview");
  }
  console.log("PASS owner mobile navigation for all "+(cardCount-1)+" section cards and dedicated detail views");

  const tournamentsButton = nav.getByRole("button", { name: /^مسابقات/ });
  await page.evaluate(() => window.scrollTo({top:Math.min(620, document.documentElement.scrollHeight-window.innerHeight-20),behavior:"instant"}));
  await tournamentsButton.evaluate(el => el.scrollIntoView({block:"center",behavior:"instant"}));
  const dashboardScroll = await page.evaluate(() => window.scrollY);
  console.log("SCROLL METRICS", JSON.stringify(await page.evaluate(()=>({y:window.scrollY,inner:innerHeight,doc:document.documentElement.scrollHeight,body:document.body.scrollHeight,nav:document.querySelector(".admin-section-nav")?.getBoundingClientRect().toJSON(),root:document.querySelector(".app-shell")?.getBoundingClientRect().toJSON()}))));
  assert.ok(dashboardScroll > 0, "mobile dashboard needs a nonzero scroll position for restoration coverage");
  await tournamentsButton.click();
  await page.waitForURL(/section=tournaments/);
  const titleField = page.getByLabel("عنوان مسابقه");
  await titleField.waitFor();
  await titleField.fill("R127 synthetic unsaved tournament");
  await page.getByRole("button", { name: "بازگشت به داشبورد" }).click();
  await page.waitForURL(/section=overview/);
  try { await page.waitForFunction(y => Math.abs(window.scrollY-y) < 8, dashboardScroll, { timeout: 5000 }); }
  catch (error) {
    console.log("SCROLL DEBUG", JSON.stringify({expected:dashboardScroll,actual:await page.evaluate(()=>window.scrollY),url:page.url(),state:await page.evaluate(()=>history.state)}));
    throw error;
  }

  await nav.getByRole("button", { name: /^بازیکنان و سوابق/ }).click();
  await page.waitForURL(/section=players/);
  await page.getByRole("button", { name: /مدیریت آیدی‌های فعال/ }).click();
  const loadReports = page.getByRole("button", { name: "دریافت گزارش‌های ذخیره‌شده" });
  await loadReports.waitFor();
  await loadReports.click();
  await page.getByRole("alert").filter({ hasText: /فقط برای مالک سایت مجاز است/ }).waitFor();

  let dialogText = "";
  page.once("dialog", async dialog => { dialogText = dialog.message(); await dialog.dismiss(); });
  await page.getByRole("button", { name: "فعال‌سازی دریافت خودکار تلگرام" }).click();
  assert.match(dialogText, /پیام‌های منتظر حذف نمی‌شوند/);
  assert.equal(apiCalls.filter(x => x.role === "owner" && x.method === "ACTIVATE").length, 0,
    "dismissing the confirmation must not invoke the activation endpoint");
  await page.getByRole("button", { name: "بازگشت به داشبورد" }).click();
  await page.waitForURL(/section=overview/);
  await tournamentsButton.click();
  await page.waitForURL(/section=tournaments/);
  assert.equal(await page.getByLabel("عنوان مسابقه").inputValue(), "R127 synthetic unsaved tournament",
    "unsaved tournament form input must survive section changes");
  await page.getByRole("button", { name: "بازگشت به داشبورد" }).click();
  await page.waitForURL(/section=overview/);

  const backScroll = await page.evaluate(() => window.scrollY);
  await nav.getByRole("button", { name: /^مدیران مسابقه/ }).evaluate(el => el.click());
  await page.waitForURL(/section=managers/);
  await page.goBack();
  await page.waitForURL(/section=overview/);
  try { await page.waitForFunction(y => Math.abs(window.scrollY-y) < 8, backScroll, { timeout: 5000 }); }
  catch (error) {
    console.log("BACK SCROLL DEBUG", JSON.stringify({expected:backScroll,actual:await page.evaluate(()=>window.scrollY),url:page.url(),state:await page.evaluate(()=>history.state)}));
    throw error;
  }

  await page.goto(base + "/account?page=admin&section=users", { waitUntil: "domcontentloaded" });
  await page.getByRole("button", { name: "بازگشت به داشبورد" }).waitFor();
  await page.reload({ waitUntil: "domcontentloaded" });
  await page.getByRole("button", { name: "بازگشت به داشبورد" }).waitFor();
  console.log("PASS owner cards, dedicated sections, mobile layout, return, scroll restore, browser Back/reload, unsaved form retention, confirm-cancel safety");

  const manager = await openRole("tournament_admin");
  const managerNav = manager.page.getByRole("navigation", { name: "بخش‌های مدیریت" });
  await managerNav.waitFor();
  assert.equal(await managerNav.getByRole("button").count(), 3, "tournament manager should see only their three assigned operations");
  assert.equal(await managerNav.getByRole("button", { name: /مسابقات$/ }).count(), 0, "tournament manager must not see owner tournament editor");
  await manager.context.close();
  console.log("PASS tournament-manager role guard");

  const player = await openRole("player");
  await player.page.getByRole("heading", { name: "دسترسی مدیریت تأیید نشد" }).waitFor();
  assert.equal(await player.page.getByRole("navigation", { name: "بخش‌های مدیریت" }).count(), 0, "regular users must not see admin navigation");
  await player.context.close();
  console.log("PASS regular-user role guard");

  const scanner = await openRole("scanner_operator", "/series2-slides-manager", false);
  try { await scanner.page.getByRole("button", { name: /تصاویر و آپلود/ }).waitFor({ timeout: 15000 }); }
  catch (error) {
    console.log("SCANNER DEBUG BODY", (await scanner.page.locator("body").innerText()).slice(0,4000));
    console.log("SCANNER DEBUG CALLS", JSON.stringify(apiCalls.filter(x=>x.role==="scanner_operator")));
    throw error;
  }
  assert.equal(await scanner.page.getByRole("button", { name: /مدیریت دسترسی اپراتورها/ }).count(), 0,
    "Scanner operator must not receive owner-only operator controls");
  await scanner.context.close();
  console.log("PASS synthetic approved Scanner-operator route");

  console.log("INTERCEPTED POST CALLS", JSON.stringify(dbWrites));
  const readOnlyRpcCalls = new Set([
    "/rest/v1/rpc/current_user_role",
    "/rest/v1/rpc/series4_registration_rule_slides",
    "/rest/v1/rpc/plato_temp_public_series3_active",
    "/rest/v1/rpc/plato_temp_public_archive_status",
  ]);
  assert.deepEqual(dbWrites.filter(call => !readOnlyRpcCalls.has(call.path)), [],
    "synthetic tests must issue no mutations to the live database origin");
  console.log("PASS zero database writes; all Supabase calls were intercepted by synthetic read-only fixtures");
} finally {
  await browser.close();
}
