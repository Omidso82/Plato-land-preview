"""Browser acceptance for the isolated P05 fixture."""
import os
import time

import json
from playwright.sync_api import expect, sync_playwright


with sync_playwright() as playwright:
    browser = playwright.chromium.launch(executable_path=os.environ.get("CHROMIUM_PATH"))
    for width, token in [(1280, "fixture-owner"), (390, "fixture-results"), (390, "fixture-user")]:
        context = browser.new_context(viewport={"width": width, "height": 844},
                                      is_mobile=width == 390, has_touch=width == 390)
        page = context.new_page()
        page.route("**/*", lambda route: route.continue_()
                   if route.request.url.startswith(("http://127.0.0.1:4185/", "http://127.0.0.1:54321/"))
                   else route.abort())
        session = {"access_token": token, "refresh_token": "fixture",
                   "expires_at": int(time.time()) + 3600, "user": {"id": "browser-fixture"}}
        page.add_init_script(f"localStorage.setItem('sb-127-auth-token', JSON.stringify({json.dumps(session)}))")
        page.goto("http://127.0.0.1:4185/adaptive-tournament-admin")
        expect(page.get_by_role("heading", name="مدیریت تطبیقی مسابقات")).to_be_visible()
        if token == "fixture-user":
            expect(page.get_by_text("مسابقه‌ای برای مدیریت در دسترس نیست.")).to_be_visible()
        else:
            if token == "fixture-owner":
                expect(page.get_by_text("تعریف مسابقه و قوانین")).to_be_visible()
                page.get_by_label("انتخاب مسابقه").select_option("00000000-0000-0000-0000-000000000001")
            expect(page.get_by_role("heading", name="گروهی نمونه")).to_be_visible()
            expect(page.get_by_label("آمار ثبت‌نام")).to_be_visible()
            if token == "fixture-owner":
                page.get_by_role("button", name="ثبت‌نام و ذخیره").click()
                expect(page.locator(".p05-roster-id bdi").first).to_be_visible()
            else:
                expect(page.get_by_role("button", name="ذخیره ظرفیت")).to_have_count(0)
            page.get_by_role("button", name="مرحلهٔ گروهی", exact=True).click()
            if token == "fixture-owner":
                page.get_by_role("button", name="قرعه و برنامهٔ گروهی").click()
                expect(page.locator(".p05-group")).to_have_count(8)
                page.get_by_role("button", name="حذفی، فینال و رده‌بندی").click()
                expect(page.get_by_role("button", name="قرعهٔ رسمی حذفی")).to_be_disabled()
                page.get_by_text("تعریف مسابقه و قوانین").click()
                page.get_by_label("عنوان", exact=True).fill("تیم مرورگر")
                page.get_by_label("سری رسمی").select_option("00000000-0000-0000-0000-000000000012")
                page.get_by_label("شرکت‌کننده").select_option("teams")
                page.get_by_label("ظرفیت تیم").fill("16")
                page.get_by_label("جایزهٔ مقام سوم").select_option("none")
                page.get_by_role("button", name="ساخت پیش‌نویس").click()
                expect(page.get_by_role("heading", name="تیم مرورگر")).to_be_visible()
                expect(page.get_by_text("بازی مشترک تیم‌ها", exact=False)).to_be_visible()
            else:
                expect(page.locator(".p05-group")).to_have_count(8)
                expect(page.get_by_text("تعریف مسابقه و قوانین")).to_have_count(0)
                expect(page.get_by_role("button", name="ثبت‌نام و ذخیره")).to_have_count(0)
            assert page.evaluate("document.documentElement.scrollWidth <= window.innerWidth")
        context.close()
        print(f"PASS Chromium {width}px {token}")
