"""Exercise production-shaped IR callback and Supabase client in mobile browser engines.
All domain/API requests are intercepted; only static assets on local loopback are fetched.
"""
import base64, json, time, urllib.request, urllib.error
from urllib.parse import urlparse, parse_qs, urlencode
from playwright.sync_api import sync_playwright, expect
IR='https://platoland.ir'
LOCAL='http://127.0.0.1:4173'
EMAIL='recovery.fixture+qa@example.invalid'
UID='00000000-0000-4000-8000-000000000011'
NEW='Fixture-new-password-93'
USER={'id':UID,'aud':'authenticated','role':'authenticated','email':EMAIL,'email_confirmed_at':'2026-01-01T00:00:00Z','app_metadata':{},'user_metadata':{'display_name':'Fixture Player','plato_id':'QA_RECOVERY'},'created_at':'2026-01-01T00:00:00Z'}
def seg(v):return base64.urlsafe_b64encode(json.dumps(v).encode()).decode().rstrip('=')
def verify(browser):
 context=browser.new_context(viewport={'width':390,'height':844},is_mobile=True,has_touch=True)
 now=int(time.time())
 token='.'.join([seg({'alg':'HS256'}),seg({'sub':UID,'exp':now+3600,'iat':now,'aud':'authenticated'}),'fixture'])
 session={'access_token':token,'refresh_token':'fixture-refresh','expires_at':now+3600,'expires_in':3600,'token_type':'bearer','user':USER}
 state={'recovery':[],'recover_status':200,'passwords':[],'logout':0,'login':[]}
 cors={'access-control-allow-origin':IR,'access-control-allow-headers':'authorization,content-type,apikey,x-client-info,prefer,accept-profile,content-profile,x-supabase-api-version','access-control-allow-methods':'GET,POST,PUT,PATCH,OPTIONS','cache-control':'no-store'}
 def route(r):
  u=urlparse(r.request.url)
  if u.hostname=='platoland.ir':
   try:
    with urllib.request.urlopen(LOCAL+u.path+('?' + u.query if u.query else ''),timeout=10) as f:
     r.fulfill(status=f.status,body=f.read(),headers={'content-type':f.headers.get('Content-Type','application/octet-stream'),'cache-control':'no-store'})
   except urllib.error.HTTPError as e:r.fulfill(status=e.code,body=e.read())
   return
  if u.hostname!='fixture.invalid':r.abort();return
  method=r.request.method
  if method=='OPTIONS':r.fulfill(status=204,headers=cors);return
  if u.path=='/auth/v1/recover':
   assert method=='POST'
   state['recovery'].append((json.loads(r.request.post_data)['email'],parse_qs(u.query).get('redirect_to')))
   status=state['recover_status']
   r.fulfill(status=status,json={} if status==200 else {'message':'fixture error','code':'over_email_send_rate_limit' if status==429 else 'unexpected_failure'},headers=cors);return
  if u.path=='/auth/v1/user':
   if method=='PUT':
    state['passwords'].append(json.loads(r.request.post_data)['password'])
   r.fulfill(json=USER,headers=cors);return
  if u.path=='/auth/v1/logout':
   state['logout']+=1;r.fulfill(status=204,headers=cors);return
  if u.path=='/auth/v1/token':
   if parse_qs(u.query).get('grant_type')==['password']:
    body=json.loads(r.request.post_data);state['login'].append((body['email'],body['password']))
    if body['password']!=NEW:r.fulfill(status=400,json={'message':'Invalid login credentials'},headers=cors);return
   r.fulfill(json=session,headers=cors);return
  if u.path=='/rest/v1/profiles':result={'id':UID,'display_name':'Fixture Player','plato_id':'QA_RECOVERY','avatar_url':None}
  elif u.path=='/rest/v1/rpc/current_user_role':result='player'
  else:result=[]
  r.fulfill(json=result,headers=cors)
 context.route('**/*',route)
 page=context.new_page()
 def mark(name):print('PASS',browser.browser_type.name,name,flush=True)
 page.goto(IR+'/account/?page=login',wait_until='domcontentloaded')
 forgot=page.get_by_role('button',name='رمز عبور را فراموش کرده‌اید؟')
 expect(forgot).to_be_visible(timeout=20000);forgot.click()
 mail=page.get_by_role('textbox',name='ایمیل')
 send=page.get_by_role('button',name='ارسال لینک بازیابی')
 mail.fill('bad@example');send.click()
 # The browser may accept a local-only domain but application rejects it.
 expect(page.get_by_role('alert')).to_contain_text('ایمیل معتبر',timeout=10000)
 assert not state['recovery'];mark('invalid address rejected before API')
 mail.fill(EMAIL);send.click()
 expect(page.get_by_role('status').filter(has_text='اگر حسابی')).to_be_visible(timeout=10000)
 assert state['recovery']==[(EMAIL,[IR+'/account/'])],state['recovery'];mark('valid email reaches real SDK recover endpoint with IR redirect')
 state['recover_status']=429;send.click()
 expect(page.get_by_role('alert')).to_contain_text('۶۰ ثانیه',timeout=10000);mark('429 is actionable and not success')
 state['recover_status']=500;send.click()
 expect(page.get_by_role('alert')).to_contain_text('درخواست بازیابی انجام نشد',timeout=10000);mark('server failure is not success')
 state['recover_status']=200;send.click()
 expect(page.get_by_role('status').filter(has_text='اگر حسابی')).to_be_visible(timeout=10000);mark('retry succeeds')
 page.goto(IR+'/account/#error=access_denied&error_code=otp_expired&error_description=fixture',wait_until='domcontentloaded')
 expect(page.get_by_role('alert')).to_contain_text('منقضی',timeout=20000)
 expect(page.get_by_role('heading',name='تعیین رمز عبور جدید')).to_have_count(0);mark('expired link cannot open reset form')
 # Supabase itself must consume recovery fragment and issue PASSWORD_RECOVERY.
 fragment=urlencode({'access_token':token,'refresh_token':'fixture-refresh','expires_in':3600,'expires_at':now+3600,'token_type':'bearer','type':'recovery'})
 page.goto(IR+'/account/#'+fragment,wait_until='domcontentloaded')
 expect(page.get_by_role('heading',name='تعیین رمز عبور جدید')).to_be_visible(timeout=20000)
 first=page.get_by_label('رمز جدید',exact=True); second=page.get_by_label('تکرار رمز جدید',exact=True)
 save=page.get_by_role('button',name='ذخیره رمز جدید')
 first.fill(NEW);second.fill('Different123');save.click()
 expect(page.get_by_role('alert')).to_contain_text('یکسان',timeout=10000)
 assert not state['passwords'];mark('mismatched password rejected')
 second.fill(NEW);save.click()
 expect(page.get_by_role('status').filter(has_text='رمز عبور با موفقیت تغییر کرد')).to_be_visible(timeout=20000)
 assert state['passwords']==[NEW] and state['logout']==1,state
 expect(page.get_by_role('heading',name='خوش آمدید')).to_be_visible();mark('new password saved and recovery session signed out')
 page.get_by_role('textbox',name='ایمیل').fill(EMAIL)
 page.locator('input[autocomplete="current-password"]').fill(NEW)
 page.get_by_role('button',name='ورود به حساب کاربری').click()
 page.wait_for_url(IR+'/',timeout=20000)
 assert state['login']==[(EMAIL,NEW)];mark('login with changed password')
 context.close()
with sync_playwright() as p:
 for engine in (p.chromium,p.webkit):
  browser=engine.launch()
  try:verify(browser)
  finally:browser.close()
