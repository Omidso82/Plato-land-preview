"""Browser acceptance for P06 on the isolated PostgreSQL and Auth fixture."""
import json
import os
import time

from playwright.sync_api import expect, sync_playwright


origin = "http://127.0.0.1:4185"
with sync_playwright() as playwright:
    browser = playwright.chromium.launch(executable_path=os.environ.get("CHROMIUM_PATH"))
    for width in (1280, 390):
        context = browser.new_context(viewport={"width": width, "height": 844}, is_mobile=width == 390, has_touch=width == 390)
        page = context.new_page()
        page.route("**/*", lambda route: route.continue_()
                   if route.request.url.startswith((origin+"/", "http://127.0.0.1:54321/")) else route.abort())
        page.goto(origin+"/tournament-publication")
        expect(page.get_by_role("link",name="انفرادی مصنوعی")).to_be_visible()
        page.get_by_role("link",name="انفرادی مصنوعی").click()
        expect(page.get_by_role("heading",name="نمودار حذفی")).to_be_visible()
        assert page.evaluate("document.documentElement.scrollWidth <= window.innerWidth")
        page.goto(origin+"/tournament-publication")
        page.get_by_role("button",name="بایگانی").click()
        team_link=page.get_by_role("link",name="تیم‌های مصنوعی")
        expect(team_link).to_be_visible()
        team_url=team_link.get_attribute("href")
        team_id=team_url.split("=",1)[1]
        team_link.click()
        expect(page.get_by_role("heading",name="تیم‌های مصنوعی")).to_be_visible()
        expect(page.locator(".p06-roster > li")).to_have_count(16)
        expect(page.locator(".p06-roster > li > ul > li")).to_have_count(32)
        expect(page.get_by_text("صعودکنندگان رسمی",exact=False)).to_have_count(4)
        expect(page.get_by_text("رده‌بندی",exact=False).first).to_be_visible()
        page.get_by_text("نتایج اعضای تیم",exact=True).first.click()
        expect(page.locator(".p06-matches details[open] li")).to_have_count(4)
        assert page.locator("main.p06-page").evaluate("(el) => getComputedStyle(el).direction") == "rtl"
        assert page.evaluate("document.documentElement.scrollWidth <= window.innerWidth")
        session={"access_token":"fixture-owner","refresh_token":"fixture","expires_at":int(time.time())+3600,"user":{"id":"fixture-owner"}}
        page.add_init_script(f"localStorage.setItem('sb-127-auth-token',JSON.stringify({json.dumps(session)}))")
        page.goto(origin+"/tournament-announcements")
        expect(page.get_by_role("combobox",name="انتخاب مسابقه")).to_be_visible(timeout=7000)
        page.get_by_role("combobox",name="انتخاب مسابقه").select_option(team_id)
        page.get_by_label("قالب").select_option("results")
        page.get_by_role("button",name="دریافت پیش‌نمایش").click()
        expect(page.locator("pre")).to_contain_text("تیم‌های مصنوعی")
        expect(page.locator("pre")).to_contain_text("\u20660\u2069")
        expect(page.get_by_role("button",name="ارسال این بخش")).to_have_count(0)
        context.close()
        print(f"PASS Chromium {width}px individual, team archive, RTL, owner preview")
