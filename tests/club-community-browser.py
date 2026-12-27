"""Isolated UI acceptance: real React, actual styles, synthetic RPC only."""
import json, os
from pathlib import Path
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright

base='http://127.0.0.1:4179'
html=Path('cm154-browser-fixture.html')
jsx=Path('src/cm154-browser-fixture.tsx')
html.write_text('<!doctype html><html lang="fa" dir="rtl"><meta name="viewport" content="width=device-width, initial-scale=1"><div id="root"></div><script type="module" src="/src/cm154-browser-fixture.tsx"></script></html>')
jsx.write_text("""import React from 'react';import {createRoot} from 'react-dom/client';import './styles.css';import './admin-dashboard.css';import {RewardsClubCommunity,RewardsOwnerReferrals} from './RewardsClubCommunity';createRoot(document.getElementById('root')!).render(<main style={{maxWidth:900,margin:'auto',padding:12,boxSizing:'border-box',width:'100%'}}>{location.search.includes('owner')?<RewardsOwnerReferrals/>:<RewardsClubCommunity active member/>}</main>);""")
try:
 with sync_playwright() as pw:
  browser=pw.chromium.launch(headless=True,args=['--no-sandbox'])
  for width in (320,390,1366):
   ctxt=browser.new_context(viewport={'width':width,'height':844},locale='fa-IR')
   calls=[]
   approved=False
   invited=False
   name='بازیکن نمونه بسیار طولانی برای بررسی نمایش راست‌چین'
   player={'display_name':name,'plato_id':'fixture_long_id_123456789','points':180}
   directory=[player]+[{'display_name':f'Member {i:02d}','plato_id':f'member_{i:02d}','points':i} for i in range(1,25)]
   def response(route):
    global approved,invited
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
    elif rpc=='rewards_owner_referrals':data=[{'referral_id':'fixture-referral','state':'approved' if approved else 'pending','referrer_name':name,'referrer_plato_id':'fixture_long_id_123456789','invited_name':'دوست نمونه','invited_plato_id':'friend123','ready_to_approve':True,'requested_at':'2026-12-25T00:00:00Z'}]
    elif rpc=='rewards_owner_decide_referral':approved=True;data='approved'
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
   page.get_by_role('button',name='تأیید معرفی').click()
   confirm=page.get_by_role('button',name='ثبت تصمیم')
   assert not confirm.is_enabled()
   page.locator('#cc-reason').fill('بررسی نمونه دعوت به گروه')
   confirm.click()
   page.get_by_text('تصمیم مالک ثبت شد.').wait_for()
   assert fit(),f'owner overflow at {width}'
   assert any(r=='rewards_submit_referral' and v['p_plato_id']=='friend123' for r,v in calls)
   assert any(r=='rewards_owner_decide_referral' and v['p_approve'] for r,v in calls)
   assert not errors,errors
   print(f'CM154_BROWSER_PASS width={width}',flush=True)
   ctxt.close()
  browser.close()
finally:
 html.unlink(missing_ok=True)
 jsx.unlink(missing_ok=True)
