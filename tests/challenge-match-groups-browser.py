"""Synthetic UI fixture; no production network or data."""
from pathlib import Path
import tempfile, shutil, subprocess, time, os
from urllib.request import urlopen
from playwright.sync_api import sync_playwright
ROOT=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='wheel-groups-') as tmp:
    t=Path(tmp); src=t/'src'; src.mkdir()
    for name in ['AdminChallenge.tsx','challengeMatchGroups.ts','adminChallenge.css','navigationResume.ts','navigationResumeState.js','navigationPosition.ts']:
        shutil.copy(ROOT/'src'/name,src/name)
    (t/'node_modules').symlink_to(ROOT/'node_modules',target_is_directory=True)
    (t/'index.html').write_text('<html dir="rtl"><meta name="viewport" content="width=device-width, initial-scale=1"><div id="root"></div><script type="module" src="/src/main.tsx"></script></html>')
    (src/'main.tsx').write_text("import React from 'react';import {createRoot} from 'react-dom/client';import {AdminChallengePlayer} from './AdminChallenge';createRoot(document.getElementById('root')!).render(<AdminChallengePlayer home/>);")
    (src/'AuthProfileContext.ts').write_text("export const useOptionalAuthProfile=()=>({userId:'fixture',sessionStatus:'signed-in'});export const useAuthProfile=useOptionalAuthProfile;")
    (src/'iranDate.ts').write_text("export const formatIranDate=(s:string)=>s.slice(0,10);")
    (src/'readPerformance.ts').write_text("export const isReadRpc=()=>false;export const readWithDeadline=(f:any)=>f(new AbortController().signal);")
    (src/'supabase.ts').write_text("""const admin=location.search.includes('admin=1');const day='2026-12-31';
const make=(id:string,state:string,day:string,winner:any=null,points=0,grace=false)=>({id,day,state,attempt:1,slot:7,game:id,rules:'Fixture rules',member_name:'Member',member_plato:'TEST-M',admin_name:'Admin',admin_plato:'TEST-A',winner,score:winner?'5-0':null,note:null,decision_reason:null,points,can_submit:['reserved','started'].includes(state),grace_active:grace});
const rows=[make('TodayFixture','reserved',day),make('GraceFixture','started','2026-12-30',null,0,true),make('WinFixture','settled','2026-12-30','member',5),make('LossFixture','settled',day,'admin',5),make('ExpiredFixture','expired','2026-12-29'),make('VoidFixture','void','2026-12-29'),make('RerollFixture','rerolled',day),make('ReviewFixture','disputed',day)];
export const supabase={rpc:async(name:string,args:any)=>{let data:any;if(name==='rewards_challenge_public')data={enabled:true,day,slots:[7]};else if(name==='rewards_challenge_results_access')data=false;else if(name==='rewards_challenge_state')data={enabled:true,day,is_admin:admin,available:10,slots:[7],today_match:admin?null:rows[0],member_matches:admin?[]:rows,admin_matches:admin?rows:[],streaks:[],prizes:[]};else if(name==='rewards_challenge_action'&&admin&&args.p_action==='submit'){const row=rows.find(r=>r.id===args.p_match)!;row.state='settled';row.winner=args.p_winner;row.score=args.p_score;row.points=5;data=null}else throw Error('unexpected RPC '+name);return {data,error:null}}};""")
    proc=subprocess.Popen([str(ROOT/'node_modules/.bin/vite'),'--host','127.0.0.1','--port','4398','--strictPort'],cwd=t)
    try:
        for i in range(30):
            try: urlopen('http://127.0.0.1:4398/',timeout=2).close();break
            except OSError: time.sleep(1)
        else: raise RuntimeError('fixture server unavailable')
        with sync_playwright() as p:
            b=p.chromium.launch(executable_path=os.environ.get('CHROMIUM') or None,args=['--no-sandbox'])
            for width in [320,390,768]:
                for admin in [False,True]:
                    page=b.new_page(viewport={'width':width,'height':844})
                    errors=[];page.on('pageerror',lambda e: errors.append(str(e)))
                    page.route('**/*',lambda route: route.continue_() if route.request.url.startswith('http://127.0.0.1:4398/') else route.abort())
                    page.goto('http://127.0.0.1:4398/'+('?admin=1' if admin else ''))
                    page.get_by_role('button',name='ورود به چالش').click()
                    g=page.locator('.ac-personal-games');g.wait_for()
                    assert g.locator('.ac-match-group').count()==5
                    assert g.locator('.ac-group-count').all_text_contents()==['۱','۲','۲','۱','۲']
                    assert g.locator('.ac-group-coordination').get_attribute('open') is not None
                    assert g.locator('.ac-group-settled').get_attribute('open') is None
                    assert g.get_by_text('TodayFixture',exact=False).count()==1
                    assert g.get_by_text('GraceFixture',exact=False).is_visible()
                    g.get_by_role('button',name='دیروز',exact=True).click()
                    assert g.locator('.ac-group-count').all_text_contents()==['۰','۱','۱','۰','۰']
                    g.get_by_role('button',name='همه',exact=True).click()
                    if admin:
                        g.locator('.ac-group-coordination').get_by_role('button',name='ثبت نتیجه',exact=True).click()
                        g.get_by_label('برنده').select_option('admin')
                        g.get_by_label('نتیجه بازی').fill('5-0')
                        g.get_by_role('button',name='ثبت قطعی نتیجه').click()
                        page.wait_for_function("document.querySelector('.ac-group-settled .ac-group-count').textContent==='۳'")
                        assert g.locator('.ac-group-coordination .ac-group-count').inner_text()=='۰'
                    else:
                        assert g.get_by_role('button',name='ثبت نتیجه',exact=True).count()==0
                        assert page.get_by_role('button',name='چرخش مجدد گردونه',exact=False).count()==1
                    g.locator('.ac-group-settled > summary').click()
                    assert g.locator('.ac-group-settled[open]').count()==1
                    if not admin:
                        assert g.locator('.ac-member-totals').inner_text().split()==['برد','۱','باخت','۱','امتیاز','۵']
                    assert page.locator('.ac-dialog-body').evaluate('(e)=>e.scrollWidth<=e.clientWidth+1')
                    assert not errors,errors
                    print(f'PASS role={admin} viewport={width}')
                    page.close()
            b.close()
    finally:
        proc.terminate();proc.wait(timeout=10)
