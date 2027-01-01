"""CM158 real public pages, isolated Auth/Profile/RPC fixtures; never contacts production."""
import base64,json,time
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright
base='http://127.0.0.1:4173'
uid='00000000-0000-4000-8000-000000000004'
user={'id':uid,'aud':'authenticated','role':'authenticated','app_metadata':{},'user_metadata':{'display_name':'Fixture Admin','plato_id':'TEST_1'},'created_at':'2026-01-01T00:00:00Z'}
def seg(v):return base64.urlsafe_b64encode(json.dumps(v).encode()).decode().rstrip('=')
token='.'.join([seg({'alg':'HS256'}),seg({'sub':uid,'exp':int(time.time())+3600}),'fixture'])
session={'access_token':token,'refresh_token':'fixture','expires_at':int(time.time())+3600,'expires_in':3600,'token_type':'bearer','user':user}

def verify(browser):
 context=browser.new_context(viewport={'width':390,'height':844})
 writes=[]
 def route(r):
  u=urlparse(r.request.url)
  if u.hostname=='fixture.invalid':
   headers={'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'GET,POST,OPTIONS'}
   if r.request.method=='OPTIONS':r.fulfill(status=200,headers=headers,body='');return
   if r.request.method in ('PATCH','PUT','DELETE') or (r.request.method=='POST' and '/rpc/' not in u.path):writes.append(u.path)
   if u.path=='/auth/v1/user':result=user
   elif u.path=='/rest/v1/profiles':result=[{'id':uid,'display_name':'Fixture Admin','plato_id':'TEST_1','avatar_url':None}]
   elif u.path=='/rest/v1/rpc/current_user_role':result='owner'
   elif u.path=='/rest/v1/rpc/rewards_manage_requests':result=[{'request_id':'fixture-prize-1','reward_name':'Fixture reward','plato_id':'TEST_1','status':'pending','points':100,'created_at':'2026-12-31T12:00:00Z'},{'request_id':'fixture-prize-2','reward_name':'Fixture completed','plato_id':'TEST_2','status':'delivered','points':100,'created_at':'2026-12-30T12:00:00Z'}]
   elif u.path=='/rest/v1/rpc/rewards_challenge_owner_state':result={'month_start':'2026-12-22','month_end':'2027-01-20','prizes':[{'id':'fixture-wheel-1','name':'Fixture wheel','plato_id':'TEST_3','kind':'bronze','role':'admin','pip':1,'earned_day':'2026-12-31','delivered':False}]}
   elif u.path=='/rest/v1/rpc/rewards_pip_owner_state':result={'pending_count':0,'available':0,'reserved':0,'spent':0,'earned':0,'credits':[],'requests':[]}
   elif u.path=='/rest/v1/rpc/rewards_manager_capabilities':result=[{'permission_key':'requests.review'},{'permission_key':'requests.deliver'}]
   else:result=[]
   r.fulfill(json=result,headers=headers);return
  if u.hostname=='127.0.0.1':r.continue_()
  else:r.abort()
 context.route('**/*',route)
 context.add_init_script("localStorage.setItem('sb-fixture-auth-token',"+json.dumps(json.dumps(session))+");")
 page=context.new_page()
 def visit(section):
  page.goto(base+'/account/?page=admin&section='+section,wait_until='domcontentloaded')
  root=page.locator('[data-r26-section="'+section+'"]')
  root.wait_for(timeout=20000)
  root.get_by_role('button',name='بازگشت به داشبورد',exact=True).wait_for(timeout=20000) if section!='overview' else root.get_by_role('heading',name='داشبورد مدیریت').wait_for(timeout=20000)
  return root
 root=visit('tournaments')
 archive=root.get_by_role('button',name='آرشیو و ابزارهای قدیمی',exact=True)
 archive.wait_for()
 assert archive.get_attribute('aria-expanded')=='false'
 assert root.get_by_role('link',name='ورود به مدیریت مسابقات جدید و جاری').is_visible()
 assert not root.locator('[data-r26-legacy-category=competitions]').count()
 archive.click()
 assert archive.get_attribute('aria-expanded')=='true'
 root.get_by_role('button',name='سری چهارم تخته‌نرد').wait_for(timeout=15000)
 assert root.get_by_role('button',name='ثبت‌نام و بازیکنان',exact=True).is_visible()
 assert root.get_by_role('heading',name='فرم قدیمی ساخت مسابقه').is_visible()
 archive.click()
 assert not root.get_by_role('button',name='سری چهارم تخته‌نرد').is_visible()
 assert not root.get_by_role('heading',name='فرم قدیمی ساخت مسابقه').is_visible()
 print('PASS archive toggle and legacy retention',browser.browser_type.name)
 root=visit('overview')
 assert root.locator('[data-admin-card]').count()==15
 root.locator('[data-admin-card=prize-center]').get_by_text('۲ در انتظار رسیدگی',exact=True).wait_for(timeout=15000)
 print('PASS 15 owner cards and live prize count',browser.browser_type.name)
 for section in ['tournaments','players','rewards','prize-center','predictions','telegram','games','news','content','users','pages','analytics','tools','health','audit','requests','schedule','results','managers','exports','bulk','workspace','help','maintenance']:
  root=visit(section)
  assert root.locator('.admin-detail-toolbar').is_visible(),section
  assert root.evaluate('(e)=>e.getBoundingClientRect().right<=innerWidth+2'),section
  assert 'ورود و نقش کاربر از Supabase' not in root.inner_text(),section
  if section=='prize-center':
   root.get_by_text('Fixture reward',exact=True).wait_for(timeout=15000)
   root.get_by_text('Fixture wheel',exact=False).wait_for(timeout=15000)
   assert not root.get_by_text('Fixture completed',exact=True).is_visible()
   root.get_by_role('button',name='تحویل‌شده ۱ ◂',exact=True).click()
   assert root.get_by_text('Fixture completed',exact=True).is_visible()
   print('PASS prize center separates new, outstanding wheel and delivered requests',browser.browser_type.name)
  title={'predictions':'پیش‌بینی‌های قدیمی','content':'رسانه و پوستر مسابقات قبلی','players':'محرومیت‌های مسیر قبلی'}.get(section)
  if title:
   disclosure=root.get_by_role('button',name=title,exact=True)
   assert disclosure.get_attribute('aria-expanded')=='false'
   disclosure.click()
   assert disclosure.get_attribute('aria-expanded')=='true'
   disclosure.click()
   assert disclosure.get_attribute('aria-expanded')=='false'
  print('PASS owner section',browser.browser_type.name,section)
 assert not writes,writes
 context.close()
with sync_playwright() as p:
 for engine in (p.chromium,p.webkit):
  browser=engine.launch()
  verify(browser)
  browser.close()
