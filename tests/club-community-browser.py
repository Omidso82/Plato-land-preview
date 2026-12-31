"""Isolated UI acceptance: real React, actual styles, synthetic RPC only."""
import json, os, io
from pathlib import Path
from urllib.parse import urlparse
from PIL import Image
from playwright.sync_api import sync_playwright

base='http://127.0.0.1:4179'
html=Path('cm154-browser-fixture.html')
jsx=Path('src/cm154-browser-fixture.tsx')
html.write_text('<!doctype html><html lang="fa" dir="rtl"><meta name="viewport" content="width=device-width, initial-scale=1"><div id="root"></div><script type="module" src="/src/cm154-browser-fixture.tsx"></script></html>')
jsx.write_text("""import React from 'react';import {createRoot} from 'react-dom/client';import './styles.css';import './admin-dashboard.css';import {RewardsClubCommunity,RewardsOwnerReferrals} from './RewardsClubCommunity';import {supabase} from './supabase';import {Table} from './RewardsH19';import {loadAllClubMembers} from './rewardsMemberSort';function MembersFixture(){const [rows,setRows]=React.useState<Record<string,unknown>[]>([]);React.useEffect(()=>{const data=Array.from({length:105},(_,i)=>({player_id:String(i),display_name:'Member '+String(i).padStart(3,'0'),plato_id:'ID'+i,available:i}));void loadAllClubMembers(async offset=>data.slice(offset,offset+100),()=>true).then(v=>setRows(v||[]));},[]);return <Table rows={rows} sortMembers/>;}if(location.origin==='https://platoland.ir'&&supabase)(supabase.auth as any).getSession=async()=>({data:{session:{access_token:'fixture-avatar-token'}},error:null});createRoot(document.getElementById('root')!).render(<main style={{maxWidth:900,margin:'auto',padding:12,boxSizing:'border-box',width:'100%'}}>{location.search.includes('members-admin')?<MembersFixture/>:location.search.includes('owner')?<RewardsOwnerReferrals/>:<RewardsClubCommunity active member/>}</main>);""")
try:
 with sync_playwright() as pw:
  browser=pw.chromium.launch(headless=True,args=['--no-sandbox'])
  for width in (320,390,1366):
   ctxt=browser.new_context(viewport={'width':width,'height':844},locale='fa-IR')
   calls=[]
   approved=False
   invited=False
   late_mode=False
   rejected=False
   name='بازیکن نمونه بسیار طولانی برای بررسی نمایش راست‌چین'
   player={'display_name':name,'plato_id':'fixture_long_id_123456789','points':180}
   directory=[player]+[{'display_name':f'Member {i:02d}','plato_id':f'member_{i:02d}','points':i} for i in range(1,25)]
   def response(route):
    global approved,invited,late_mode,rejected
    req=route.request
    url=urlparse(req.url)
    headers={'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'GET,POST,OPTIONS','content-type':'application/json'}
    if req.url.startswith(base+'/'):return route.continue_()
    if url.hostname!='cm154-synthetic.invalid':return route.abort()
    if req.method=='OPTIONS':return route.fulfill(status=204,headers=headers)
    rpc=url.path.rsplit('/',1)[-1]
    body=req.post_data_json if req.method=='POST' else {}
    calls.append((rpc,body))
    if rpc=='rewards_club_directory_sorted':
     assert body['p_sort'] in ('points_desc','points_asc','name_asc','name_desc','id_asc')
     search=body['p_search'].lower()
     found=[p for p in directory if search in p['display_name'].lower() or search in p['plato_id'].lower()]
     mode=body['p_sort'];key=(lambda p:p['points']) if mode.startswith('points') else (lambda p:p['display_name'].lower()) if mode.startswith('name') else (lambda p:p['plato_id'].lower())
     found.sort(key=key,reverse=mode.endswith('desc'))
     offset=body['p_offset'];data=found[offset:offset+21]
    elif rpc=='rewards_club_member_profile':data={**player,'has_photo':True,'categories':[{'kind':'daily_activity','points':100},{'kind':'referral','points':80}],'honors':[{'title':'مسابقه نمونه','placement':1,'date':'2026-12-01T00:00:00Z'}]}
    elif rpc=='rewards_my_referrals':data=[{'invited_plato_id':'friend123','state':'approved','streak_days':3,'requested_at':'2026-12-25T00:00:00Z'}] if invited else []
    elif rpc=='rewards_submit_referral':invited=True;data='fixture-referral'
    elif rpc=='rewards_owner_referrals_progress':
     primary={'referral_id':'fixture-referral','state':'approved' if approved else 'pending','referrer_name':name,'referrer_plato_id':'fixture_long_id_123456789','invited_name':'دوست نمونه','invited_plato_id':'friend123','ready_to_approve':True,'requested_at':'2026-12-25T00:00:00Z'}
     extra=[{**primary,'referral_id':f'fixture-{i}','invited_name':f'Friend {i}','invited_plato_id':f'friend_{i}','ready_to_approve':False,'state':('rejected' if i==1 and rejected else 'pending') if i<=12 else 'approved' if i<=21 else 'credited' if i<=23 else 'rejected','requested_at':'2026-12-24T00:00:00Z'} for i in range(1,28)]
     for record in [primary]+extra:
      state=record['state']
      ready=state=='approved' and record['referral_id']=='fixture-13'
      record.update(streak_days=7 if ready or state=='credited' else 3 if state=='approved' else None,activity_points=70 if ready or state=='credited' else 30 if state=='approved' else None,qualified=ready or state=='credited',award_points=80 if state=='credited' else 0)
     found=sorted([primary]+extra,key=lambda x:({'pending':0,'approved':1}.get(x['state'],2),x['referral_id']!='fixture-referral',x['referral_id']))
     offset=body['p_offset'];data=found[offset:offset+21]
    elif rpc=='rewards_owner_decide_referral':
     if late_mode:return route.fulfill(status=400,headers=headers,body=json.dumps({'message':'Invited member already active before request','code':'P0001'}))
     if body['p_referral']=='fixture-1':
      assert not body['p_approve'];rejected=True;data='rejected'
     else:
      assert body['p_referral']=='fixture-referral' and body['p_approve'];approved=True;data='approved'
    elif rpc=='rewards_owner_approve_late_referral':
     assert late_mode and body['p_referral']=='fixture-referral' and body['p_reason'];approved=True;data='approved'
    else:raise AssertionError('Unexpected RPC: '+rpc)
    return route.fulfill(status=200,headers=headers,body=json.dumps(data))
   ctxt.route('**/*',response)
   page=ctxt.new_page();errors=[];page.on('pageerror',lambda e:errors.append(str(e)))
   page.goto(base+'/'+html.name)
   page.get_by_role('button',name='بازیکنان باشگاه').click()
   page.get_by_text(name,exact=True).wait_for()
   sort=page.locator('#cc-directory-sort')
   assert sort.input_value()=='points_desc'
   assert page.locator('.cc-member').count()==20
   assert page.locator('.cc-member').first.inner_text().find(name)>=0
   page.get_by_role('button',name='بعدی').click()
   page.wait_for_function("()=>document.querySelectorAll('.cc-member').length===5")
   assert any(r=='rewards_club_directory_sorted' and v['p_offset']==20 and v['p_sort']=='points_desc' for r,v in calls)
   sort.select_option('points_asc')
   page.get_by_text('Member 01',exact=True).wait_for()
   assert 'Member 01' in page.locator('.cc-member').first.inner_text()
   assert not page.get_by_role('button',name='قبلی').is_enabled()
   for mode in ('name_asc','name_desc','id_asc','points_desc'):
    with page.expect_response(lambda res: 'rewards_club_directory_sorted' in res.url and res.request.method=='POST'):
     sort.select_option(mode)
    assert any(r=='rewards_club_directory_sorted' and v['p_sort']==mode and v['p_offset']==0 for r,v in calls)
   assert page.evaluate("()=>{const r=document.querySelector('#cc-directory-sort').getBoundingClientRect();return r.left>=0&&r.right<=innerWidth+1}")
   page.locator('#cc-search').fill('fixture')
   with page.expect_response(lambda res: 'rewards_club_directory_sorted' in res.url and res.request.method=='POST'):
    page.get_by_role('button',name='جستجو',exact=True).click()
   page.wait_for_function("()=>document.querySelectorAll('.cc-member').length===1")
   assert any(r=='rewards_club_directory_sorted' and v['p_search']=='fixture' and v['p_sort']=='points_desc' and v['p_offset']==0 for r,v in calls)
   page.locator('.cc-member').click()
   page.get_by_text('افتخارات مسابقات',exact=True).wait_for()
   assert page.get_by_text('قهرمان',exact=True).count()==1
   assert page.get_by_text('معرفی عضو',exact=True).count()==1
   assert page.get_by_text('فعالیت روزانه',exact=True).count()==1
   assert not page.get_by_text('email',exact=False).count()
   fit=lambda: page.evaluate("()=>document.documentElement.scrollWidth<=innerWidth+1 && [...document.querySelectorAll('.cc-panel,.cc-tabs,.cc-member,.cc-profile-head,.cc-referral,.cc-people,.cc-search input,.cc-primary,.cc-secondary')].every(el=>{const r=el.getBoundingClientRect();return r.left>=-1&&r.right<=innerWidth+1})")
   assert fit(),f'profile overflow at {width}'
   page.get_by_role('button',name='معرفی دوستان').click()
   page.locator('#cc-invite').fill('friend123')
   page.get_by_role('button',name='ثبت معرفی').click()
   page.get_by_text('معرفی ثبت شد و در انتظار تأیید مالک است.').wait_for()
   page.get_by_text('۳ از ۷ روز پیوسته').wait_for()
   assert page.locator('.cc-progress .filled').count()==3
   assert fit(),f'referral overflow at {width}'
   page.goto(base+'/'+html.name+'?owner')
   outer=page.get_by_role('button',name='مدیریت معرفی اعضا')
   assert outer.get_attribute('aria-expanded')=='false'
   assert page.locator('.cc-owner-group').count()==0
   outer.click()
   pending=page.locator('.cc-owner-group-pending')
   accepted=page.locator('.cc-owner-group-approved')
   denied=page.locator('.cc-owner-group-rejected')
   pending.wait_for()
   assert pending.locator('.cc-owner-count').inner_text()=='۱۳'
   assert accepted.locator('.cc-owner-count').inner_text()=='۱۱'
   assert denied.locator('.cc-owner-count').inner_text()=='۴'
   assert any(r=='rewards_owner_referrals_progress' and v['p_offset']==20 for r,v in calls)
   assert page.locator('.cc-referral').count()==0
   pending.locator('h4 button').click()
   assert pending.locator('.cc-referral').count()==10
   assert pending.locator('.cc-owner-progress').count()==0
   pending.get_by_role('button',name='نمایش بیشتر',exact=False).click()
   assert pending.locator('.cc-referral').count()==13
   accepted.locator('h4 button').click()
   assert accepted.locator('.cc-referral').count()==10
   assert accepted.get_by_role('progressbar').first.get_attribute('aria-valuenow')=='100'
   assert accepted.get_by_text('شرایط فعالیت تکمیل شده؛ در انتظار پرداخت خودکار').count()==1
   assert accepted.get_by_text('✓ ۸۰ امتیاز واریز شد').count()==1
   accepted.locator('h4 button').click()
   assert accepted.locator('.cc-referral').count()==0
   main_card=pending.locator('.cc-referral').filter(has_text='friend123')
   main_card.get_by_role('button',name='تأیید معرفی').click()
   confirm=page.get_by_role('button',name='ثبت تصمیم')
   assert not confirm.is_enabled()
   page.locator('#cc-reason').fill('بررسی نمونه دعوت به گروه')
   confirm.click()
   page.get_by_text('تصمیم مالک ثبت شد.').wait_for()
   accepted.locator('h4 button').click()
   accepted.locator('.cc-referral').filter(has_text='friend123').wait_for()
   assert accepted.locator('.cc-referral').filter(has_text='friend123').get_by_role('progressbar').get_attribute('aria-valuenow')=='43'
   assert accepted.locator('.cc-referral').filter(has_text='friend123').get_by_text('۳ از ۷ روز پیوسته').count()==1
   assert pending.locator('.cc-owner-count').inner_text()=='۱۲'
   assert accepted.locator('.cc-owner-count').inner_text()=='۱۲'
   assert pending.locator('.cc-referral').filter(has_text='friend123').count()==0
   reject_card=pending.locator('.cc-referral').filter(has=page.get_by_text('friend_1',exact=True))
   reject_card.get_by_role('button',name='رد معرفی').click()
   page.locator('#cc-reason').fill('رد نمونه')
   page.get_by_role('button',name='ثبت تصمیم').click()
   denied.locator('h4 button').click()
   denied.locator('.cc-referral').filter(has=page.get_by_text('friend_1',exact=True)).wait_for()
   assert pending.locator('.cc-owner-count').inner_text()=='۱۱'
   assert denied.locator('.cc-owner-count').inner_text()=='۵'
   assert fit(),f'owner overflow at {width}'
   outer.click()
   assert page.locator('.cc-referral').count()==0
   assert any(r=='rewards_submit_referral' and v['p_plato_id']=='friend123' for r,v in calls)
   assert any(r=='rewards_owner_decide_referral' and v['p_approve'] for r,v in calls)
   # Late approval must be a distinct, consciously confirmed owner action.
   approved=False;late_mode=True
   page.reload()
   page.get_by_role('button',name='مدیریت معرفی اعضا').click()
   pending.locator('h4 button').click()
   pending.locator('.cc-referral').filter(has_text='friend123').get_by_role('button',name='تأیید معرفی').click()
   page.locator('#cc-reason').fill('دعوت واقعی عضو را بررسی و تأیید کردم')
   page.get_by_role('button',name='ثبت تصمیم').click()
   late_btn=page.get_by_role('button',name='ثبت تأیید استثنایی')
   late_btn.wait_for()
   assert not late_btn.is_enabled()
   assert not any(r=='rewards_owner_approve_late_referral' for r,v in calls)
   assert fit(),f'late approval overflow at {width}'
   page.get_by_role('checkbox',name='دعوت واقعی به گروه را تأیید می‌کنم و از ثبت دیرهنگام مطلع هستم.').check()
   late_btn.click()
   page.get_by_text('تصمیم مالک ثبت شد.').wait_for()
   assert sum(r=='rewards_owner_approve_late_referral' for r,v in calls)==1
   page.goto(base+'/'+html.name+'?members-admin')
   member_sort=page.get_by_role('combobox',name='مرتب‌سازی اعضا')
   member_sort.wait_for()
   for mode,expected in [('points_desc','Member 104'),('points_asc','Member 000'),('name_desc','Member 104'),('name_asc','Member 000'),('id_desc','Member 104'),('id_asc','Member 000')]:
    member_sort.select_option(mode)
    assert expected in page.locator('.ra-data-head').first.inner_text()
   page.get_by_role('button',name='بعدی').click()
   member_sort.select_option('points_desc')
   assert 'Member 104' in page.locator('.ra-data-head').first.inner_text()
   assert not page.get_by_role('button',name='قبلی').is_enabled()
   page.get_by_role('searchbox').fill('ID104')
   assert page.locator('.ra-data-card').count()==1
   assert 'Member 104' in page.locator('.ra-data-head').first.inner_text()
   assert page.evaluate("()=>document.documentElement.scrollWidth<=innerWidth+1")
   assert not errors,errors
   print(f'CM154_BROWSER_PASS width={width}',flush=True)
   ctxt.close()
  # Intercept the exact IR origin entirely inside this disposable browser.
  # No request is sent to production, including the authenticated avatar route.
  for width in (320,390,1366):
   ctxt=browser.new_context(viewport={'width':width,'height':844},locale='fa-IR',service_workers='block')
   requests={}
   fixture_players=[
    {'display_name':'Portrait','plato_id':'portrait','points':5,'has_photo':True},
    {'display_name':'Landscape','plato_id':'landscape','points':4,'has_photo':True},
    {'display_name':'Square','plato_id':'square','points':3,'has_photo':True},
    {'display_name':'Unavailable','plato_id':'missing','points':2,'has_photo':True},
    {'display_name':'No photo','plato_id':'none','points':1,'has_photo':False}]
   def avatar_response(route):
    req=route.request;u=urlparse(req.url)
    if u.hostname=='platoland.ir':
     if u.path=='/api/ir-profile-avatar':
      from urllib.parse import parse_qs
      member=parse_qs(u.query)['member'][0]
      assert req.headers.get('authorization')=='Bearer fixture-avatar-token'
      requests[member]=requests.get(member,0)+1
      if member=='missing':return route.fulfill(status=404,body='')
      assert member!='none'
      if member=='portrait' and requests[member]==1:return route.fulfill(status=503,body='')
      size={'portrait':(115,256),'landscape':(256,115),'square':(256,256)}[member]
      image=Image.new('RGB',size,(requests[member]*20%255,150,80))
      data=io.BytesIO();image.save(data,format='JPEG')
      return route.fulfill(status=200,headers={'content-type':'image/jpeg; charset=binary','cache-control':'no-store'},body=data.getvalue())
     assert req.method=='GET',req.url
     return route.fulfill(response=route.fetch(url=base+u.path+('?' + u.query if u.query else '')))
    if u.hostname=='cm154-synthetic.invalid':
     headers={'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'GET,POST,OPTIONS','content-type':'application/json'}
     if req.method=='OPTIONS':return route.fulfill(status=204,headers=headers)
     rpc=u.path.rsplit('/',1)[-1];body=req.post_data_json
     if rpc=='rewards_club_directory_sorted':
      data=[p for p in fixture_players if body['p_search'].lower() in p['plato_id']]
     elif rpc=='rewards_club_member_profile':
      data={**next(p for p in fixture_players if p['plato_id']==body['p_plato_id']),'categories':[],'honors':[]}
     else:raise AssertionError(rpc)
     return route.fulfill(status=200,headers=headers,body=json.dumps(data))
    return route.abort()
   ctxt.route('**/*',avatar_response)
   page=ctxt.new_page();errors=[];page.on('pageerror',lambda e:errors.append(str(e)))
   page.goto('https://platoland.ir/'+html.name)
   page.get_by_role('button',name='بازیکنان باشگاه').click()
   def row(member): return page.locator('.cc-member').filter(has_text=member)
   for label in ('Portrait','Landscape','Square'):
    row(label).scroll_into_view_if_needed()
    row(label).locator('img').wait_for()
    page.wait_for_function("label=>[...document.querySelectorAll('.cc-member')].some(el=>el.innerText.includes(label)&&el.querySelector('img')?.complete&&el.querySelector('img')?.naturalWidth>0)",arg=label)
   crop="""el=>{const img=el.querySelector('img');if(!img||!img.complete||!img.naturalWidth)return false;const a=el.getBoundingClientRect(),b=img.getBoundingClientRect(),s=getComputedStyle(img);return Math.abs(a.width-a.height)<1&&Math.abs(a.width-b.width)<1&&Math.abs(a.height-b.height)<1&&Math.abs(a.top-b.top)<1&&Math.abs(a.left-b.left)<1&&s.objectFit==='cover'&&s.objectPosition==='50% 50%'}"""
   for label in ('Portrait','Landscape','Square'):
    assert row(label).locator('.cc-portrait-small').evaluate(crop),f'bad list crop {label} {width}'
   row('Unavailable').scroll_into_view_if_needed()
   page.wait_for_function("()=>document.querySelectorAll('.cc-member').length===5")
   assert row('Unavailable').locator('img').count()==0
   assert row('No photo').locator('img').count()==0
   assert requests.get('portrait')==2,requests
   assert 'none' not in requests
   for label in ('Portrait','Landscape','Square'):
    row(label).click()
    photo=page.locator('.cc-profile-head .cc-portrait')
    photo.locator('img').wait_for()
    page.wait_for_function("()=>{const i=document.querySelector('.cc-profile-head .cc-portrait img');return i?.complete&&i.naturalWidth>0}")
    assert photo.evaluate(crop),f'bad detail crop {label} {width}'
    page.get_by_role('button',name='بازگشت به بازیکنان').click()
    row(label).wait_for()
   assert requests['portrait']>=3,requests
   assert not errors,errors
   print(f'CLUB_AVATAR_BROWSER_PASS width={width}',flush=True)
   ctxt.close()
  browser.close()
finally:
 html.unlink(missing_ok=True)
 jsx.unlink(missing_ok=True)
