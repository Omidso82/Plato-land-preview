"""Browser acceptance for P07 using isolated PostgreSQL and verified fixture sessions."""
import json
import os
import time
from playwright.sync_api import expect, sync_playwright

origin = "http://127.0.0.1:4185"
event = "00000000-0000-0000-0000-000000000003"
with sync_playwright() as playwright:
    browser = playwright.chromium.launch(executable_path=os.environ.get("CHROMIUM_PATH"))
    for width, token in ((390, "fixture-user"), (1280, "fixture-owner")):
        context = browser.new_context(viewport={"width": width, "height": 844}, is_mobile=width == 390, has_touch=width == 390)
        page = context.new_page()
        page.route("**/*", lambda route: route.continue_()
                   if route.request.url.startswith((origin+"/", "http://127.0.0.1:54321/")) else route.abort())
        session = {"access_token": token, "refresh_token": "fixture",
                   "expires_at": int(time.time())+3600, "user": {"id": "browser-fixture"}}
        page.add_init_script(f"localStorage.setItem('sb-127-auth-token', JSON.stringify({json.dumps(session)}))")
        route = "/universal-prediction" + ("-admin" if token == "fixture-owner" else "")
        if os.environ.get("P08_ACCEPTANCE") == "true":
            endpoint = origin+"/api/universal-prediction-admin?id="+event
            assert context.request.get(endpoint).status == 401
            assert context.request.get(endpoint, headers={
                "Authorization": "Bearer 00000000-0000-0000-0000-000000000090",
                "X-User-Id": "00000000-0000-0000-0000-000000000090",
            }).status == 401
        page.goto(origin+route+"?id="+event)
        expect(page.get_by_role("heading", name="پیش‌بینی مصنوعی")).to_be_visible()
        assert page.locator("main").evaluate("(el) => getComputedStyle(el).direction") == "rtl"
        assert page.evaluate("document.documentElement.scrollWidth <= window.innerWidth")
        if token == "fixture-user":
            page.get_by_role("radio", name="الف").check()
            page.get_by_role("button", name="ثبت پاسخ").click()
            expect(page.get_by_text("پاسخ ثبت‌شده: الف")).to_be_visible()
            page.goto(origin+"/universal-prediction-admin?id="+event)
            expect(page.get_by_role("alert")).to_contain_text("دسترسی مالک")
        else:
            page.get_by_role("button", name="بستن ثبت پاسخ").click()
            page.get_by_role("textbox", name="دلیل").fill("آزمون مصنوعی")
            page.get_by_role("button", name="ثبت کلید سفارشی").click()
            page.get_by_role("button", name="پیش‌نمایش ارزیابی").click()
            expect(page.get_by_text("پاسخ صحیح 1 از 1")).to_be_visible()
        context.close()
        print(f"PASS Chromium {width}px RTL and verified {token} workflow")
