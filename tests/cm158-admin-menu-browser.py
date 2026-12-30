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
paths=['/','/#temporary-competition-entry','/?page=news','/?page=guide','/?page=about']
def verify(browser,mode):
 context=browser.new_context(viewport={'width':390,'height':844})
 seen=[]
 def route(r):
  u=urlparse(r.request.url)
  if u.hostname=='fixture.invalid':
   headers={'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'GET,POST,OPTIONS'}
   if r.request.method=='OPTIONS':r.fulfill(status=200,headers=headers,body='');return
   if u.path=='/auth/v1/user':result=user
   elif u.path=='/rest/v1/profiles':result=[{'id':uid,'display_name':'Fixture Admin','plato_id':'TEST_1','avatar_url':None}]
   elif u.path=='/rest/v1/rpc/current_user_role':
    seen.append(mode)
    if mode=='error':r.fulfill(status=503,json={'message':'fixture role unavailable'},headers=headers);return
    result={'owner':'owner','manager':'tournament_admin','player':'player'}.get(mode)
   # Challenge was added after the original CM158 fixture; its RPCs return JSON objects, not row arrays.
   elif u.path=='/rest/v1/rpc/rewards_challenge_public':result={'enabled':False,'day':'2026-12-30','slots':[]}
   elif u.path=='/rest/v1/rpc/rewards_challenge_state':result={'enabled':False,'day':'2026-12-30','is_admin':False,'slots':[],'available':0,'today_match':None,'member_matches':[],'admin_matches':[],'streaks':[],'prizes':[]}
   elif u.path=='/rest/v1/rpc/rewards_challenge_results_access':result=False
   else:result=[]
   r.fulfill(json=result,headers=headers);return
  if u.hostname=='127.0.0.1':r.continue_()
  else:r.abort()
 context.route('**/*',route)
 if mode!='guest':context.add_init_script("if(location.origin==="+json.dumps(base)+"){localStorage.setItem('sb-fixture-auth-token',"+json.dumps(json.dumps(session))+");}")
 page=context.new_page()
 page.on('pageerror', lambda e: print('Fixture page error:',str(e)[:250],flush=True))
 permitted=mode in ('owner','manager')
 for path in paths+(['/account/'] if mode!='guest' else []):
  print('START',browser.browser_type.name,mode,path,flush=True)
  page.goto('about:blank')
  seen.clear()
  page.goto(base+path,wait_until='domcontentloaded')
  header=page.locator('.public-site-header').first
  header.get_by_role('button',name='منو').wait_for(timeout=20000)
  header.get_by_role('button',name='منو').click()
  link=header.get_by_role('link',name='پنل مدیریت',exact=True)
  if mode!='guest':
   deadline=time.monotonic()+15
   while not seen and time.monotonic()<deadline:page.wait_for_timeout(100)
   assert seen,(mode,path,'role RPC not called')
  if permitted:
   link.wait_for(timeout=10000)
   assert link.get_attribute('href')=='/account/?page=admin'
   if path=='/':
    link.click()
    page.wait_for_url('**/account/?page=admin**',timeout=15000)
    assert 'page=admin' in page.url
  else:
   page.wait_for_timeout(700)
   assert link.count()==0,(mode,path,'unexpected management link')
  print('PASS',browser.browser_type.name,mode,path,flush=True)
 context.close()
with sync_playwright() as p:
 for engine in (p.chromium,p.webkit):
  browser=engine.launch()
  for mode in ('owner','manager','player','error','guest'):verify(browser,mode)
  browser.close()
