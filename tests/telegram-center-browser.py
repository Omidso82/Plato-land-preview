"""Synthetic mobile/desktop browser acceptance. No requests leave localhost."""
import base64, json, os, time
from urllib.parse import urlparse, parse_qs
from playwright.sync_api import sync_playwright
uid='11111111-1111-1111-1111-111111111111'
event='22222222-2222-2222-2222-222222222222'
root='http://127.0.0.1:4177'
enc=lambda v:base64.urlsafe_b64encode(json.dumps(v).encode()).decode().rstrip('=')
user={'id':uid,'aud':'authenticated','role':'authenticated','email':'owner@example.invalid','email_confirmed_at':'2026-01-01T00:00:00Z','created_at':'2026-01-01T00:00:00Z','app_metadata':{},'user_metadata':{}}
session={'access_token':enc({'alg':'HS256','typ':'JWT'})+'.'+enc({'sub':uid,'role':'authenticated','exp':int(time.time())+3600})+'.synthetic','refresh_token':'synthetic','token_type':'bearer','expires_at':int(time.time())+3600,'expires_in':3600,'user':user}
catalog={'catalog':{'events':[{'id':event,'title':'Fixture football'}],'predictionEvents':[{'id':event,'title':'Fixture football'}],'news':[],'dates':[{'id':'1405-10-05','title':'1405-10-05'}]},'predictionEnabled':True,'history':[],'previousHistory':[],'destinations':['main_channel','test_group']}
packet={'pages':['پیش‌بینی قهرمان\nPlayer One (ID_One)\nPlayer Two (ID_Two)\nمهلت ثبت: ۷ دی','بخش دوم\nثبت‌نام و جوایز'],'key':'fixture-preview','history':[],'destinations':['main_channel','test_group']}
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path=os.environ.get('CHROMIUM') or None,headless=True,args=['--no-sandbox'])
 for width in [390,1366]:
  context=b.new_context(viewport={'width':width,'height':844},locale='fa-IR')
  context.add_init_script("localStorage.setItem('sb-127-auth-token',"+json.dumps(json.dumps(session))+");")
  sent=[];errors=[]
  def respond(route):
   req=route.request;url=urlparse(req.url);query=parse_qs(url.query);path=url.path
   headers={'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'GET,POST,HEAD,OPTIONS','content-type':'application/json','content-range':'0-0/0'}
   if req.method=='OPTIONS':return route.fulfill(status=204,headers=headers)
   if url.hostname!='127.0.0.1':return route.fulfill(status=403,headers=headers,body='{}')
   if path.endswith('/tournament-announcements') and 'center' in query:
    if req.method=='POST':
     sent.append(req.post_data_json);data={'sent':True}
    else:data=catalog if query['center']==['catalog'] else ({**packet,'clubFilters':[{'key':'c'+'a'*32,'title':'Fixture challenge'}]} if query['center']==['club_report'] else packet)
   elif url.port==4177 and req.method in ('GET','HEAD'):return route.continue_()
   elif path.endswith('/auth/v1/user'):data=user
   elif path.endswith('/rpc/current_user_role'):data='owner'
   elif path.endswith('/profiles') and 'id=eq.' in url.query:data={'display_name':'Fixture Owner','plato_id':'OWN','avatar_url':None}
   elif 'application/vnd.pgrst.object+json' in req.headers.get('accept',''):data=None
   else:data=[]
   return route.fulfill(status=200,headers=headers,body=json.dumps(data))
  context.route('**/*',respond)
  page=context.new_page();page.on('pageerror',lambda e:errors.append(str(e)))
  page.goto(root+'/account/?page=admin&section=telegram')
  center=page.locator('.tc-center')
  center.wait_for()
  center.locator('.tc-modes button').filter(has_text='باشگاه بازیکنان').click()
  center.get_by_label('بازه زمانی').select_option('custom')
  center.get_by_label('از تاریخ').select_option(index=2)
  center.get_by_label('تا تاریخ').select_option(index=1)
  center.get_by_text('تفکیک امتیازها',exact=True).click()
  center.get_by_label('میزان جزئیات').select_option('detail')
  center.get_by_role('button',name='دریافت پیش‌نمایش').click()
  center.get_by_text('Player One (ID_One)',exact=False).wait_for()
  assert page.evaluate('document.documentElement.scrollWidth <= innerWidth')
  center.get_by_text('تفکیک امتیازها',exact=True).click()
  assert center.locator('.tc-preview').count()==0
  center.get_by_text('برندگان چالش‌ها',exact=True).click()
  center.get_by_role('button',name='دریافت پیش‌نمایش').click()
  center.get_by_text('Player One (ID_One)',exact=False).wait_for()
  center.get_by_label('فیلتر چالش یا مسابقه').select_option('c'+'a'*32)
  assert center.locator('.tc-preview').count()==0
  center.get_by_role('button',name='دریافت پیش‌نمایش').click()
  center.get_by_text('Player One (ID_One)',exact=False).wait_for()
  assert not sent
  page.screenshot(path=f'/tmp/telegram-center-club-{width}.png',full_page=True)
  center.locator('.tc-modes button').filter(has_text='پیش‌بینی‌ها').click()
  center.get_by_role('button',name='دریافت پیش‌نمایش').click()
  center.get_by_text('Player One (ID_One)',exact=False).wait_for()
  send=center.get_by_role('button',name='ارسال گزارش به مقصدهای انتخاب‌شده')
  assert send.is_disabled()
  center.locator('.tc-dest label').filter(has_text='گروه آزمایشی تلگرام').click()
  assert send.is_disabled()
  center.get_by_text('تمام بخش‌ها و مقصدهای انتخاب‌شده را بررسی و تأیید می‌کنم.').click()
  assert send.is_enabled()
  assert not sent
  assert page.evaluate('document.documentElement.scrollWidth <= innerWidth')
  check=center.locator('.tc-check input')
  assert check.evaluate('(e)=>e.getBoundingClientRect().width')<30
  page.screenshot(path=f'/tmp/telegram-center-{width}.png',full_page=True)
  # Only this intercepted fake endpoint is ever called: no real Telegram.
  send.click()
  page.wait_for_function("()=>document.querySelector('.tc-notice')?.textContent.includes('موفقیت')")
  assert len(sent)==2 and all(x['destination']=='test_group' and x['confirmed'] for x in sent)
  assert not errors,errors
  print('PASS responsive, preview, two-part confirmed synthetic send at',width,flush=True)
  context.close()
 b.close()

