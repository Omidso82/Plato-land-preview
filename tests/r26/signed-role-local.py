"""Real GoTrue-issued signed JWT + PostgREST authorization, existing local CI fixture only.
All users and rows are the existing disposable R02 fixture, never Production.
No credential, token, personal data or session state is written to evidence.
"""
import json, os, urllib.request, urllib.error
from pathlib import Path
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright

API=os.environ["R26_AUTH_URL"].rstrip("/")
ROOT="http://127.0.0.1:4177"
assert API=="http://127.0.0.1:54321", "Refuse non-local auth endpoint"
ANON=os.environ["R26_AUTH_ANON"]
SERVICE=os.environ["R26_AUTH_SERVICE"]
fixture=json.loads(Path(os.environ["R02_FIXTURE_PATH"]).read_text())
OUT=Path("evidence");OUT.mkdir(exist_ok=True)
passed=[]
def check(name,condition):
    assert condition,name
    passed.append(name);print("PASS",name,flush=True)
def req(path,token=None,method="GET",body=None,service=False):
    key=SERVICE if service else ANON
    headers={"apikey":key,"Authorization":"Bearer "+(token or key),"Content-Type":"application/json","Prefer":"return=representation"}
    data=json.dumps(body).encode() if body is not None else None
    r=urllib.request.Request(API+path,method=method,headers=headers,data=data)
    try:
        with urllib.request.urlopen(r,timeout=15) as result:
            raw=result.read();return result.status,json.loads(raw) if raw else None
    except urllib.error.HTTPError as error:
        return error.code,None
def seed(path,method,body):
    code,_=req("/rest/v1/"+path,method=method,body=body,service=True)
    assert 200<=code<300, f"Disposable seed {path.split('?')[0]} failed: {code}"
def sign(prefix):
    code,session=req("/auth/v1/token?grant_type=password",method="POST",
        body={"email":fixture[prefix+"Email"],"password":fixture[prefix+"Password"]})
    assert code==200 and isinstance(session,dict), f"Actual local Auth sign-in failed: {prefix} {code}"
    token=session["access_token"]
    assert token.count(".")==2 and len(token.split(".")[2])>12
    status,user=req("/auth/v1/user",token)
    check("JWT-ISSUED-"+prefix,status==200 and user["id"]==session["user"]["id"])
    return session
def rpc(session,fn):
    return req("/rest/v1/rpc/"+fn,session["access_token"],"POST",{})
def reads(session,table,select="*"):
    return req("/rest/v1/"+table+"?select="+select,session["access_token"])

# Assign the existing second ordinary fixture identity to one local tournament.
seed("tournament_manager_access","POST",{"tournament_id":fixture["manch"],"user_id":fixture["rejectId"],"permissions_configured":True})
# Pre-existing pending scanner fixture avoids automatic request creation by UI.
seed("plato_id_scanner_access","POST",{"user_id":fixture["playerId"],"email":fixture["playerEmail"],"status":"pending"})
seed("plato_id_scanner_uploads","POST",[
 {"operator_id":fixture["playerId"],"storage_path":"synthetic/own","file_name":"own.png"},
 {"operator_id":fixture["rejectId"],"storage_path":"synthetic/other","file_name":"other.png"}
])
owner,delegate,player=[sign(x) for x in ("owner","reject","player")]
for name,session,expected in [("owner",owner,"owner"),("delegate",delegate,"tournament_admin"),("player",player,None)]:
    status,role=rpc(session,"current_user_role")
    check("JWT-ROLE-"+name,status==200 and role==expected)
    code,_=rpc(session,"admin_list_site_users")
    check("JWT-OWNER-RPC-"+name,code==200 if name=="owner" else code in (401,403))
for name,session,count in [("owner",owner,2),("delegate",delegate,0),("player-pending",player,0)]:
    code,rows=reads(session,"plato_id_scanner_uploads","operator_id")
    check("JWT-SCANNER-READ-"+name,code==200 and len(rows)==count)
