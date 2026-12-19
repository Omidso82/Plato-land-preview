"""Run with Playwright, a loopback Vite server and JSON emitted by the SQL fixtures."""
import json
import os
import sys
from pathlib import Path
from urllib.parse import urlparse

from playwright.sync_api import expect, sync_playwright


fixtures = json.loads(Path(sys.argv[1]).read_text())
origin = "http://127.0.0.1:4179"
api = "http://127.0.0.1:54321"
cors = {
    "access-control-allow-origin": "*",
    "access-control-allow-headers": "*",
    "access-control-allow-methods": "GET,POST,OPTIONS",
}

with sync_playwright() as playwright:
    browser = playwright.chromium.launch(executable_path=os.environ.get("CHROMIUM_PATH"))
    for size in (15, 16):
        tournament_id = f"91000000-0000-4000-8000-0000000000{size}"
        url = f"{origin}/?tournament={tournament_id}"
        phase = "open"
        context = browser.new_context(
            viewport={"width": 390, "height": 844},
            is_mobile=True,
            has_touch=True,
            device_scale_factor=2,
        )
        page = context.new_page()

        def mock(route):
            request = route.request
            if request.url.startswith(origin + "/"):
                route.continue_()
                return
            if not request.url.startswith(api + "/"):
                route.abort()
                return
            path = urlparse(request.url).path
            if request.method == "OPTIONS":
                route.fulfill(status=204, headers=cors)
                return
            fixture = fixtures[f"{size}-{phase}"]
            if path == "/rest/v1/rpc/tournament_public_experience":
                assert request.post_data_json["p_tournament_id"] == tournament_id
                data = fixture
            elif request.method == "GET" and path == "/rest/v1/tournaments":
                data = [{
                    "id": tournament_id, "title": fixture["title"], "game_type": "منچ",
                    "status": fixture["status"], "registration_open": fixture["registration_available"],
                    "platform_settings": {"require_profile_screenshot": False},
                }]
            elif request.method == "GET":
                data = []
            else:
                route.abort()
                return
            route.fulfill(status=200, headers=cors, content_type="application/json", body=json.dumps(data))

        page.route("**/*", mock)
        page.goto(url)
        form = page.locator(".r09-page form")
        state = page.locator(".r09-state")
        diagram = page.locator(".r09-bracket")

        def refresh():
            with page.expect_response(lambda response: response.url.endswith("/rpc/tournament_public_experience")):
                page.evaluate('window.dispatchEvent(new Event("focus"))')
            expect(page).to_have_url(url)

        expect(state).to_have_text("ثبت‌نام باز")
        expect(form).to_be_visible()
        phase = "closed"
        refresh()
        expect(state).to_have_text("ثبت‌نام بسته است")
        expect(form).to_have_count(0)
        expect(diagram).to_have_count(0)

        phase = "draw"
        refresh()
        expect(state).to_have_text("قرعه انجام شده")
        expect(form).to_have_count(0)
        expect(diagram.locator("[data-match]")).to_have_count(size)
        expect(diagram.get_by_text("BYE", exact=True)).to_have_count(1 if size == 15 else 0)
        expect(diagram.get_by_role("heading", name="مقدماتی", exact=True)).to_have_count(1 if size == 15 else 0)
        expect(diagram.locator('path[data-outcome="loser"]')).to_have_count(2)
        assert diagram.locator('path[data-outcome="winner"]').count() > 0
        scroll = diagram.locator(".r09-scroll")
        assert scroll.evaluate("(el) => el.scrollWidth > el.clientWidth")
        assert page.evaluate("document.documentElement.scrollWidth <= window.innerWidth")
        assert scroll.evaluate("(el) => { el.scrollLeft = -240; return el.scrollLeft; }") < 0
        diagram.get_by_role("button", name="بزرگ‌نمایی", exact=True).click()
        expect(diagram.locator("output")).to_contain_text("۱۲۵")

        phase = "hidden"
        refresh()
        expect(diagram).to_have_count(0)
        expect(form).to_have_count(0)
        phase = "reset"
        refresh()
        expect(state).to_have_text("ثبت‌نام باز")
        expect(form).to_be_visible()

        phase = "live"
        refresh()
        expect(state).to_have_text("در حال برگزاری")
        expect(diagram.locator("[data-winner]").first).to_be_visible()
        expect(diagram.get_by_text("۰", exact=True).first).to_be_visible()
        phase = "finished"
        page.reload()
        expect(state).to_have_text("پایان‌یافته")
        expect(diagram).to_be_visible()
        expect(page).to_have_url(url)
        context.close()
        print(f"PASS mobile Chromium: {size} players")
