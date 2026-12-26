"""Isolated real React hub with synthetic REST/Auth/publication responses."""
from pathlib import Path
import json, base64, time
from urllib.parse import urlparse, parse_qs
from playwright.sync_api import sync_playwright
root=Path.cwd()
fixture=root/'cm157-fixture.html'
fixture.write_text('<!doctype html><html dir="rtl" lang="fa"><meta name="viewport" content="width=device-width, initial-scale=1"><div id="root"></div><script type="module" src="/cm157-fixture.tsx"></script></html>')
script=root/'cm157-fixture.tsx'
script.write_text("import React from 'react';import {createRoot} from 'react-dom/client';import PlayerTournamentHub from './src/PlayerTournamentHub';import './src/styles.css';createRoot(document.getElementById('root')!).render(<main className='page inner-page narrow-page'><PlayerTournamentHub/></main>);")
event='00000000-0000-4000-8000-000000000001'
legacy='00000000-0000-4000-8000-000000000002'
pending='00000000-0000-4000-8000-000000000003'
uid='00000000-0000-4000-8000-000000000004'
user={'id':uid,'aud':'authenticated','role':'authenticated','app_metadata':{},'user_metadata':{},'created_at':'2026-01-01T00:00:00Z'}
def seg(v):return base64.urlsafe_b64encode(json.dumps(v).encode()).decode().rstrip('=')
token='.'.join([seg({'alg':'HS256'}),seg({'sub':uid,'exp':int(time.time())+3600}), 'fixture'])
session={'access_token':token,'refresh_token':'fixture','expires_at':int(time.time())+3600,'expires_in':3600,'token_type':'bearer','user':user}
def row(event,id,status='approved'):
 return {'id':id,'tournament_id':event,'status':status,'registration_type':'individual','is_reserve':False,'display_name':'Fixture Player','plato_id':'TEST_1','team_name':None,'created_at':'2026-12-25T00:00:00Z'}
def tournament(id,title,managed):
 return {'id':id,'title':title,'status':'ongoing','game_type':'football','registration_open':False,'starts_at':'2026-12-26T17:30:00Z','platform_settings':{'p05_managed':managed}}
a={'publicId':'opaque-a','platoId':'TEST_1','displayName':'Fixture Player'}
b={'publicId':'opaque-b','platoId':'TEST_2','displayName':'Opponent Long Name'}
m={'matchId':'group1','stage':'group','groupId':'G7','slots':[{'kind':'entrant','entrant':a},{'kind':'entrant','entrant':b}],'scheduledAt':'2026-12-26T17:30:00Z','result':{'scores':[3,0],'winnerPublicId':'opaque-a'}}
doc={'id':event,'title':'Fixture football','format':'groups_knockout','team':False,'status':'ongoing','archived':False,'revision':1,'gameCode':'football','groupFinalized':False,'seeding':{'metric':'win_rate','entries':[{'rank':18,'pot':3,'entrant':a,'gamesPlayed':20,'gamesWon':10,'winRate':50}]},'groups':[{'id':'G7','entrants':[a,b],'standings':[{'entrant':a,'rank':1,'played':1,'wins':1,'losses':0,'points':3}]}],'groupMatches':[m]}
try:
 with sync_playwright() as p:
  for engine in (p.chromium,p.webkit):
   browser=engine.launch()
   for width in (320,390,1366):
    page=browser.new_page(viewport={'width':width,'height':900})
    seen=[];fail=[False]
    def route(r):
     u=urlparse(r.request.url)
     if u.hostname=='fixture.invalid':
      path=u.path
      seen.append((path,u.query))
      result={'/auth/v1/user':user,'/rest/v1/registrations':[row(event,'reg1'),row(legacy,'reg2'),row(pending,'reg3','pending')],'/rest/v1/tournaments':[tournament(event,'Fixture football',True),tournament(legacy,'Legacy competition',False),tournament(pending,'Pending competition',True)],'/rest/v1/registration_members':[],'/rest/v1/competition_snapshots':[{'tournament_id':legacy,'snapshot':{'players':[{'id':'reg2','name':'Legacy Player','platoId':'TEST_1','wins':5}],'drawReady':True}}]}.get(path)
      if r.request.method=='OPTIONS':result={}
      if result is None:r.abort();return
      r.fulfill(json=result,headers={'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'GET,POST,OPTIONS'});return
     if u.hostname=='127.0.0.1' and u.path=='/api/published-tournaments':
      seen.append((u.path,u.query));assert parse_qs(u.query)['id']==[event]
      r.fulfill(status=503 if fail[0] else 200,json={} if fail[0] else doc);return
     if u.hostname=='127.0.0.1':r.continue_()
     else:r.abort()
    page.route('**/*',route)
    page.add_init_script("localStorage.setItem('sb-fixture-auth-token',"+json.dumps(json.dumps(session)) + ");")
    page.goto('http://127.0.0.1:4173/cm157-fixture.html',wait_until='domcontentloaded')
    card=page.locator('.player-tournament-card').filter(has_text='Fixture football')
    card.get_by_text('گروه G',exact=True).wait_for(timeout=20000)
    assert card.get_by_text('TEST_2',exact=True).count()==2
    assert card.get_by_text('برد',exact=True).count()>=1
    assert card.get_by_text('۱۸',exact=True).count()==1
    assert page.locator('.player-tournament-card').count()==3
    assert 'Legacy Player' in page.locator('.player-tournament-card').filter(has_text='Legacy competition').inner_text()
    assert 'سیدبندی هنوز' not in card.inner_text()
    assert all(legacy in q and event not in q for path,q in seen if path=='/rest/v1/competition_snapshots')
    assert page.evaluate('document.documentElement.scrollWidth <= innerWidth+1'),(engine.name,width)
    fail[0]=True
    page.get_by_role('button',name='بروزرسانی').click()
    card.get_by_text('دریافت اطلاعات منتشرشده فعلاً ممکن نیست؛ دوباره به‌روزرسانی کنید.').wait_for()
    assert 'سیدبندی هنوز' not in card.inner_text()
    print('PASS',engine.name,width)
    page.close()
   browser.close()
finally:
 fixture.unlink(missing_ok=True);script.unlink(missing_ok=True)
