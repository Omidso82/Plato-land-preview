"""R26 synthetic browser acceptance. Run against local Vite with a synthetic Supabase URL.
Never forwards network requests off localhost; no live credentials or records used."""
import base64, json, os, time
from pathlib import Path
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright
ROOT=os.environ.get('R26_LOCAL_URL','http://127.0.0.1:4177')
assert urlparse(ROOT).hostname=='127.0.0.1'
OUT=Path(os.environ.get('R26_EVIDENCE','evidence'));OUT.mkdir(parents=True,exist_ok=True)
IDS=['tournaments','players','rewards','prize-center','predictions','telegram','games','news','content','users','pages','analytics','tools','health','audit']
UID='00000000-0000-4000-8000-000000000001'
USER={'id':UID,'aud':'authenticated','role':'authenticated','email':'r26-fixture@example.invalid','email_confirmed_at':'2026-01-01T00:00:00Z','created_at':'2026-01-01T00:00:00Z','app_metadata':{},'user_metadata':{}}
def enc(x):return base64.urlsafe_b64encode(json.dumps(x).encode()).decode().rstrip('=')
token=enc({'alg':'HS256','typ':'JWT'})+'.'+enc({'sub':UID,'role':'authenticated','exp':int(time.time())+3600})+'.synthetic'
SESSION={'access_token':token,'refresh_token':'synthetic-local-only','token_type':'bearer','expires_at':int(time.time())+3600,'expires_in':3600,'user':USER}
PROFILE={'display_name':'مالک آزمایشی R26','plato_id':'R26FIXTURE','avatar_url':None}
EVENT={'id':'00000000-0000-4000-8000-000000000002','title':'Legacy fixture','game_type':'تخته‌نرد','series_name':'آزمایشی','status':'published','registration_open':False,'platform_settings':{}}
results=[]
def check(name,condition):
 assert condition,name
 results.append(name);print('PASS',name,flush=True)