code,rows=reads(delegate,"tournament_manager_access","tournament_id")
check("JWT-DELEGATE-SCOPE",code==200 and [row["tournament_id"] for row in rows]==[fixture["manch"]])
code,rows=reads(player,"tournament_manager_access","tournament_id")
check("JWT-PLAYER-SCOPE",code==200 and rows==[])
token=owner["access_token"];parts=token.split(".")
parts[2]=("A" if parts[2][0]!="A" else "B")+parts[2][1:]
code,_=req("/rest/v1/rpc/current_user_role",".".join(parts),"POST",{})
check("JWT-BAD-SIGNATURE-DENIED",code in (401,403))

def browser_check(browser,session,expected,scanner=False):
    c=browser.new_context(viewport={"width":390,"height":844},locale="fa-IR")
    session_json=json.dumps(json.dumps(session))
    c.add_init_script("localStorage.setItem('sb-127-auth-token',"+session_json+");")
    blocked=[];errors=[]
    def intercept(route):
        r=route.request;u=urlparse(r.url)
        if u.hostname=="127.0.0.1" and u.port in (4177,54321):
            if r.method in ("GET","HEAD","OPTIONS") or (r.method=="POST" and u.port==54321 and u.path=="/rest/v1/rpc/current_user_role"):
                return route.continue_()
            blocked.append((r.method,u.path))
        return route.abort()
    c.route("**/*",intercept)
    p=c.new_page();p.on("pageerror",lambda e:errors.append(str(e)))
    p.goto(ROOT+"/account/?page=admin&section="+("overview" if expected=="owner" else "rewards"))
    if expected=="owner":
        p.locator("[data-admin-card]").first.wait_for(timeout=20000)
        check("JWT-UI-OWNER-14",p.locator("[data-admin-card]").count()==14)
    elif expected=="delegate":
        p.wait_for_function("document.querySelector('[data-r26-section]')?.dataset.r26Section==='requests'",timeout=20000)
        check("JWT-UI-DELEGATE-RESTRICTED",p.locator("[data-admin-card]").count()==0 and p.locator("[data-admin-module=rewards]").count()==0)
    else:
        p.get_by_text("دسترسی مدیریت تأیید نشد",exact=True).wait_for(timeout=20000)
        check("JWT-UI-DENY-"+expected,p.locator("[data-admin-card]").count()==0 and p.locator("[data-admin-module=rewards]").count()==0)
    if scanner:
        p.wait_for_load_state("networkidle",timeout=20000)
        p.goto(ROOT+"/series2-slides-manager")
        p.get_by_text("دسترسی اپراتور",exact=True).wait_for(timeout=20000)
        check("JWT-UI-SCANNER-ONLY",p.locator(".scanner-home-grid").count()==1 and p.locator("[data-admin-card]").count()==0)
    p.wait_for_load_state("networkidle",timeout=20000)
    check("JWT-UI-NO-DIRECT-WRITE-"+expected,not blocked)
    check("JWT-UI-NO-ERROR-"+expected,not errors)
    c.close()
with sync_playwright() as pw:
    b=pw.chromium.launch(executable_path=os.environ.get("CHROMIUM") or None,headless=True,args=["--no-sandbox"])
    for session,role in ((owner,"owner"),(delegate,"delegate"),(player,"player")):
        browser_check(b,session,role)
    # Scope is the same existing local identity; no fourth account, no real grant.
    seed("plato_id_scanner_access?user_id=eq."+fixture["playerId"],"PATCH",{"status":"approved"})
    code,rows=reads(player,"plato_id_scanner_uploads","operator_id")
    check("JWT-SCANNER-OWN-ONLY",code==200 and rows==[{"operator_id":fixture["playerId"]}])
    check("JWT-SCANNER-NOT-ADMIN",rpc(player,"current_user_role")== (200,None))
    check("JWT-SCANNER-OWNER-RPC-DENY",rpc(player,"admin_list_site_users")[0] in (401,403))
    browser_check(b,player,"scanner",scanner=True)
    b.close()
(OUT/"r26-signed-role-results.json").write_text(json.dumps({"checks":passed,"count":len(passed),"fixture":"existing disposable R02 local identities; actual Auth-issued signed JWT and PostgREST; not Production acceptance"},indent=2))
