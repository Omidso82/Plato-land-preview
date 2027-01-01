"""Loopback-only UI fixture, no real accounts, production requests or point changes."""
from pathlib import Path
import os, shutil, subprocess, tempfile, time
from urllib.request import urlopen
from playwright.sync_api import sync_playwright
ROOT=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='ac-browser-') as tmp:
    t=Path(tmp); src=t/'src'; src.mkdir()
    for name in ('AdminChallenge.tsx','adminChallenge.css','iranDate.ts','readPerformance.ts','challengeMatchGroups.ts','navigationResume.ts','navigationResumeState.js','navigationPosition.ts'):
        shutil.copy(ROOT/'src'/name,src/name)
    (t/'node_modules').symlink_to(ROOT/'node_modules',target_is_directory=True)
    (t/'index.html').write_text('''<!doctype html><html dir="rtl" lang="fa"><meta name="viewport" content="width=device-width,initial-scale=1"><body style="margin:0;background:#101112;color:#f0e5c7;font-family:Arial,sans-serif"><main style="padding:12px"><div id="root"></div></main><script type="module" src="/src/main.tsx"></script></body></html>''')
    (src/'main.tsx').write_text("""import React from 'react';import {createRoot} from 'react-dom/client';import {AdminChallengePlayer,AdminChallengeOwner} from './AdminChallenge';createRoot(document.getElementById('root')!).render(location.search.includes('owner=1')?<AdminChallengeOwner/>:<><AdminChallengePlayer home={!location.search.includes('standalone=1')}/><section id='fixture-competitions' style={{minHeight:'1400px'}}><h2>مسابقات فعال</h2><button type='button'>مشاهده مسابقه</button></section></>);""")
    (src/'AuthProfileContext.ts').write_text("""export function useAuthProfile(){return {userId:'fake',sessionStatus:'signed-in',authenticated:true,role:location.search.includes('owner=1')?'مالک کل':'مدیر مسابقات',roleLoading:false}}; export const useOptionalAuthProfile=useAuthProfile;""")
    (src/'supabase.ts').write_text("""const scenario=new URLSearchParams(location.search).get('reroll');const spinCalls:any[]=[];const acceptedTokens=new Map<string,string>();let reservations=0;let failOne=location.search.includes('retry=1');Object.assign(window,{fixtureSpinCalls:spinCalls,fixtureReservations:()=>reservations});let attempt=scenario?1:0,st=scenario==='started'?'started':scenario==='settled'?'settled':scenario==='expired'?'expired':'reserved',resultState='reserved',graceState=location.search.includes('grace=reserved')?'reserved':'started',granted=false;
const match=()=>({id:'m'+attempt,day:'2026-12-28',attempt,slot:attempt===1?2:4,game:attempt===1?'تانک':'دومینو',rules:'سه برد',state:st,member_name:'بازیکن نمونه',member_plato:'fixture1',admin_name:'ادمین نمونه',admin_plato:'fixture2',winner:null,score:null,points:0});
const ownerRows=Array.from({length:51},(_,i)=>({...match(),id:'owner-'+i,day:'2026-12-29',game:'دومینو',state:i===0?'submitted':'settled',admin_name:'ادمین الف',admin_plato:'alpha',member_name:'عضو '+i,member_plato:'Member'+i,winner:'admin',score:'3-1'})).concat([{...match(),id:'owner-last',day:'2026-12-28',game:'تانک',state:'settled',admin_name:'ادمین ب',admin_plato:'beta',member_name:'عضو قدیمی',member_plato:'Older',winner:'member',score:'2-1'}]);
const rpcFixture=async(name:string,args:any)=>{let data:any;if(name==='rewards_challenge_results_access')data=location.search.includes('operator=1');else if(name==='rewards_challenge_owner_result_operators')data=granted?[{id:'g1',plato_id:'fixture2',name:'ادمین نمونه',active:true}]:[];else if(name==='rewards_challenge_owner_result_grant'){granted=true;data=true}else if(name==='rewards_challenge_owner_result_revoke'){granted=false;data=true}else if(name==='rewards_challenge_results_state')data={day:'2026-12-29',selected_day:args.p_day||'2026-12-29',matches:args.p_day==='2026-12-28'?[{...match(),id:'grace',day:'2026-12-28',state:graceState,can_submit:['started','reserved'].includes(graceState),grace_active:['started','reserved'].includes(graceState),score:graceState==='settled'?'3-1':null,winner:graceState==='settled'?'member':null}]:[{...match(),id:'other',day:'2026-12-29',state:resultState,can_submit:resultState==='reserved',score:resultState==='settled'?'3-1':null,winner:resultState==='settled'?'member':null}]};else if(name==='rewards_challenge_results_submit'){if(args.p_match==='grace')graceState='settled';else resultState='settled';data='settled'}else if(name==='rewards_challenge_owner_state')data={settings:{enabled:false,admin_win_mode:'daily_win',monthly_prize_pip:10},day:'2026-12-29',month_start:'2026-12-22',month_end:'2027-01-20',admins:[],matches:ownerRows.slice(args.p_offset||0,(args.p_offset||0)+51),unresolved:[ownerRows[0]],admin_rank:[],member_rank:[],prizes:[]};else if(name.endsWith('_public'))data={enabled:scenario!=='closed',day:'2026-12-28',slots:[1,2,3,4,5]};else if(name.endsWith('_state'))data={enabled:scenario!=='closed',day:'2026-12-28',is_admin:scenario==='admin',slots:scenario==='capacity'?[]:attempt===1?[1,3,4,5]:[1,2,3,4,5],available:scenario==='zero'?0:scenario==='low'?1:scenario==='two'?2:attempt===2?8:10,today_match:attempt?match():null,member_matches:attempt?[match()]:[],admin_matches:[],streaks:[],prizes:[]};else if(name.endsWith('_spin')){const token=args.p_token;spinCalls.push({token,attempt:args.p_expected_attempt});if(!/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(token))throw Error('invalid UUID v4');if(acceptedTokens.has(token))data=acceptedTokens.get(token);else{attempt=args.p_expected_attempt;data='m'+attempt;acceptedTokens.set(token,data);reservations++;if(failOne){failOne=false;return {data:null,error:{message:'fixture lost response after reservation'}}}}}else if(name.endsWith('_action')){st='started';data=st};return {data,error:null}}; export const supabase={rpc:(name:string,args:any)=>{const promise=rpcFixture(name,args);return Object.assign(promise,{abortSignal:()=>promise})}};""")
    proc=subprocess.Popen([str(ROOT/'node_modules/.bin/vite'),'--host','127.0.0.1','--port','4389','--strictPort'],cwd=t)
    try:
        for i in range(30):
            try:
                urlopen('http://127.0.0.1:4389/',timeout=2).close()
                break
            except OSError: time.sleep(1)
        else: raise RuntimeError('fixture server unavailable')
        with sync_playwright() as p:
            b=p.webkit.launch() if os.environ.get('AC_BROWSER')=='webkit' else p.chromium.launch(executable_path=os.environ.get('CHROMIUM') or None,args=['--no-sandbox'])
            for width in [320,390,768,1280]:
                page=b.new_page(viewport={'width':width,'height':844}); errors=[]
                page.on('pageerror',lambda e: errors.append(str(e)))
                page.route('**/*',lambda route: route.continue_() if route.request.url.startswith('http://127.0.0.1:4389/') else route.abort())
                page.goto('http://127.0.0.1:4389/')
                def assert_rewards_and_circles(scope):
                    rewards=scope.locator('.ac-streak-rewards')
                    rewards.wait_for()
                    for text in ('۳ روز','۵ روز','۷ روز','۱ پیپ','مجموع ۲ پیپ','مجموع ۵ پیپ'):
                        assert rewards.get_by_text(text,exact=True).is_visible(), (width,text)
                    for selector in ('.ac-wheel-frame','.ac-wheel-viewport','.ac-wheel','.ac-wheel-hub'):
                        box=scope.locator(selector).bounding_box()
                        assert box and abs(box['width']-box['height'])<=1, (width,selector,box)
                    assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'),width
                page.locator('.ac-wheel-number').nth(4).wait_for()
                assert page.get_by_text('مسئول ثبت نتایج گردونه',exact=True).count()==0
                home=page.locator('#admin-challenge-home')
                home_wheel=home.locator('.ac-wheel-frame').bounding_box()
                assert home_wheel and 160<=home_wheel['width']<=201, (width,home_wheel)
                assert home.get_by_role('button',name='ورود به چالش').bounding_box()['height']>=44, width
                dialog=page.get_by_role('dialog',name='چالش ادمین‌ها')
                entry=home.get_by_role('button',name='ورود به چالش')
                assert_rewards_and_circles(home)
                intro=home.locator('.ac-intro')
                assert 'برد اعضا' in intro.inner_text() and 'برد ممبر' not in intro.inner_text()
                amount=intro.locator('strong bdi')
                assert amount.text_content()=='+۵' and amount.get_attribute('dir')=='ltr'
                assert amount.evaluate("""el => {
                    const [sign,digit]=el.children;
                    return sign.textContent==='+' && digit.textContent==='۵' &&
                      sign.getBoundingClientRect().right<=digit.getBoundingClientRect().left+0.5;
                }"""), (width,'plus must render left of digit')
                if width==390: page.screenshot(path='/tmp/admin-challenge-home-mobile.png',full_page=True)
                entry.scroll_into_view_if_needed()
                before=page.evaluate("({y:window.scrollY,top:document.getElementById('fixture-competitions').getBoundingClientRect().top,height:document.getElementById('admin-challenge-home').getBoundingClientRect().height})")
                entry.click()
                dialog.wait_for()
                dialog.get_by_role('button',name='چرخش رایگان امروز').wait_for()
                close=dialog.get_by_role('button',name='بستن پنجره چالش')
                assert close.is_visible()
                assert close.evaluate('(el) => document.activeElement===el')
                assert dialog.evaluate('(el) => el.open && el.matches(\':modal\')')
                assert abs(page.locator('#fixture-competitions').bounding_box()['y']-before['top'])<=2,width
                assert abs(home.bounding_box()['height']-before['height'])<=1,width
                assert page.evaluate("document.body.style.position==='fixed' && document.documentElement.style.overflow==='hidden'")
                assert_rewards_and_circles(dialog)
                wheel_rect=dialog.locator('.ac-wheel-frame').bounding_box()
                spin_rect=dialog.get_by_role('button',name='چرخش رایگان امروز').bounding_box()
                assert wheel_rect['y']+wheel_rect['height']<=spin_rect['y'], (width,wheel_rect,spin_rect)
                for _ in range(7):
                    page.keyboard.press('Tab')
                    assert dialog.evaluate('(el) => el.contains(document.activeElement) || document.activeElement===document.body')
                close.click()
                dialog.wait_for(state='hidden')
                assert entry.evaluate('(el) => document.activeElement===el')
                assert abs(page.evaluate('window.scrollY')-before['y'])<=2,width
                assert abs(page.locator('#fixture-competitions').bounding_box()['y']-before['top'])<=2,width
                assert page.evaluate("document.body.style.position === '' && document.documentElement.style.overflow === ''")
                entry.click()
                dialog.wait_for()
                page.keyboard.press('Escape')
                dialog.wait_for(state='hidden')
                assert entry.evaluate('(el) => document.activeElement===el')
                entry.click()
                dialog.wait_for()
                dialog.get_by_role('button',name='چرخش رایگان امروز').wait_for()
                assert_rewards_and_circles(dialog)
                print(f'PASS {width}px: native modal close/Escape, focus restoration, stable homepage and scroll lock')
                print(f'PASS {width}px: five-slot round home and expanded wheel, three cumulative prize tiers')
                page.get_by_role('button',name='چرخش رایگان امروز').click()
                page.get_by_text('تانک · شماره',exact=False).wait_for(timeout=6000)
                assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'),width
                reroll=page.get_by_role('button',name='چرخش مجدد گردونه (هزینه: ۲ امتیاز)')
                assert reroll.is_enabled()
                reroll.click()
                assert page.get_by_text('با تأیید چرخش مجدد، ۲ امتیاز از موجودی شما کم می‌شود',exact=False).is_visible()
                assert page.get_by_role('button',name='تأیید و کسر ۲ امتیاز').is_visible()
                close.click()
                dialog.wait_for(state='hidden')
                entry.click()
                dialog.wait_for()
                assert page.get_by_role('button',name='تأیید و کسر ۲ امتیاز').count()==0
                reroll.wait_for()
                assert reroll.is_enabled()
                reroll.click()
                page.get_by_role('button',name='انصراف').click()
                assert reroll.is_enabled()
                assert page.get_by_text('تانک · شماره',exact=False).is_visible()
                assert page.locator('.ac-row').filter(has_text='امتیاز قابل‌استفاده').get_by_text('۱۰',exact=True).is_visible()
                reroll.click()
                page.get_by_role('button',name='تأیید و کسر ۲ امتیاز').click()
                page.get_by_text('دومینو · شماره',exact=False).wait_for(timeout=6000)
                assert reroll.is_visible() and reroll.is_disabled()
                page.get_by_text('فرصت چرخش مجدد امروز مصرف شده است.',exact=True).wait_for()
                assert page.locator('.ac-row').filter(has_text='امتیاز قابل‌استفاده').get_by_text('۸',exact=True).is_visible()
                assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'),width
                assert page.get_by_text('۷ دی ۱۴۰۵',exact=False).count() or page.get_by_text('۸ دی ۱۴۰۵',exact=False).count(), 'Persian date missing'
                body=dialog.locator('.ac-dialog-body')
                body.evaluate('(el) => {el.scrollTop=el.scrollHeight}')
                assert close.is_visible() and close.bounding_box()['y']>=0
                if width==390: page.screenshot(path='/tmp/admin-challenge-mobile.png',full_page=False)
                close.click()
                dialog.wait_for(state='hidden')
                assert abs(page.locator('#fixture-competitions').bounding_box()['y']-before['top'])<=2,width
                entry.click()
                dialog.wait_for()
                assert page.get_by_text('دومینو · شماره',exact=False).is_visible()
                assert reroll.is_disabled()
                page.get_by_text('برای هماهنگی بازی، به ادمین بالا',exact=False).first.wait_for()
                assert page.get_by_role('button',name='شروع بازی و قفل چرخش').count()==0
                assert page.get_by_role('button',name='تأیید نتیجه',exact=True).count()==0
                assert page.get_by_role('button',name='اعتراض به نتیجه').count()==0
                assert page.get_by_role('button',name='ثبت نتیجه',exact=True).count()==0
                assert not errors,errors
                print(f'PASS {width}px: spin, reroll, contact admin, no member result actions')
                for scenario, reason in [('zero','برای چرخش مجدد حداقل ۲ امتیاز قابل‌استفاده لازم است.'),('low','برای چرخش مجدد حداقل ۲ امتیاز قابل‌استفاده لازم است.'),('capacity','ظرفیت حریف جایگزین تکمیل شده است.'),('started','شروع بازی ثبت شده است و دیگر نمی‌توانید حریف را تغییر دهید.'),('settled','نتیجه بازی ثبت شده است و حریف قابل تغییر نیست.'),('expired','مهلت تعویض این بازی پایان یافته است.'),('closed','چالش فعلاً بسته است.')]:
                    page.evaluate('sessionStorage.clear()')
                    page.goto('http://127.0.0.1:4389/?reroll='+scenario)
                    page.get_by_role('button',name='ورود به چالش').click()
                    button=page.get_by_role('button',name='چرخش مجدد گردونه (هزینه: ۲ امتیاز)')
                    button.wait_for()
                    assert button.is_disabled(), (width,scenario)
                    assert page.get_by_text(reason,exact=True).is_visible(), (width,scenario)
                    assert button.get_attribute('aria-describedby')=='ac-home-reroll-reason'
                    assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'), (width,scenario)
                    assert page.get_by_role('button',name='تأیید و کسر ۲ امتیاز').count()==0
                page.evaluate('sessionStorage.clear()')
                page.goto('http://127.0.0.1:4389/?reroll=two')
                page.get_by_role('button',name='ورود به چالش').click()
                button=page.get_by_role('button',name='چرخش مجدد گردونه (هزینه: ۲ امتیاز)')
                button.wait_for()
                assert button.is_enabled()
                page.evaluate('sessionStorage.clear()')
                page.goto('http://127.0.0.1:4389/?reroll=admin')
                page.get_by_role('button',name='ورود به چالش').click()
                page.get_by_text('بازی‌های من به‌عنوان ادمین').wait_for()
                assert page.get_by_role('button',name='چرخش مجدد گردونه (هزینه: ۲ امتیاز)').count()==0
                assert not errors,errors
                print(f'PASS {width}px: visible reroll reasons, cancel, sufficient balance and admin exclusion')
                page.evaluate('sessionStorage.clear()')
                page.goto('http://127.0.0.1:4389/?standalone=1')
                page.locator('#admin-challenge').get_by_role('button',name='چرخش رایگان امروز').wait_for()
                assert page.locator('dialog').count()==0
                print(f'PASS {width}px: standalone club player view stays inline')
                page.evaluate('sessionStorage.clear()')
                page.goto('http://127.0.0.1:4389/?owner=1')
                page.get_by_role('button',name='تنظیمات',exact=True).click()
                page.get_by_text('قانون امتیاز ادمین',exact=True).wait_for()
                assert page.get_by_label('جایزه ماهانه ادمین',exact=False).input_value()=='10'
                assert page.get_by_label('فعال‌سازی گردونه').is_checked()==False
                assert page.locator('select').count()==0
                assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'),width
                assert not errors,errors
                print(f'PASS {width}px: fixed daily admin policy, 10-pip default, wheel disabled')
                page.get_by_role('button',name='بازی‌ها و نتایج',exact=True).click()
                games=page.locator('.ac-owner-games')
                games.wait_for()
                assert games.locator('.ac-match-group[open]').count()==0
                assert games.locator('.ac-group-review .ac-group-count').inner_text()=='۱'
                assert games.locator('.ac-group-settled .ac-group-count').inner_text()=='۴۹'
                games.get_by_label('ادمین',exact=True).select_option('alpha')
                games.get_by_label('نام یا Plato ID').fill('@Member1')
                games.locator('.ac-group-settled > summary').click()
                card=games.locator('.ac-group-settled .ac-owner-match-details').first
                assert card.get_by_text('ادمین',exact=True).is_visible()
                assert card.get_by_text('عضو',exact=True).is_visible()
                card.locator('summary').first.click()
                assert card.get_by_text('قوانین بازی',exact=True).is_visible()
                card.locator('summary').first.click()
                assert not card.get_by_text('قوانین بازی',exact=True).is_visible()
                games.get_by_role('button',name='پاک کردن فیلترها').click()
                games.get_by_role('button',name='دریافت ۵۰ بازی بعدی').click()
                games.get_by_text('همه صفحات دوره دریافت شده‌اند.',exact=False).wait_for()
                games.get_by_label('ادمین',exact=True).select_option('beta')
                games.get_by_label('نوع بازی',exact=True).select_option('تانک')
                games.get_by_label('تاریخ بازی',exact=True).select_option('2026-12-28')
                games.get_by_label('وضعیت',exact=True).select_option('settled')
                assert games.locator('.ac-group-settled .ac-group-count').inner_text()=='۱'
                assert games.locator('.ac-group-settled .ac-owner-match-details').count()==1
                assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'),width
                assert not errors,errors
                print(f'PASS {width}px: owner status groups, role labels, collapse, combined filters and later page')
                page.get_by_role('button',name='مدیریت دسترسی‌ها',exact=True).click()
                page.get_by_label('Plato ID مسئول').fill('fixture2')
                page.get_by_role('button',name='اعطای دسترسی ثبت نتایج').click()
                page.get_by_role('button',name='لغو دسترسی',exact=True).wait_for()
                page.get_by_role('button',name='لغو دسترسی',exact=True).click()
                page.get_by_role('button',name='تأیید لغو دسترسی').click()
                page.get_by_text('هنوز مسئول ثبت نتایج تعیین نشده است.').wait_for()
                page.evaluate('sessionStorage.clear()')
                page.goto('http://127.0.0.1:4389/?operator=1')
                page.get_by_role('button',name='ورود به چالش').click()
                page.get_by_text('مسئول ثبت نتایج گردونه',exact=True).click()
                panel=page.locator('details.ac-match').filter(has_text='ثبت نتایج تمام بازی‌های گردونه')
                panel.get_by_role('button',name='ثبت نتیجه',exact=True).click()
                panel.get_by_label('نتیجه بازی').fill('3-1')
                panel.get_by_role('button',name='ثبت قطعی نتیجه').click()
                panel.get_by_text('نتیجه قطعی',exact=True).wait_for()
                assert panel.get_by_role('button',name='ثبت نتیجه',exact=True).count()==0
                assert panel.get_by_role('button',name='شروع بازی و قفل چرخش').count()==0
                assert panel.get_by_role('button',name='تأیید نتیجه',exact=True).count()==0
                assert panel.get_by_text('ابطال بازی',exact=True).count()==0
                assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'),width
                assert not errors,errors
                print(f'PASS {width}px: owner grant/revoke and delegated submission with immediate finalization')
                panel.get_by_role('button',name='روز قبل',exact=True).click()
                panel.get_by_text('بازی روز قبل؛ ثبت نتیجه تا ساعت ۲ بامداد به وقت ایران.',exact=False).wait_for()
                panel.get_by_role('button',name='ثبت نتیجه',exact=True).click()
                panel.get_by_label('نتیجه بازی').fill('3-1')
                panel.get_by_role('button',name='ثبت قطعی نتیجه').click()
                panel.get_by_text('نتیجه قطعی',exact=True).wait_for()
                assert panel.get_by_role('button',name='ثبت نتیجه',exact=True).count()==0
                print(f'PASS {width}px: previous-day grace visible and immediately finalizable')
                page.evaluate('sessionStorage.clear()')
                page.goto('http://127.0.0.1:4389/?operator=1&grace=reserved')
                page.get_by_role('button',name='ورود به چالش').click()
                page.get_by_text('مسئول ثبت نتایج گردونه',exact=True).click()
                panel=page.locator('details.ac-match').filter(has_text='ثبت نتایج تمام بازی‌های گردونه')
                panel.get_by_role('button',name='روز قبل',exact=True).click()
                panel.get_by_text('بازی روز قبل؛ ثبت نتیجه تا ساعت ۲ بامداد به وقت ایران.',exact=False).wait_for()
                panel.get_by_text('در انتظار هماهنگی',exact=True).wait_for()
                panel.get_by_role('button',name='ثبت نتیجه',exact=True).click()
                panel.get_by_label('نتیجه بازی').fill('3-1')
                panel.get_by_role('button',name='ثبت قطعی نتیجه').click()
                panel.get_by_text('نتیجه قطعی',exact=True).wait_for()
                assert panel.get_by_role('button',name='ثبت نتیجه',exact=True).count()==0
                print(f'PASS {width}px: unstarted reservation grace finalizes without player confirmation')

                page.close()
            # Emulate missing APIs from older mobile WebViews. No real accounts or network.
            # The baseline fails with a zero-height wheel when aspect-ratio is disabled and
            # never calls the spin RPC when randomUUID is removed.
            for width in [320,390]:
                page=b.new_page(viewport={'width':width,'height':650})
                errors=[]
                page.on('pageerror',lambda e: errors.append(str(e)))
                page.route('**/*',lambda route: route.continue_() if route.request.url.startswith('http://127.0.0.1:4389/') else route.abort())
                page.add_init_script("""Object.defineProperty(window.crypto,'randomUUID',{value:undefined,configurable:true});
                Object.defineProperty(HTMLDialogElement.prototype,'showModal',{value:undefined,configurable:true});
                Object.defineProperty(HTMLDialogElement.prototype,'close',{value:undefined,configurable:true});
                """)
                page.goto('http://127.0.0.1:4389/?retry=1')
                page.add_style_tag(content='.ac-wheel-frame,.ac-wheel-hub{aspect-ratio:auto!important}')
                entry=page.get_by_role('button',name='ورود به چالش')
                entry.click()
                dialog=page.get_by_role('dialog',name='چالش ادمین‌ها')
                dialog.wait_for()
                close=dialog.get_by_role('button',name='بستن پنجره چالش')
                spin=dialog.get_by_role('button',name='چرخش رایگان امروز')
                spin.wait_for()
                assert dialog.get_attribute('data-fallback-open') is not None
                assert page.locator('.ac-dialog-fallback-backdrop').is_visible()
                assert close.evaluate('(el) => document.activeElement===el')
                for target in [page.locator('#admin-challenge-home'),dialog]:
                    # Home is below an overlay but still has its original layout.
                    for selector in ('.ac-wheel-frame','.ac-wheel-viewport','.ac-wheel','.ac-wheel-hub'):
                        rect=target.locator(selector).bounding_box()
                        assert rect and rect['width']>20 and abs(rect['width']-rect['height'])<=1,(width,selector,rect)
                    assert target.locator('.ac-wheel-number').count()==5
                for _ in range(10):
                    page.keyboard.press('Tab')
                    assert dialog.evaluate('(el) => el.contains(document.activeElement)')
                page.keyboard.press('Escape')
                dialog.wait_for(state='hidden')
                assert entry.evaluate('(el) => document.activeElement===el')
                assert not page.locator('.ac-dialog-fallback-backdrop').is_visible()
                entry.click()
                spin.wait_for()
                spin.click()
                dialog.get_by_role('alert').wait_for()
                assert page.evaluate('window.fixtureSpinCalls.length')==1
                assert page.evaluate('window.fixtureReservations()')==1
                spin.click()
                dialog.get_by_text('تانک · شماره',exact=False).wait_for(timeout=6000)
                assert dialog.get_by_role('alert').count()==0
                assert page.evaluate('window.fixtureSpinCalls.length')==2
                assert page.evaluate('window.fixtureSpinCalls[0].token===window.fixtureSpinCalls[1].token')
                assert page.evaluate('window.fixtureReservations()')==1
                assert dialog.locator('.ac-row').filter(has_text='امتیاز قابل‌استفاده').get_by_text('۱۰',exact=True).is_visible()
                dialog.get_by_role('button',name='چرخش مجدد گردونه (هزینه: ۲ امتیاز)').click()
                dialog.get_by_role('button',name='تأیید و کسر ۲ امتیاز').click()
                dialog.get_by_text('دومینو · شماره',exact=False).wait_for(timeout=6000)
                assert page.evaluate('window.fixtureReservations()')==2
                assert page.evaluate('window.fixtureSpinCalls[2].token!==window.fixtureSpinCalls[1].token')
                assert dialog.locator('.ac-row').filter(has_text='امتیاز قابل‌استفاده').get_by_text('۸',exact=True).is_visible()
                close.click()
                dialog.wait_for(state='hidden')
                assert entry.evaluate('(el) => document.activeElement===el')
                assert page.evaluate("document.body.style.position === '' && document.documentElement.style.overflow === ''")
                assert not errors,errors
                print(f'LEGACY_WHEEL_PASS {width}px: square without aspect-ratio, secure UUID without randomUUID, idempotent retry, exact reroll cost, fallback modal focus and Escape')
                page.close()
            b.close()
    finally:
        proc.terminate();proc.wait(timeout=10)