def context(browser,role,viewport,exercise_edit=False):
 writes=[];calls=[];errors=[]
 c=browser.new_context(viewport=viewport,device_scale_factor=1,locale='fa-IR')
 if role:
  c.add_init_script("localStorage.setItem('sb-127-auth-token',"+json.dumps(json.dumps(SESSION))+");")
 def respond(route):
  req=route.request;u=urlparse(req.url)
  if u.hostname=='127.0.0.1' and u.port==4177 and req.method in ('GET','HEAD'):
   return route.continue_()
  calls.append((req.method,u.path))
  # Supabase uses POST for read-only Storage list and signed read URL requests.
  storage_read=u.hostname=='127.0.0.1' and u.port==54321 and u.path.startswith(('/storage/v1/object/list/','/storage/v1/object/sign/'))
  if exercise_edit and u.hostname=='127.0.0.1' and u.port==54321 and req.method=='POST' and u.path=='/rest/v1/competition_snapshots':
   writes.append((req.method,u.path));return route.fulfill(status=201,headers={'access-control-allow-origin':'*'},body='')
  if req.method in ('PATCH','PUT','DELETE') or (req.method=='POST' and '/rpc/' not in u.path and '/functions/' not in u.path and not storage_read):
   writes.append((req.method,u.path));print('BLOCKED non-read request',req.method,u.path,flush=True);return route.fulfill(status=403,body='blocked')
  headers={'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'GET,POST,HEAD,OPTIONS','content-type':'application/json','content-range':'0-0/0'}
  if req.method=='OPTIONS':return route.fulfill(status=204,headers=headers)
  if u.hostname!='127.0.0.1':return route.fulfill(status=404,headers=headers,body='{}')
  path=u.path
  if path.endswith('/auth/v1/user'):data=USER
  elif path.endswith('/rpc/current_user_role'):data=role or 'player'
  elif path.endswith('/profiles') and 'id=eq.' in u.query:data=PROFILE
  elif path.endswith('/tournaments'):data=[EVENT]
  elif exercise_edit and path.endswith('/registrations') and 'tournament_id=eq.' in u.query:data=[{'id':f'00000000-0000-4000-8000-00000000000{i}','tournament_id':EVENT['id'],'status':'approved','registration_type':'individual','is_reserve':False,'display_name':f'Fixture player {i}','plato_id':f'FIXTURE{i}'} for i in [3,4]]
  elif path.endswith('/rpc/rewards_manage_requests'):data=[{'request_id':'synthetic-1','reward_name':'Fixture reward','plato_id':'FIXTURE','status':'pending','points':100,'created_at':'2026-12-31T12:00:00Z'}]
  elif path.endswith('/rpc/rewards_challenge_owner_state'):data={'month_start':'2026-12-22','month_end':'2027-01-20','prizes':[{'id':'synthetic-wheel','name':'Fixture admin','plato_id':'FIXTURE','kind':'bronze','role':'admin','pip':1,'earned_day':'2026-12-31','delivered':False}]}
  elif path.endswith('/rpc/admin_list_site_users'):data=[]
  elif path.endswith('/rpc/plato_owner_prediction_series'):data=[]
  elif '/functions/' in path:
   data={'events':[],'owner':role=='owner','series':[],'games':[],'readOnly':True}
  elif req.method=='POST' and '/rpc/' in path:data=[]
  elif 'application/vnd.pgrst.object+json' in req.headers.get('accept',''):data=None
  else:data=[]
  return route.fulfill(status=200,headers=headers,body='' if req.method=='HEAD' else json.dumps(data))
 c.route('**/*',respond)
 p=c.new_page();p.on('pageerror',lambda e:errors.append(str(e)))
 return c,p,writes,calls,errors
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path=os.environ.get('CHROMIUM') or None,headless=True,args=['--no-sandbox'])
 c,p,writes,calls,errors=context(b,'owner',{'width':390,'height':844})
 p.goto(ROOT+'/account/?page=admin&section=overview',wait_until='domcontentloaded')
 p.locator('[data-admin-card]').first.wait_for(timeout=15000)
 check('R26-NAV-01 owner exactly 15 cards',p.locator('[data-admin-card]').count()==15)
 check('R26-MOB-01 390x844 two columns',len(p.locator('.r26-grid').first.evaluate("(e)=>getComputedStyle(e).gridTemplateColumns.split(' ')"))==2)
 check('R26-MOB-02 dashboard no horizontal overflow',p.evaluate('document.documentElement.scrollWidth <= innerWidth'))
 check('R26-MOB-03 RTL',p.locator('.r26-dashboard').evaluate("(e)=>getComputedStyle(e).direction")=='rtl')
 check('R26-LAZY-01 initial no detail modules',p.locator('[data-admin-module]').count()==0)
 p.screenshot(path=str(OUT/'R26-owner-mobile.png'),full_page=True)
 for id in IDS:
  p.locator('[data-admin-card="'+id+'"]').click()
  p.wait_for_function("(id)=>document.querySelector('[data-r26-section]')?.dataset.r26Section===id",arg=id)
  # After code-split component appears, no other previous section is still mounted.
  p.wait_for_timeout(180)
  check('R26-CARD-'+id,p.locator('[data-admin-card]').count()==0 and p.locator('[data-admin-module]').evaluate_all("(els,id)=>els.every(e=>e.dataset.adminModule===id)",id))
  if id=='prize-center':
   p.get_by_text('Fixture reward',exact=True).wait_for()
   check('PRIZE-CENTER-01 grouped synthetic request',p.get_by_text('Fixture reward',exact=True).is_visible())
   check('PRIZE-CENTER-02 synthetic wheel',p.get_by_text('Fixture admin',exact=False).is_visible())
  if id=='tournaments':
   check('R26-LEGACY-01 adaptive link',p.locator('a[href="/adaptive-tournament-admin"]').count()==1)
   p.get_by_role('button',name='مدیریت مسابقات قبلی و جاری').click()
   check('R26-LEGACY-02 legacy management visible',p.get_by_text('مسابقات تعریف‌شده',exact=True).is_visible())
   p.screenshot(path=str(OUT/'R26-tournaments-mobile.png'),full_page=True)
  p.get_by_role('button',name='بازگشت به داشبورد',exact=True).click()
  p.locator('[data-admin-card]').first.wait_for()
  check('R26-BACK-'+id,p.locator('[data-admin-card]').count()==15 and p.locator('[data-admin-module]').count()==0)
 check('R26-AUTH-01 reused session',p.locator('.r26-owner').inner_text().find('مالک آزمایشی')>=0 and not any('/auth/v1/token' in path for _,path in calls))
 p.get_by_role('textbox',name='جستجوی بخش‌های مجاز مدیریت').fill('تلگرام')
 check('R26-SEARCH-01 filter',p.locator('[data-admin-card]').count()==1 and p.locator('[data-admin-card=telegram]').count()==1)
 p.get_by_role('textbox',name='جستجوی بخش‌های مجاز مدیریت').fill('')
 print('Blocked direct write attempts:',writes,flush=True)
 check('R26-NOWRITE-01 no direct database/auth write attempts',not writes)
 # RPCs are returned by the fake service, never transmitted to real endpoints.
 print('Observed synthetic RPC endpoints:',sorted(set(path for verb,path in calls if verb=='POST' and '/rpc/' in path)),flush=True)
 print('Browser errors:',errors,flush=True)
 check('R26-UI-01 no uncaught client errors',not errors)
 c.close()
 c,p,writes,calls,errors=context(b,'owner',{'width':1366,'height':900})
 p.goto(ROOT+'/account/?page=admin&section=overview');p.locator('[data-admin-card]').first.wait_for()
 check('R26-DESK-01 desktop responsive grid',len(p.locator('.r26-grid').first.evaluate("(e)=>getComputedStyle(e).gridTemplateColumns.split(' ')"))==4)
 p.screenshot(path=str(OUT/'R26-owner-desktop.png'),full_page=True);c.close()
 for role in ['tournament_admin','player',None]:
  c,p,writes,calls,errors=context(b,role,{'width':390,'height':844})
  p.goto(ROOT+'/account/?page=admin&section=rewards')
  if role=='tournament_admin':p.wait_for_function("document.querySelector('[data-r26-section]')?.dataset.r26Section==='requests'")
  else:p.get_by_text('دسترسی مدیریت تأیید نشد',exact=True).wait_for()
  check('R26-DENY-'+str(role),p.locator('[data-admin-card]').count()==0 and p.locator('[data-admin-module=rewards]').count()==0)
  p.goto(ROOT+'/account/?page=admin&section=prize-center')
  if role=='tournament_admin':p.wait_for_function("document.querySelector('[data-r26-section]')?.dataset.r26Section==='requests'")
  else:p.get_by_text('دسترسی مدیریت تأیید نشد',exact=True).wait_for()
  check('PRIZE-CENTER-DENY-'+str(role),p.locator('[data-admin-module=prize-center]').count()==0)
  p.goto(ROOT+'/account/?page=admin-users')
  p.get_by_text('دسترسی مدیریت تأیید نشد',exact=True).wait_for()
  check('R26-USERS-DENY-'+str(role),not any(path.endswith('/admin_list_site_users') for _,path in calls))
  c.close()
 # Verify explicit legacy draw action is the only trigger for synthetic snapshot persistence.
 c,p,writes,calls,errors=context(b,'owner',{'width':390,'height':844},exercise_edit=True)
 p.goto(ROOT+'/account/?page=admin&section=tournaments');p.get_by_role('button',name='مدیریت مسابقات قبلی و جاری').click()
 draw=p.get_by_role('button',name='اجرای قرعه‌کشی',exact=True)
 draw.wait_for();p.wait_for_function("()=>[...document.querySelectorAll('button')].some(b=>b.textContent.includes('اجرای قرعه‌کشی')&&!b.disabled)")
 check('R26-SNAPSHOT-01 no snapshot during load',not writes)
 draw.click();p.wait_for_timeout(600)
 check('R26-SNAPSHOT-02 explicit draw only one snapshot',writes==[('POST','/rest/v1/competition_snapshots')])
 c.close()
 b.close()
(OUT/'browser-results.json').write_text(json.dumps({'passed':results,'count':len(results),'fixture':'synthetic network-isolated, no Production acceptance'},ensure_ascii=False,indent=2))
