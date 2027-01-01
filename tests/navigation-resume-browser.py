"""Mobile navigation resume, synthetic users only, loopback and no production writes."""
from pathlib import Path
import tempfile, shutil, subprocess, time, os
from urllib.request import urlopen
from playwright.sync_api import sync_playwright, expect
ROOT=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='navigation-resume-') as tmp:
    t=Path(tmp); src=t/'src'; src.mkdir()
    for name in ('navigationResume.ts','navigationPosition.ts','navigationResumeState.js'):
        shutil.copy(ROOT/'src'/name,src/name)
    (t/'node_modules').symlink_to(ROOT/'node_modules',target_is_directory=True)
    (t/'index.html').write_text('<!doctype html><html><meta name="viewport" content="width=device-width,initial-scale=1"><div id="root"></div><script type="module" src="/src/main.tsx"></script></html>')
    (src/'AuthProfileContext.tsx').write_text("""import React,{createContext,useContext,useState} from 'react';
const Auth=createContext<any>(null);
export const useOptionalAuthProfile=()=>useContext(Auth);
export function Mock({children}:{children:React.ReactNode}){
 const [id,setId]=useState<string|null>(sessionStorage.getItem('fixture-role')||'member');
 return <Auth.Provider value={{userId:id,sessionStatus:id?'signed-in':'signed-out',role:id,authenticated:id==='owner'||id==='admin',roleLoading:false}}>
  <button onClick={()=>setId(null)}>Logout</button><button onClick={()=>setId('second-member')}>Switch</button>{children}</Auth.Provider>
}""")
    (src/'main.tsx').write_text("""import React,{useEffect,useState} from 'react';import{createRoot}from'react-dom/client';
import{Mock}from'./AuthProfileContext';import{NavigationResume,useResumeChoice,useTransientView,isChoice,isBoolean}from'./navigationResume';
import{beginPositionRefresh,positionRestorePending}from'./navigationPosition';(window as any).__fixturePending=positionRestorePending;
function Item(){const[tab,setTab]=useResumeChoice<string>('fixture-tab','overview',isChoice(['overview','results']));
 const[open,setOpen]=useResumeChoice<boolean>('fixture-card',false,isBoolean);
 const[privateText,setPrivate]=useTransientView<string>('fixture-private','');
 return <><button onClick={()=>setTab('results')}>Results</button><p id="tab">{tab}</p><button onClick={()=>setOpen(!open)}>Toggle card</button><p id="card">{open?'open':'closed'}</p><input aria-label="Private search" value={privateText} onChange={e=>setPrivate(e.target.value)}/></>}
function Page(){const[ready,setReady]=useState(false),[revision,setRev]=useState(0);
 useEffect(()=>{const t=setTimeout(()=>setReady(true),700);return()=>clearTimeout(t)},[]);
 function refresh(){const finish=beginPositionRefresh();setReady(false);setTimeout(()=>{setRev(n=>n+1);setReady(true);finish()},700)}
 return <><button onClick={refresh}>Refresh</button>{ready&&<><Item key={revision}/><div style={{height:2600}}>Long content</div></>}</>}
createRoot(document.getElementById('root')!).render(<Mock><NavigationResume/><Page/></Mock>);""")
    proc=subprocess.Popen([str(ROOT/'node_modules/.bin/vite'),'--host','127.0.0.1','--port','4397','--strictPort'],cwd=t)
    try:
        for i in range(30):
            try:
                urlopen('http://127.0.0.1:4397/',timeout=2).close()
                break
            except OSError: time.sleep(1)
        else: raise RuntimeError('fixture server unavailable')
        with sync_playwright() as pw:
            browser=pw.webkit.launch() if os.environ.get('AC_BROWSER')=='webkit' else pw.chromium.launch(executable_path=os.environ.get('CHROMIUM') or None,args=['--no-sandbox'])
            for role in ('member','admin','owner'):
                page=browser.new_page(viewport={'width':390,'height':844}); errors=[]
                page.on('pageerror',lambda err:errors.append(str(err)))
                page.route('**/*',lambda route:route.continue_() if route.request.url.startswith('http://127.0.0.1:4397/') else route.abort())
                page.add_init_script(f"sessionStorage.setItem('fixture-role','{role}')")
                route='/account/?page=profile' if role=='member' else '/account/?page=admin&section=rewards'
                page.goto('http://127.0.0.1:4397'+route)
                page.get_by_role('button',name='Results').click()
                page.get_by_role('button',name='Toggle card').click()
                page.get_by_label('Private search').fill('private-fixture')
                expect(page.locator('#tab')).to_have_text('results');expect(page.locator('#card')).to_have_text('open')
                page.get_by_role('button',name='Refresh').click()
                expect(page.locator('#tab')).to_have_text('results');expect(page.locator('#card')).to_have_text('open')
                expect(page.get_by_label('Private search')).to_have_value('private-fixture')
                page.wait_for_function('!window.__fixturePending()')
                page.evaluate('window.scrollTo(0,1200)')
                page.wait_for_function('window.scrollY > 1000')
                page.wait_for_function("Object.keys(sessionStorage).filter(k=>k.endsWith(':position')).some(k=>JSON.parse(sessionStorage.getItem(k)).y>1000)")
                page.reload()
                expect(page.locator('#tab')).to_have_text('results');expect(page.locator('#card')).to_have_text('open')
                expect(page.get_by_label('Private search')).to_have_value('')
                page.wait_for_function('window.scrollY > 1000',timeout=15000)
                assert page.url.endswith(route)
                page.evaluate("""() => {let hidden=true;Object.defineProperty(document,'hidden',{configurable:true,get:()=>hidden});
                 document.dispatchEvent(new Event('visibilitychange'));window.scrollTo(0,0);hidden=false;
                 document.dispatchEvent(new Event('visibilitychange'));}""")
                page.wait_for_function('window.scrollY > 1000',timeout=15000)
                page.get_by_role('button',name='Logout').click()
                expect(page.locator('#tab')).to_have_text('overview');expect(page.locator('#card')).to_have_text('closed')
                page.get_by_role('button',name='Switch').click()
                expect(page.locator('#tab')).to_have_text('overview');expect(page.get_by_label('Private search')).to_have_value('')
                assert 'private-fixture' not in page.evaluate('JSON.stringify(sessionStorage)')
                assert not errors,errors
                print(f'PASS {role}: refresh, reload, foreground scroll, logout, account isolation')
                page.close()
            browser.close()
    finally:
        proc.terminate();proc.wait(timeout=10)
