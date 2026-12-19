"""CM77: iPhone WebKit navigation regression, using synthetic read-only responses.
No real authentication, role acceptance, or production endpoints are involved.
"""
import base64
import json
import os
import time
from pathlib import Path
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright

ROOT = os.environ.get("R26_LOCAL_URL", "http://127.0.0.1:4177")
assert ROOT == "http://127.0.0.1:4177"
OUT = Path(os.environ.get("R26_EVIDENCE", "evidence"))
OUT.mkdir(parents=True, exist_ok=True)
UID = "00000000-0000-4000-8000-000000000001"
USER = {"id": UID, "aud": "authenticated", "role": "authenticated",
        "email": "r26-fixture@example.invalid", "email_confirmed_at": "2026-01-01T00:00:00Z",
        "created_at": "2026-01-01T00:00:00Z", "app_metadata": {}, "user_metadata": {}}
def encode(value):
    return base64.urlsafe_b64encode(json.dumps(value).encode()).decode().rstrip("=")
expires = int(time.time()) + 3600
SESSION = {"access_token": encode({"alg": "HS256", "typ": "JWT"}) + "." +
           encode({"sub": UID, "role": "authenticated", "exp": expires}) + ".synthetic",
           "refresh_token": "synthetic-local-only", "token_type": "bearer",
           "expires_at": expires, "expires_in": 3600, "user": USER}
PROFILE = {"display_name": "مالک آزمایشی R26", "plato_id": "R26FIXTURE", "avatar_url": None}
ADMIN = ROOT + "/account/?page=admin&section=tournaments"
ENGINE = ROOT + "/adaptive-tournament-admin"
LEGACY = ROOT + "/?page=admin&section=tournaments"
passed, errors, writes = [], [], []

def check(label, condition):
    assert condition, label
    passed.append(label)
    print("PASS", label, flush=True)

def respond(route):
    req = route.request
    u = urlparse(req.url)
    headers = {"access-control-allow-origin": "*", "access-control-allow-headers": req.headers.get("access-control-request-headers", "*"),
               "access-control-allow-methods": "GET,POST,HEAD,OPTIONS",
               "content-type": "application/json", "content-range": "0-0/0"}
    if req.method == "OPTIONS":
        return route.fulfill(status=204, headers=headers)
    if req.method not in ("GET", "HEAD") and not (req.method == "POST" and u.hostname == "127.0.0.1" and u.port == 54321 and
        ("/rpc/" in u.path or u.path.startswith(("/storage/v1/object/list/", "/storage/v1/object/sign/")))):
        writes.append((req.method, u.path))
        return route.fulfill(status=403, headers=headers, body="{}")
    if u.hostname != "127.0.0.1":
        return route.fulfill(status=404, headers=headers, body="{}")
    if u.port == 4177 and u.path.startswith("/api/"):
        data = {"events": [], "owner": True, "series": [], "games": [], "readOnly": True}
    elif u.port == 4177:
        return route.continue_()
    elif u.port != 54321:
        return route.fulfill(status=404, headers=headers, body="{}")
    elif u.path.endswith("/auth/v1/user"):
        data = USER
    elif u.path.endswith("/rpc/current_user_role"):
        data = "owner"
    elif u.path.endswith("/profiles") and "id=eq." in u.query:
        data = PROFILE
    elif "application/vnd.pgrst.object+json" in req.headers.get("accept", ""):
        data = None
    else:
        data = []
    return route.fulfill(status=200, headers=headers, body="" if req.method == "HEAD" else json.dumps(data))

with sync_playwright() as pw:
    browser = pw.webkit.launch(headless=True)
    context = browser.new_context(**pw.devices["iPhone 13"], locale="fa-IR")
    context.add_init_script("localStorage.setItem('sb-127-auth-token'," + json.dumps(json.dumps(SESSION)) + ");")
    context.route("**/*", respond)
    page = context.new_page()
    def record_error(error):
        entry = {"path": urlparse(page.url).path, "message": str(error), "stack": getattr(error, "stack", None)}
        errors.append(entry)
        print("CM77 browser pageerror:", json.dumps(entry, ensure_ascii=False), flush=True)
    page.on("pageerror", record_error)
    section = page.locator('[data-r26-section="tournaments"]')
    engine_link = page.locator('a[href="/adaptive-tournament-admin"]')
    back = page.get_by_role("link", name="بازگشت به مدیریت مسابقات", exact=True)
    engine_read_only = page.get_by_text("هویت مالک تأیید شد. این مرحله فقط خواندنی است", exact=False)

    def verify_admin():
        section.wait_for(timeout=20000)
        engine_link.wait_for()
        assert page.url == ADMIN, page.url
        assert page.get_by_role("button", name="بازگشت به داشبورد", exact=True).is_visible()

    def verify_engine():
        page.locator(".p05-admin").wait_for(timeout=20000)
        engine_read_only.wait_for()
        back.wait_for()
        assert page.url == ENGINE, page.url

    page.goto(ADMIN, wait_until="domcontentloaded")
    verify_admin()
    check("CM77-01 iPhone WebKit owner fixture opens management", page.evaluate("innerWidth") == 390)
    engine_link.click()
    verify_engine()
    origin = page.evaluate("performance.timeOrigin")
    page.screenshot(path=str(OUT / "CM77-engine-iphone.png"))
    back.click()
    verify_admin()
    check("CM77-02 engine return canonical and same document", page.evaluate("performance.timeOrigin") == origin)
    page.screenshot(path=str(OUT / "CM77-return-iphone.png"))
    page.go_back()
    verify_engine()
    page.go_forward()
    verify_admin()
    check("CM77-03 browser Back and Forward retain routes", page.evaluate("performance.timeOrigin") == origin)
    engine_link.click()
    verify_engine()
    # Reproduce the legacy root query on the same document, as in the actual incident.
    page.evaluate("url => {history.pushState(null, '', url); dispatchEvent(new PopStateEvent('popstate'));}", LEGACY)
    verify_admin()
    check("CM77-04 legacy internal return canonicalized", True)
    # The bookmark is a separate document-navigation case. Let the previous
    # read-only fixture requests settle before leaving their document; WebKit
    # reports cancelled intercepted cross-origin fetches as CORS page errors.
    # Do not suppress/filter any pageerror, including after bookmark loading.
    page.wait_for_load_state("networkidle", timeout=20000)
    page.goto(LEGACY, wait_until="domcontentloaded")
    verify_admin()
    page.wait_for_load_state("networkidle", timeout=20000)
    check("CM77-05 legacy bookmarked query canonicalized", True)
    (OUT / "CM77-page-errors.json").write_text(json.dumps(errors, ensure_ascii=False, indent=2))
    check("CM77-06 no uncaught client errors", not errors)
    check("CM77-07 no direct write requests", not writes)
    context.close()
    browser.close()
(OUT / "CM77-webkit-return.json").write_text(json.dumps({
    "checks": passed, "count": len(passed), "engine": "WebKit", "device": "iPhone 13",
    "fixture": "synthetic browser navigation only; not signed JWT role acceptance",
}, ensure_ascii=False, indent=2))
