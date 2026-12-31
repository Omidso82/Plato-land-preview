"""CM160 consistent mobile navigation and spacing, isolated Auth/Profile/RPC fixtures; never contacts production."""
import base64,json,time
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright
base='http://127.0.0.1:4173'
uid='00000000-0000-4000-8000-000000000004'
user={'id':uid,'aud':'authenticated','role':'authenticated','app_metadata':{},'user_metadata':{'display_name':'Fixture Admin','plato_id':'TEST_1'},'created_at':'2026-01-01T00:00:00Z'}
def seg(v):return base64.urlsafe_b64encode(json.dumps(v).encode()).decode().rstrip('=')
token='.'.join([seg({'alg':'HS256'}),seg({'sub':uid,'exp':int(time.time())+3600}),'fixture'])
session={'access_token':token,'refresh_token':'fixture','expires_at':int(time.time())+3600,'expires_in':3600,'token_type':'bearer','user':user}

def verify(browser, width, mode):
 context=browser.new_context(viewport={'width':width,'height':844})
 writes=[]
 def route(r):
  u=urlparse(r.request.url)
  if u.hostname=='fixture.invalid':
   headers={'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'GET,POST,OPTIONS'}
   if r.request.method=='OPTIONS':r.fulfill(status=200,headers=headers,body='');return
   if r.request.method in ('PATCH','PUT','DELETE') or (r.request.method=='POST' and '/rpc/' not in u.path):writes.append(u.path)
   if u.path=='/auth/v1/user':result=user
   elif u.path=='/rest/v1/profiles':result=[{'id':uid,'display_name':'Fixture Admin','plato_id':'TEST_1','avatar_url':None}]
   elif u.path=='/rest/v1/rpc/current_user_role':result={'owner':'owner','manager':'tournament_admin','player':'player'}.get(mode)
   # The homepage now mounts AdminChallengePlayer. Its JSON RPCs return objects,
   # never the generic empty array used for unrelated list endpoints.
   elif u.path=='/rest/v1/rpc/rewards_challenge_public':result={'enabled':True,'day':'2026-12-29','slots':[1,2]}
   elif u.path=='/rest/v1/rpc/rewards_challenge_state':result={'enabled':True,'day':'2026-12-29','is_admin':mode=='owner','slots':[1,2],'available':10,'today_match':None,'member_matches':[],'admin_matches':[],'streaks':[],'prizes':[]}
   elif u.path=='/rest/v1/rpc/rewards_challenge_results_access':result=False
   else:result=[]
   r.fulfill(json=result,headers=headers);return
  if u.hostname=='127.0.0.1':r.continue_()
  else:r.abort()
 context.route('**/*',route)
 if mode!='guest':context.add_init_script("localStorage.setItem('sb-fixture-auth-token',"+json.dumps(json.dumps(session))+");")
 page=context.new_page()
 page_errors=[]
 page.on('pageerror',lambda error:page_errors.append(str(error)))
 permitted=mode in ('owner','manager')
 def box(l):return l.bounding_box()
 def check(path,internal=False):
  page.goto(base+path,wait_until='domcontentloaded')
  header=page.locator('.site-header' if internal else '.public-site-header').first
  menu=header.get_by_role('button',name='منو',exact=True)
  menu.wait_for(timeout=20000)
  brand=header.locator('.brand' if internal else '.public-site-header__brand')
  brand.wait_for()
  if mode!='guest':
   bell=header.get_by_role('button',name='اعلان‌ها')
   bell.wait_for(timeout=20000)
   account=header.locator('.mobile-header-account' if internal else '.public-site-header__control[aria-label="حساب کاربری"]')
   account.wait_for(timeout=20000)
   assert box(brand)['x']+box(brand)['width']<=box(bell)['x']+1,(path,'brand overlaps bell')
   assert box(bell)['x']<box(account)['x']<box(menu)['x'],(path,'control order')
  b,m=box(brand),box(menu)
  assert b['x']>=-1 and m['x']+m['width']<=width+1,(path,'header clipping',b,m)
  assert b['x']<width/2<m['x'],(path,'header orientation',b,m)
  assert b['x']+b['width']<=m['x']+1,(path,'header overlap')
  menu.click()
  assert menu.get_attribute('aria-expanded')=='true'
  admin=header.get_by_text('پنل مدیریت',exact=True)
  if permitted:admin.wait_for(timeout=10000)
  else:
   page.wait_for_timeout(500)
   assert admin.count()==0,(mode,path,'unexpected management entry')
  menu.click()
  assert menu.get_attribute('aria-expanded')=='false'
  print('PASS mobile header',browser.browser_type.name,width,mode,path)
 if mode=='owner':
  for path in ['/','/#temporary-competition-entry','/?page=news','/?page=guide','/?page=about','/account/?page=profile','/account/?page=rewards'] if width==390 else ['/account/?page=profile']:
   check(path)
   if 'page=profile' in path:
    back=page.locator('.account-profile-page>.public-back-link')
    heading=page.locator('.account-profile-page>.page-heading h1')
    heading.wait_for(timeout=15000)
    assert box(heading)['y']-(box(back)['y']+box(back)['height'])>=16,(width,'profile title gap')
    print('PASS profile back/title gap',browser.browser_type.name,width)
  for section in ['overview','rewards','tournaments','telegram','predictions','users'] if width==390 else ['rewards']:
   check('/account/?page=admin&section='+section,True)
   if section=='rewards':
    main=page.locator('.ra-hero-main')
    actions=page.locator('.ra-hero-actions')
    title=main.locator('h2')
    title.wait_for(timeout=15000)
    assert box(actions)['y']>=box(main)['y']+box(main)['height']+8,(width,'club actions overlap title')
    lh=float(title.evaluate('(e)=>parseFloat(getComputedStyle(e).lineHeight)'))
    assert box(title)['height']<=lh*(2.1 if width==320 else 1.1),(width,'club title too narrow',box(title),lh)
    print('PASS club heading and actions',browser.browser_type.name,width)
 elif mode=='manager':
  check('/account/?page=admin&section=requests',True)
  check('/account/?page=profile')
 else:check('/')
 assert not writes,writes
 assert not page_errors,page_errors
 context.close()
with sync_playwright() as p:
 for engine in (p.chromium,p.webkit):
  browser=engine.launch()
  for width in (320,390,430):verify(browser,width,'owner')
  for mode in ('manager','player','guest'):verify(browser,390,mode)
  browser.close()

# Diagnostic baseline run only; no behavioral or assertion change.
