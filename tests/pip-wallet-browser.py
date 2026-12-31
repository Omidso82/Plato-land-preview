"""Synthetic browser fixture for independent pip wallet. No production network."""
from pathlib import Path
import tempfile, shutil, subprocess, time, os
from urllib.request import urlopen
from playwright.sync_api import sync_playwright
ROOT=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='pip-wallet-') as tmp:
    t=Path(tmp); src=t/'src'; src.mkdir()
    shutil.copy(ROOT/'src/PipWallet.tsx',src/'PipWallet.tsx')
    (t/'node_modules').symlink_to(ROOT/'node_modules',target_is_directory=True)
    (t/'index.html').write_text('<html dir="rtl"><meta name="viewport" content="width=device-width, initial-scale=1"><div id="root"></div><script type="module" src="/src/main.tsx"></script></html>')
    (src/'main.tsx').write_text("import React from 'react';import {createRoot} from 'react-dom/client';import {PipWallet} from './PipWallet';createRoot(document.getElementById('root')!).render(<PipWallet owner={location.search.includes('owner=1')}/>);")
    (src/'supabase.ts').write_text("""let rows:any[]=location.search.includes('owner=1')?[{id:'r1',pip:2,status:'pending',created_at:'2026-12-31',name:'Fixture',plato_id:'TEST'}]:[];let available=5,reserved=0,spent=0;export const supabase={rpc:async(name:string,args:any)=>{let data:any;if(name==='rewards_pip_my_state')data={available,reserved,spent,earned:5,credits:[{id:'c',pip:5,credited_at:'2026-12-31'}],requests:rows};else if(name==='rewards_pip_owner_state')data={pending_count:rows.filter(r=>r.status==='pending').length,requests:rows};else if(name==='rewards_pip_request'){available-=args.p_pip;reserved+=args.p_pip;rows.push({id:'member1',pip:args.p_pip,status:'pending',created_at:'2026-12-31'});data='member1'}else if(name==='rewards_pip_owner_decide'){rows[0].status=args.p_target;rows[0].decision_note=args.p_note;data=null}else throw Error('unexpected RPC '+name);return {data,error:null}}};""")
    proc=subprocess.Popen([str(ROOT/'node_modules/.bin/vite'),'--host','127.0.0.1','--port','4397','--strictPort'],cwd=t)
    try:
        for i in range(30):
            try: urlopen('http://127.0.0.1:4397/',timeout=2).close();break
            except OSError: time.sleep(1)
        else: raise RuntimeError('fixture server unavailable')
        with sync_playwright() as p:
            b=p.chromium.launch(executable_path=os.environ.get('CHROMIUM') or None,args=['--no-sandbox'])
            for width in [320,390,768]:
                page=b.new_page(viewport={'width':width,'height':844})
                errors=[];page.on('pageerror',lambda e: errors.append(str(e)))
                page.route('**/*',lambda route: route.continue_() if route.request.url.startswith('http://127.0.0.1:4397/') else route.abort())
                page.goto('http://127.0.0.1:4397/')
                page.get_by_text('۵ پیپ',exact=True).first.wait_for()
                page.get_by_label('مقدار پیپ برای دریافت آیتم').fill('2')
                page.get_by_role('button',name='ثبت درخواست دریافت آیتم').click()
                page.get_by_text('۳ پیپ',exact=True).first.wait_for()
                assert page.get_by_text('۲ پیپ',exact=True).count()>=1
                assert not errors,errors
                page.goto('http://127.0.0.1:4397/?owner=1')
                page.get_by_text('Fixture',exact=False).wait_for()
                page.get_by_label('تصمیم').select_option('delivered')
                page.get_by_label('دلیل یا رسید تحویل').fill('Synthetic fixture')
                page.get_by_role('button',name='ثبت تصمیم').click()
                assert page.get_by_text('۱ درخواست در انتظار تحویل واقعی',exact=True).is_visible()
                page.get_by_label('در صورت تحویل، آیتم واقعاً در پلاتو داده شده است.').check()
                page.get_by_role('button',name='ثبت تصمیم').click()
                page.get_by_text('۰ درخواست در انتظار تحویل واقعی',exact=True).wait_for()
                assert not errors,errors
                print(f'PASS pip wallet mobile member and owner {width}px')
                page.close()
            b.close()
    finally:
        proc.terminate();proc.wait(timeout=10)
