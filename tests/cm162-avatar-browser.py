"""CM162 real browser selection/compression and upload states. Auth is intercepted; image bytes travel via an isolated loopback HTTP server."""
import base64,json,re,time,threading
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from urllib.parse import urlparse,parse_qs
from playwright.sync_api import sync_playwright,expect
base='http://127.0.0.1:4173'
uid='00000000-0000-4000-8000-000000000004'
key='plato-land/accounts/'+uid+'/avatars/00000000-0000-4000-8000-000000000005.jpg'
user={'id':uid,'aud':'authenticated','role':'authenticated','email_confirmed_at':'2026-01-01T00:00:00Z','app_metadata':{},'user_metadata':{'display_name':'Fixture Player','plato_id':'TEST_1'},'created_at':'2026-01-01T00:00:00Z'}
def seg(v):return base64.urlsafe_b64encode(json.dumps(v).encode()).decode().rstrip('=')
token='.'.join([seg({'alg':'HS256'}),seg({'sub':uid,'exp':int(time.time())+3600}),'fixture'])
session={'access_token':token,'refresh_token':'fixture','expires_at':int(time.time())+3600,'expires_in':3600,'token_type':'bearer','user':user}
png=base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAGUlEQVR4nGO8N1uZgRTARJLqUQ2jGoaUBgAfngG8ti4+zQAAAABJRU5ErkJggg==')
def verify(browser,width):
 context=browser.new_context(viewport={'width':width,'height':844},is_mobile=True,has_touch=True)
 state={'http':200,'patchfail':False,'readfail':False,'body':None,'stored':None,'uploads':0,'patches':0}
 cors={'access-control-allow-origin':'*','access-control-allow-headers':'authorization,content-type,apikey,x-client-info,prefer,accept-profile,content-profile,x-supabase-api-version','access-control-allow-methods':'GET,POST,PATCH,OPTIONS'}
 def route(r):
  u=urlparse(r.request.url)
  if u.scheme in ('blob','data'):r.continue_();return
  if u.hostname=='fixture.invalid':
   if r.request.method=='OPTIONS':r.fulfill(status=204,headers=cors);return
   if u.path=='/auth/v1/user':result=user
   elif u.path=='/rest/v1/profiles':
    if r.request.method=='PATCH':
     state['patches']+=1
     assert json.loads(r.request.post_data)['avatar_url']==key
     if state['patchfail']:r.fulfill(status=400,json={'message':'fixture reject'},headers=cors);return
     state['stored']=key;result={'id':uid}
    else:result=[{'id':uid,'display_name':'Fixture Player','plato_id':'TEST_1','avatar_url':state['stored']}]
   elif u.path=='/rest/v1/rpc/current_user_role':result='player'
   else:result=[]
   r.fulfill(json=result,headers=cors);return
  r.abort()
 # Route only remote HTTP(S); leave object/data URLs and actual loopback wire requests untouched.
 context.route(re.compile(r'^https?://(?!127\.0\.0\.1(?::|/))'),route)
 class MediaHandler(BaseHTTPRequestHandler):
  def log_message(self,*args): pass
  def send_data(self,status,body=b'',typ='application/json'):
   self.send_response(status)
   self.send_header('Content-Type',typ)
   self.send_header('Content-Length',str(len(body)))
   self.send_header('Access-Control-Allow-Origin',base)
   self.send_header('Access-Control-Allow-Headers','authorization,content-type')
   self.send_header('Access-Control-Allow-Methods','GET,POST,OPTIONS')
   self.send_header('Cache-Control','no-store')
   self.end_headers()
   if body:self.wfile.write(body)
  def do_OPTIONS(self):
   self.send_data(204)
  def do_POST(self):
   state['uploads']+=1
   # Unlike Playwright's WebKit request interceptor, the actual HTTP socket observes Blob bytes.
   try:
    n=int(self.headers.get('Content-Length','0'))
    assert urlparse(self.path).path=='/api/profile-avatar'
    assert self.headers.get('Authorization')=='Bearer '+token
    assert self.headers.get('Content-Type')=='image/jpeg' and 0<n<=500*1024
    body=self.rfile.read(n)
    assert len(body)==n and body[:3]==b'\xff\xd8\xff'
    state['body']=body
   except Exception as e:
    state['wire_errors'].append(str(e) or 'invalid wire body')
    self.send_data(400,b'{"error":"invalid wire body"}');return
   if state['http']!=200:self.send_data(state['http'],b'{"error":"fixture"}');return
   self.send_data(200,json.dumps({'ok':True,'key':key,'size':len(body)}).encode())
  def do_GET(self):
   assert urlparse(self.path).path=='/api/profile-avatar'
   assert self.headers.get('Authorization')=='Bearer '+token
   assert parse_qs(urlparse(self.path).query).get('key')==[key]
   if state['readfail'] or not state['body']:self.send_data(503);return
   self.send_data(200,state['body'],'image/jpeg')
 state['wire_errors']=[]
 httpd=ThreadingHTTPServer(('127.0.0.1',0),MediaHandler)
 thread=threading.Thread(target=httpd.serve_forever,daemon=True);thread.start()
 local='http://127.0.0.1:'+str(httpd.server_port)+'/api/profile-avatar'
 # Keep the application-selected URL, headers, method and body intact until this fixture boundary.
 # Only the test host is substituted; no production requests can leave the browser.
 context.add_init_script("localStorage.setItem('sb-fixture-auth-token',"+json.dumps(json.dumps(session))+");"
  +"const originalFetch=window.fetch.bind(window);window.fetch=(input,init)=>{"
  +"const url=typeof input==='string'?new URL(input,location.href):null;"
  +"if(url&&url.origin==='https://plato-land-media-pages.pages.dev'&&url.pathname==='/api/profile-avatar')return originalFetch("+json.dumps(local)+"+url.search,init);"
  +"return originalFetch(input,init);};")
 page=context.new_page()
 page.goto(base+'/account/?page=profile',wait_until='domcontentloaded')
 picker=page.locator('#profile-avatar-input')
 expect(picker).to_be_enabled(timeout=20000)
 feedback=page.locator('.profile-avatar-feedback')
 def select(name,mime,buf,phase):
  picker.set_input_files({'name':name,'mimeType':mime,'buffer':buf})
  expect(feedback).to_have_attribute('data-phase',phase,timeout=20000)
  expect(feedback.locator('bdi')).to_have_text(name)
  expect(picker).to_be_enabled()
  assert feedback.bounding_box()['width']<=width
 def mark(name):print('PASS',browser.browser_type.name,width,name,flush=True)
 select('too-big.png','image/png',b'x'*(10*1024*1024+1),'error')
 assert state['uploads']==0 and '۱۰ مگابایت' in feedback.inner_text();mark('10 MiB cap')
 select('bad.jpg','image/jpeg',b'<svg xmlns="http://www.w3.org/2000/svg"></svg>','error')
 assert state['uploads']==0 and 'محتوای فایل' in feedback.inner_text();mark('content signature rejects disguised SVG')
 state['http']=429
 select('from-android.png','application/octet-stream',png,'error')
 assert state['uploads']==1 and state['patches']==0 and '۱۰ ثانیه' in feedback.inner_text(),(state['uploads'],state['patches'],feedback.inner_text())
 expect(feedback.locator('img')).to_be_visible();mark('generic Android MIME + thumbnail + rate-limit feedback')
 state['http']=200;state['patchfail']=True
 select('metadata-fail.png','image/png',png,'error')
 assert state['patches']==1 and state['stored'] is None and 'ثبت' in feedback.inner_text();mark('metadata failure is not displayed as success')
 state['patchfail']=False;state['readfail']=True
 select('verify-fail.png','image/png',png,'error')
 assert state['stored']==key and 'نمایش آن تأیید نشد' in feedback.inner_text();mark('stored-but-unverified explicit status')
 state['readfail']=False
 select('successful.png','image/png',png,'success')
 expect(page.locator('.profile-preview img')).to_be_visible()
 expect(feedback.locator('img')).to_be_visible()
 assert 'با موفقیت' in feedback.inner_text() and state['stored']==key
 page.wait_for_timeout(3200)
 expect(feedback).to_have_attribute('data-phase','success')
 assert not state['wire_errors'],state['wire_errors']
 mark('verified photo and persistent success; actual HTTP JPEG bytes')
 context.close()
 httpd.shutdown();httpd.server_close();thread.join(timeout=3)
with sync_playwright() as p:
 for engine in (p.chromium,p.webkit):
  browser=engine.launch()
  verify(browser,390)
  browser.close()
