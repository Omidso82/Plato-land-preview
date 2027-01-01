import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {access,mkdtemp,rm,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {setTimeout as delay} from 'node:timers/promises';
import {createServer} from 'vite';

const chromePath=await (async()=>{for(const path of ['/usr/bin/google-chrome','/usr/bin/google-chrome-stable','/opt/google/chrome/chrome','/usr/bin/chromium'])try{await access(path);return path}catch{}throw Error('Chrome unavailable')})();
const profile=await mkdtemp(join(tmpdir(),'cm108-browser-'));
const html='cm108-player-fixture.html',fixture='src/cm108-player-fixture.tsx';
let server,chrome,session,seq=0,buf='',createdHtml=false,createdFixture=false;
const pending=new Map();
const source="import React from 'react';\nimport {createRoot} from 'react-dom/client';\nimport './styles.css'; import './typography-overrides.css'; import './vazirmatn-local.css';\nconst params=new URLSearchParams(location.search); const kind=params.get('kind')||'unverified';\nconst openingKind=['opening-member','opening-owner','king-operator','king-focus'].includes(kind); let homeVisible=true;\nconst entrantA={id:'a',name:'Synthetic',plato:'Synthetic-ID',mine:kind==='opening-member'}, entrantB={id:'b',name:'Opponent',plato:'OPP-01_'+('LongIdentifier'.repeat(7)),mine:false};\nconst calls:any[]=[]; (window as any).__cm108Calls=calls; const external:any[]=[]; (window as any).__cm108External=external;\nconst nativeFetch=window.fetch.bind(window); window.fetch=async (input,init)=>{const u=new URL(typeof input==='string'?input:input instanceof URL?input.href:input.url,location.href);if(u.origin!==location.origin){external.push(u.origin);throw Error('External requests forbidden');}return nativeFetch(input,init);};\nconst [{supabase},{default:RewardsH19}]=await Promise.all([import('./supabase'),import('./RewardsH19')]);\nif(!supabase)throw Error('Synthetic client missing');\n(supabase.auth as any).getUser=async()=>({data:{user:{id:'synthetic-member'}},error:null});\nconst longHistory=Array.from({length:17},(_,i)=>({transaction_id:'long-'+i,earned:i===1?0:10,available_change:i===1?-20:10,reserved_change:0,spent_change:0,created_at:new Date(Date.UTC(2026,11,20-i,12)).toISOString(),reason_key:i===1?'tournament_no_show':'daily_activity',source_key:i===1?'tournament':i%2?'telegram':'scanner',event_title:'رویداد آزمایشی '+i,event_note:'دلیل آزمایشی '+i,event_date:new Date(Date.UTC(2026,11,20-i)).toISOString().slice(0,10)}));\nconst reward='a1111111-1111-4111-8111-111111111111', stockless='b2222222-2222-4222-8222-222222222222';\nconst rpcFixture=async(name:string,args:any={})=>{calls.push({name,args});const data:Record<string,unknown>={\ncurrent_user_role:(kind==='admin-owner'||kind==='opening-owner')?'owner':kind==='admin-delegate'?'tournament_admin':'member',\nrewards_king_state:{enabled:kind==='crown-member',capacity:5,rules:'',win_min:5,win_max:7,day:'2027-01-01',king:kind==='crown-member'?{id:'k01',name:'Synthetic crown',plato:'CROWN-01',started:'2027-01-01T00:00:00Z',mine:false,defenses:0}:null,tomorrow_count:0,my_request:null,next:null,queue:[],history:[],ranking:[]},\nrewards_king_opening_state:{status:openingKind?'playing':kind==='crown-member'?'complete':'draft',match_day:'2027-01-01',capacity:6,rounds:openingKind?2:null,drawn_at:openingKind?'2027-01-01T00:00:00Z':null,visible:true,count:openingKind?3:0,mine:kind==='opening-member',can_join:false,entries:openingKind?[entrantA,entrantB]:[],matches:openingKind?[{id:'m1',round:1,position:1,state:'ready',revision:0,a:entrantA,b:entrantB,winner:null,score_a:null,score_b:null},{id:'m2',round:1,position:2,state:'bye',revision:0,a:{id:'c',name:'Third',plato:'THIRD',mine:false},b:null,winner:'c',score_a:null,score_b:null},{id:'m3',round:2,position:1,state:'waiting',revision:0,a:null,b:{id:'c',name:'Third',plato:'THIRD',mine:false},winner:null,score_a:null,score_b:null}]:[],daily:[]},\nrewards_king_opening_config:null,rewards_king_home_visibility:homeVisible,\nrewards_king_results_access:kind==='king-operator',rewards_king_results_grants:[],\nplato_king_public_summary:kind==='king-hidden'?null:{visible:true,status:'open',match_day:'2027-01-02',opening_capacity:6,opening_count:1,can_join:true,enabled:false,day:'2027-01-01',daily_capacity:5,tomorrow_count:0,king_name:null},\nrewards_king_rewards_state:{policy:{approved:false,payments_enabled:false,capture:20,defense:10,three:10,seven:25,fifteen:50,thirty:100},pending:[],paid:[]},\nrewards_my_status_h38:[{mode:kind==='paused'?'paused':'active',membership_status:'active',identity_status:kind==='unverified'?'unverified':'verified',verified_plato_id:kind==='unverified'?null:'Synthetic-ID'}],\nrewards_my_wallet:[{lifetime_earned:1000,available:kind==='insufficient'?0:900,reserved:50,spent:50,private_debug:'never show'}],\nrewards_catalog_list:[{reward_id:reward,name:'۱۰۰۰ سکه پلاتو',description:'دریافت 1000 سکه پلاتو با 100 امتیاز',image_ref:null,points_required:100,stock_remaining:20,private_debug:'never show'},{reward_id:stockless,name:'۵۰ پیپ پلاتو',description:'جایزه آزمایشی',image_ref:null,points_required:870,stock_remaining:0}],\nrewards_my_requests:kind==='unverified'?[]:[{request_id:'c3333333-3333-4333-8333-333333333333',reward_name:'۱۰۰۰ سکه پلاتو',status:'pending',points:100,created_at:'2026-12-20T12:00:00Z',delivered_at:null}],\nrewards_my_history:kind==='unverified'?[]:[{transaction_id:'d4444444-4444-4444-8444-444444444444',earned:100,available_change:-50,reserved_change:50,spent_change:0,created_at:'2026-12-20T12:00:00Z'}],\nrewards_request_reward:'ok',\nrewards_manager_capabilities:['settings.manage','identity.verify','rules.manage','budget.manage','catalog.manage','requests.review','requests.deliver','activity.review','audit.view'].map(permission_key=>({permission_key})),\nrewards_manager_jobs:[],rewards_manager_launch_readiness:[{check_key:'daily_activity_rule_missing',ready:true,detail:'قانون روزانه معتبر است.'},{check_key:'membership_tiers_missing',ready:true,detail:'سطح عضویت فعال وجود دارد.'},{check_key:'active_reward_missing',ready:true,detail:'جایزه فعال وجود دارد.'},{check_key:'reward_stock_invalid',ready:true,detail:'موجودی معتبر است.'},{check_key:'reward_budget_missing',ready:true,detail:'بودجه آماده است.'},{check_key:'club_mode',ready:false,detail:'برای راه‌اندازی ابتدا باشگاه را متوقف کنید.'}],\nrewards_manager_rules:[{rule_id:'a1111111-1111-4111-8111-111111111111',version_id:'b2222222-2222-4222-8222-222222222222',rule_key:'daily_activity',enabled:true,version:3,points:10,daily_cap:10,weekly_cap:70,monthly_cap:310,effective_from:'2026-12-11T00:00:00Z',effective_until:null},...['tournament_registration','profile_photo','tournament_no_show','tournament_withdrawal'].map((rule_key,i)=>({rule_id:'rule-'+i,version_id:'version-'+i,rule_key,enabled:true,version:1,points:[10,20,20,50][i],effective_until:null}))],\nrewards_cm113_registration_queue:[],rewards_cm113_penalty_queue:[],rewards_manager_budgets:[],rewards_manager_catalog:[],rewards_manage_requests:[],rewards_delivery_queue:[],rewards_manager_reviews:[],rewards_manager_report_reconciliation:[],rewards_manager_members_h38:Array.from({length:12},(_,i)=>({player_id:'a1111111-1111-4111-8111-1111111111'+String(i).padStart(2,'0'),display_name:'عضو '+i,verified_plato_id:'ID-'+i,member_status:'active',identity_status:'verified',available:10,auth_user_id:'b2222222-2222-4222-8222-222222222222',created_at:'2026-12-20T12:00:00Z'})),rewards_manager_identity_queue:[],rewards_manager_tiers:[],rewards_manager_security_audit:[]};\nif(name==='rewards_king_set_home_visibility'){homeVisible=args.p_visible;return {data:homeVisible,error:null};}if(name==='rewards_manager_members_h38')return {data:data.rewards_manager_members_h38.slice(args.p_offset,args.p_offset+args.p_limit),error:null};if(name==='rewards_cm115_owner_member_history')return {data:longHistory.slice(args.p_offset,args.p_offset+args.p_limit),error:null};if(name==='rewards_my_history_v2'){if(kind==='long-history')return {data:longHistory.slice(args.p_offset,args.p_offset+args.p_limit),error:null};if(kind==='legacy')return {data:null,error:{code:'PGRST202',message:'Function not found'}};return {data:(data.rewards_my_history as any[]).map(r=>({...r,reason_key:'daily_activity',source_key:'scanner',private_debug:'never show'})),error:null};}if(!(name in data))throw Error('Unexpected RPC '+name);return {data:data[name],error:null};};\n(supabase as any).rpc=(name:string,args:any={})=>{const promise=rpcFixture(name,args);return Object.assign(promise,{abortSignal:()=>promise})};\n\nif(kind==='king-home'||kind==='king-hidden'){\n const [{default:KingHomeCard},{TournamentDirectoryEntry}]=await Promise.all([import('./KingHomeCard'),import('./PublicTournamentDirectory')]);await import('./homeArena.css');\n createRoot(document.getElementById('root')!).render(<main dir='rtl'><section className='home-arena'><div className='arena-grid'><KingHomeCard/><section className='arena-tile' id='admin-challenge-home'><h2>گردونه پلاتولند</h2><button className='gold-button'>ورود به چالش</button></section><dialog id='admin-challenge-dialog'/></div></section><TournamentDirectoryEntry entries={[{id:'one',title:'Active fixture',game:'Backgammon',state:'active',href:'/active'},{id:'old',title:'Archive fixture',game:'Backgammon',state:'archive',href:'/old'}]} activePending={false} separateArchive betweenContent={<div id='fixture-poll'>Poll</div>}/></main>);\n}else if(kind.startsWith('adaptive-')){\n const [{default:AdaptiveTournamentAdmin},{footballTournamentRulePreset}]=await Promise.all([import('./AdaptiveTournamentAdmin'),import('./tournamentRulePresets')]);\n const owner=kind==='adaptive-owner'||kind==='adaptive-team',schedule=kind==='adaptive-schedule',canWithdraw=owner||kind==='adaptive-remove';\n const event={id:'synthetic-event',title:'مسابقه آزمایشی',status:'published'};\n const base=footballTournamentRulePreset();\n const roster=[{id:'one',player_id:'p1',display_name:'نام متفاوت',plato_id:'ExAcT-01',status:'approved',is_reserve:false,reserve_position:null,eligible:true},{id:'two',player_id:'p2',display_name:'بازیکن ذخیره',plato_id:'Reserve-ID_02',status:'pending',is_reserve:true,reserve_position:1,eligible:true}];\n const team=kind==='adaptive-team';\n const snapshot={event,owner,permissions:owner?['registrations','groups','schedule','results']:schedule?['schedule']:['registrations'],rules:team?{...base,capacity_unit:'teams',team:{size:2,mode:'shared',roster_changes:'locked'}}:base,registrationOpen:true,rosterLocked:false,publicBracket:false,capacityManagement:{capacity:32,occupied:16,reserves:3,canEdit:owner,canWithdraw},...(schedule?{}:{roster:team?roster.slice(0,1):roster}),...(team?{teams:[{registrationId:'one',playerId:'p1',name:'تیم آزمایشی',members:[{name:'نام کاپیتان',platoId:'CAP-01',captain:true},{name:'نام عضو',platoId:'Team-MiXeD_02',captain:false}]}]}:{})};\n const strictFetch=window.fetch;\n window.fetch=async (input,init)=>{const u=new URL(typeof input==='string'?input:input instanceof URL?input.href:input.url,location.href);if(u.origin==='https://cm108-synthetic.invalid'&&u.pathname.endsWith('/adaptive-tournament')){\n   const method=init?.method??'GET';calls.push({name:'adaptive',url:u.pathname,method});if(method!=='GET')throw Error('No mutation allowed');\n   const data=u.searchParams.has('id')?snapshot:{events:[event],owner,series:[],readOnly:false};\n   return Response.json(data);\n }return strictFetch(input,init);};\n const getToken=async()=> 'synthetic-only';\n createRoot(document.getElementById('root')!).render(<AdaptiveTournamentAdmin getToken={getToken}/>);\n}else if(kind==='admin-owner'||kind==='admin-delegate'||kind==='crown-member'||kind==='club-isolation'||openingKind){\n const {AuthProfileProvider}=await import('./AuthProfileContext');\n const fakeUser={id:'synthetic-member',email:'synthetic@example.invalid',user_metadata:{display_name:'Synthetic',plato_id:'Synthetic-ID'}};\n (supabase.auth as any).onAuthStateChange=(cb:any)=>{queueMicrotask(()=>cb('INITIAL_SESSION',{user:fakeUser,access_token:'synthetic-only'}));return {data:{subscription:{unsubscribe(){}}}}};\n (supabase as any).from=(table:string)=>{if(table!=='profiles')throw Error('Unexpected table '+table);const q:any={select:()=>q,eq:()=>q,abortSignal:()=>q,maybeSingle:async()=>({data:{display_name:'Synthetic',plato_id:'Synthetic-ID',avatar_url:null},error:null})};return q};\n createRoot(document.getElementById('root')!).render(<AuthProfileProvider><div className='app-shell'><main className='page inner-page narrow-page'><RewardsH19 userId='synthetic-member' mode={kind==='crown-member'||kind==='opening-member'||kind==='king-operator'||kind==='king-focus'||kind==='club-isolation'?'player':'admin'}/></main></div></AuthProfileProvider>);\n}else createRoot(document.getElementById('root')!).render(<div className='app-shell'><main className='page inner-page narrow-page'><RewardsH19 userId='synthetic-member' mode={kind==='admin'?'admin':'player'}/></main></div>);";
function cdp(method,params={},sid){return new Promise((resolve,reject)=>{const id=++seq;const timeout=setTimeout(()=>{pending.delete(id);reject(Error('CDP timeout '+method))},15000);pending.set(id,{resolve:x=>{clearTimeout(timeout);resolve(x)},reject:e=>{clearTimeout(timeout);reject(e)}});chrome.stdio[3].write(JSON.stringify({id,method,params,...(sid?{sessionId:sid}:{})})+'\0')})}
async function ev(expression){const r=await cdp('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true},session);if(r.exceptionDetails)throw Error(r.exceptionDetails.text);return r.result.value}
async function waitFor(expression){for(let i=0;i<100;i++){try{if(await ev(expression))return}catch{}await delay(100)}throw Error('Missing UI: '+expression+'; '+JSON.stringify(await ev('({url:location.href,text:document.body?.innerText?.slice(0,500)})')))}
async function navigate(kind){await cdp('Page.navigate',{url:'http://127.0.0.1:4191/'+html+'?kind='+kind},session);await waitFor('document.querySelectorAll(".rp-reward").length===2');}
try{
 await writeFile(html,'<!doctype html><html lang="fa"><meta name="viewport" content="width=device-width, initial-scale=1"><div id="root"></div><script type="module" src="/'+fixture+'"></script></html>',{flag:'wx'});createdHtml=true;
 await writeFile(fixture,source,{flag:'wx'});createdFixture=true;
 process.env.VITE_P07_PREDICTIONS='true';process.env.VITE_P08_API_TRANSPORT='supabase';
 process.env.VITE_SUPABASE_URL='https://cm108-synthetic.invalid';process.env.VITE_SUPABASE_PUBLISHABLE_KEY='sb_publishable_cm108_synthetic_only';
 server=await createServer({server:{host:'127.0.0.1',port:4191,strictPort:true}});await server.listen();
 chrome=spawn(chromePath,['--headless=new','--no-sandbox','--disable-gpu','--disable-dev-shm-usage','--remote-debugging-pipe','--user-data-dir='+profile,'about:blank'],{stdio:['ignore','ignore','ignore','pipe','pipe']});
 chrome.stdio[4].setEncoding('utf8');chrome.stdio[4].on('data',c=>{buf+=c;let n;while((n=buf.indexOf('\0'))>=0){const raw=buf.slice(0,n);buf=buf.slice(n+1);if(!raw)continue;const x=JSON.parse(raw),p=pending.get(x.id);if(x.method==='Runtime.exceptionThrown')console.error('BROWSER_EXCEPTION',x.params.exceptionDetails.exception?.description??x.params.exceptionDetails.text);if(p){pending.delete(x.id);x.error?p.reject(Error(x.error.message)):p.resolve(x.result)}}});
 const t=await cdp('Target.createTarget',{url:'about:blank'});session=(await cdp('Target.attachToTarget',{targetId:t.targetId,flatten:true})).sessionId;
 await cdp('Page.enable',{},session);await cdp('Runtime.enable',{},session);
 // Each scenario is an independent synthetic account/page; preserve state within scenario refreshes.
 await cdp('Page.addScriptToEvaluateOnNewDocument',{source:"try{for(const k of Object.keys(sessionStorage))if(k.startsWith('plato.navigation.v1:'))sessionStorage.removeItem(k)}catch{}"},session);
 await cdp('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true,screenWidth:390,screenHeight:844},session);

 const clean='!/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i.test(document.querySelector(".rp-page").innerText)&&!document.querySelector(".rp-page").innerText.includes("never show")&&!document.querySelector(".rp-page").innerText.includes("شناسه جایزه")';
 const fit='document.documentElement.scrollWidth<=document.documentElement.clientWidth&&[...document.querySelectorAll(".rp-page,.rp-section,.rp-reward,.rp-metric,.rp-record,.rp-primary,.rp-identity-form input")].every(e=>{const r=e.getBoundingClientRect();return r.left>=-1&&r.right<=innerWidth+1&&e.scrollWidth<=e.clientWidth+2})';
 for(const width of [320,390,430,900]){
  await cdp('Emulation.setDeviceMetricsOverride',{width,height:844,deviceScaleFactor:1,mobile:width<700,screenWidth:width,screenHeight:844},session);
  await navigate('unverified');
  assert.equal(await ev(clean),true,'internal ids leaked');
  assert.equal(await ev(fit),true,'overflow '+width);
  assert.equal(await ev('document.querySelectorAll(".rp-wallet .rp-metric").length'),4);
  assert.equal(await ev('document.querySelector(".rp-metric-main strong").textContent'), '۹۰۰');
  assert.equal(await ev('document.querySelector(".rp-back").getAttribute("href")'),'/account/');
  assert.equal(await ev('document.querySelector(".rp-reward h3").textContent'),'۱۰۰۰ سکه پلاتو');
  assert.equal(await ev('document.querySelector(".rp-description").textContent.includes("۱۰۰۰")'),true);
  assert.equal(await ev('[...document.querySelectorAll(".rp-reward button")].every(b=>b.disabled)'),true);
  assert.equal(await ev('document.querySelector(".rp-page").innerText.includes("هنوز درخواست جایزه‌ای ثبت نکرده‌اید")'),true);
 }
 await cdp('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true,screenWidth:390,screenHeight:844},session);
 await navigate('unverified');
 assert.equal(await ev('!document.querySelector(".rp-identity-form")&&!document.querySelector("#rp-plato-id")'),true);
 assert.equal(await ev('document.querySelector(".rp-identity a").getAttribute("href")'),'/account/');
 assert.equal(await ev('!window.__cm108Calls.some(x=>x.name==="rewards_request_identity_verification")'),true);
 assert.equal(await ev(clean),true);
 await navigate('insufficient');
 assert.equal(await ev('document.querySelector(".rp-reward button").disabled'),true);
 assert.equal(await ev('document.querySelector(".rp-reward button").textContent'),'امتیاز ناکافی');
 await ev('document.querySelector(".rp-reward button").click()');
 assert.equal(await ev('!window.__cm108Calls.some(x=>x.name==="rewards_request_reward")'),true);
 await navigate('verified');
 assert.equal(await ev('!!document.querySelector(".rp-verified")&&!document.querySelector(".rp-identity-form")'),true);
 assert.equal(await ev('document.querySelector(".rp-verified strong").textContent'),'Synthetic-ID');
 assert.equal(await ev('document.querySelectorAll(".rp-record").length'),2);
 assert.equal(await ev('document.querySelector(".rp-history").innerText.includes("فعالیت روزانه")&&document.querySelector(".rp-history").innerText.includes("اسکنر")'),true);
 assert.equal(await ev('!window.__cm108Calls.some(x=>x.name==="rewards_my_history")'),true);
 assert.equal(await ev(clean),true);assert.equal(await ev(fit),true);
 assert.equal(await ev('!document.querySelector(".rp-reward button").disabled&&document.querySelectorAll(".rp-reward button")[1].disabled'),true);
 await ev('document.querySelector(".rp-reward button").click()');
 await waitFor('window.__cm108Calls.some(x=>x.name==="rewards_request_reward")');
 assert.equal(await ev('window.__cm108Calls.some(x=>x.name==="rewards_request_reward"&&x.args.p_reward==="a1111111-1111-4111-8111-111111111111"&&/^[0-9a-f-]{36}$/.test(x.args.p_token))'),true);
 await waitFor('document.querySelectorAll(".rp-reward").length===2');
 const before=await ev('window.__cm108Calls.filter(x=>x.name==="rewards_my_wallet").length');
 await ev('document.querySelector(".rp-refresh").click()');await waitFor('window.__cm108Calls.filter(x=>x.name==="rewards_my_wallet").length>'+before);
 await navigate('legacy');
 assert.equal(await ev('window.__cm108Calls.some(x=>x.name==="rewards_my_history_v2")&&window.__cm108Calls.some(x=>x.name==="rewards_my_history")'),true);
 assert.equal(await ev('document.querySelector(".rp-history").innerText.includes("تراکنش امتیاز")'),true);
 assert.equal(await ev(clean),true);
 await navigate('paused');
 assert.equal(await ev('[...document.querySelectorAll(".rp-reward button")].every(b=>b.disabled)'),true);
 assert.equal(await ev('document.querySelector(".rp-hint").textContent.includes("فعال نیست")'),true);
 assert.equal(await ev('window.__cm108External.length'),0);

 await navigate('long-history');
 await waitFor('document.querySelectorAll(".rp-history-record").length===5');
 assert.equal(await ev('document.querySelectorAll(".rp-history-record[open]").length'),0);
 assert.equal(await ev('document.querySelector(".rp-history-list").innerText.includes("رویداد آزمایشی ۰")'),true);
 assert.equal(await ev('document.querySelectorAll(".rp-history-delta.rp-history-loss").length'),1);
 assert.equal(await ev('document.querySelectorAll(".rp-history-record")[1].querySelector(".rp-history-delta").textContent.includes("۲۰")'),true);
 assert.equal(await ev('window.__cm108Calls.some(x=>x.name==="rewards_my_history_v2"&&x.args.p_offset===0&&x.args.p_limit===6)'),true);
 await ev('document.querySelector(".rp-history-record summary").click()');
 assert.equal(await ev('document.querySelector(".rp-history-record").open&&document.querySelector(".rp-history-detail").innerText.includes("دلیل آزمایشی ۰")'),true);
 for(const offset of [5,10,15]){
   await ev('[...document.querySelectorAll(".rp-history-pagination button")].find(b=>b.textContent.includes("بعدی")).click()');
   await waitFor('window.__cm108Calls.some(x=>x.name==="rewards_my_history_v2"&&x.args.p_offset==='+offset+')&&document.querySelector(".rp-history-page").textContent.includes("'+(offset/5+1).toLocaleString('fa-IR')+'")');
   assert.equal(await ev('document.querySelectorAll(".rp-history-record").length'),Math.min(5,17-offset));
   assert.equal(await ev(fit),true);
 }
 assert.equal(await ev('[...document.querySelectorAll(".rp-history-pagination button")].find(b=>b.textContent.includes("بعدی")).disabled'),true);
 await ev('[...document.querySelectorAll(".rp-history-pagination button")].find(b=>b.textContent.includes("قبلی")).click()');
 await waitFor('document.querySelector(".rp-history-page").textContent.includes("۳")');
 assert.equal(await ev('document.querySelectorAll(".rp-history-record").length'),5);
 await ev('document.querySelector(".rp-refresh").click()');
 await waitFor('document.querySelector(".rp-history-page")?.textContent.includes("۳")&&document.querySelectorAll(".rp-history-record").length===5');
 assert.equal(await ev('document.querySelector(".rp-history-list").innerText.includes("رویداد آزمایشی ۱۰")'),true);
 assert.equal(await ev('document.querySelectorAll(".rp-history-record").length'),5);
 console.log('CM114_HISTORY_PASS: 17 events, 5-per-page with lookahead, correct offsets 0/5/10/15, back, refresh, loss and expandable details');
 const adminFit='document.documentElement.scrollWidth<=document.documentElement.clientWidth&&[...document.querySelectorAll(".ra-page,.ra-main,.ra-hero,.ra-check,.ra-mode-card,.ra-data-card,.ra-page .form-panel,.ra-page input:not([type=checkbox]),.ra-page select,.ra-page textarea")].filter(e=>e.getClientRects().length).every(e=>{const r=e.getBoundingClientRect();return r.left>=-1&&r.right<=innerWidth+1&&e.scrollWidth<=e.clientWidth+3})';
 async function adminNav(){await cdp('Page.navigate',{url:'http://127.0.0.1:4191/'+html+'?kind=admin'},session);await waitFor('document.querySelectorAll(".ra-check").length===6&&document.querySelectorAll(".ra-nav-item").length===14&&!document.querySelector(".ra-refresh").disabled');}
 for(const width of [320,390,430,900,1200]){
   await cdp('Emulation.setDeviceMetricsOverride',{width,height:844,deviceScaleFactor:1,mobile:width<700,screenWidth:width,screenHeight:844},session);
   await adminNav();
   assert.equal(await ev(adminFit),true,'admin overview overflow '+width);
   assert.equal(await ev('!document.querySelector(".ra-readiness").innerText.includes("daily_activity_rule_missing")&&document.querySelector(".ra-readiness").innerText.includes("۵ از ۵ آماده")'),true);
   assert.equal(await ev('document.querySelector(".ra-readiness").innerText.includes("باشگاه فعال است")'),true);
   await ev('[...document.querySelectorAll(".ra-nav-item")].find(b=>b.textContent.includes("قوانین امتیاز")).click()');
   await waitFor('document.querySelectorAll(".ra-page form input[name=amount]").length===4&&!document.querySelector(".ra-refresh").disabled');
   assert.equal(await ev(adminFit),true,'admin rules overflow '+width);
   assert.equal(await ev('document.querySelectorAll(".ra-page input[name=enabled]").length===4&&[...document.querySelectorAll(".ra-page input[name=enabled]")].every(e=>e.checked)'),true);
   assert.equal(await ev('document.querySelector(".ra-data-card").innerText.includes("فعالیت روزانه")'),true);
   await ev('document.querySelector(".ra-data-card details summary").click()');
   assert.equal(await ev('document.querySelector(".ra-data-card details").open&&document.querySelector(".ra-data-card details").innerText.includes("a1111111-1111-4111-8111-111111111111")'),true);
   assert.equal(await ev(adminFit),true,'expanded technical details overflow '+width);
   await ev('document.querySelector(".ra-subnav button").click()');
   await waitFor('document.querySelectorAll(".ra-check").length===6&&!document.querySelector(".ra-refresh").disabled');
   if(width<850){await ev('(()=>{const s=document.querySelector(".ra-mobile-switch select");s.value="members";s.dispatchEvent(new Event("change",{bubbles:true}));})()');}else await ev('[...document.querySelectorAll(".ra-nav-item")].find(b=>b.textContent.includes("اعضا و هویت")).click()');
   await waitFor('document.querySelectorAll(".ra-data-card").length===8');
   assert.equal(await ev(adminFit),true,'admin members overflow '+width);
   assert.equal(await ev('!window.__cm108Calls.some(x=>x.name==="rewards_cm115_owner_member_history")'),true);
   await ev('document.querySelector(".ra-member-ledger-toggle").click()');
   await waitFor('document.querySelectorAll(".ra-member-event").length===5');
   assert.equal(await ev('window.__cm108Calls.some(x=>x.name==="rewards_cm115_owner_member_history"&&x.args.p_offset===0&&x.args.p_limit===6)'),true);
   await ev('document.querySelector(".ra-member-event summary").click()');
   assert.equal(await ev('document.querySelector(".ra-member-event").innerText.includes("دلیل آزمایشی ۰")'),true);
   assert.equal(await ev(adminFit),true,'member ledger overflow '+width);
   await ev('[...document.querySelectorAll(".ra-member-ledger nav button")].find(b=>b.textContent.includes("بعدی")).click()');
   await waitFor('window.__cm108Calls.some(x=>x.name==="rewards_cm115_owner_member_history"&&x.args.p_offset===5)&&document.querySelectorAll(".ra-member-event").length===5');
   await ev('document.querySelector(".ra-member-ledger-toggle").click()');
   assert.equal(await ev('document.querySelectorAll(".ra-member-event").length'),0);
   await ev('[...document.querySelectorAll(".ra-pagination button")].find(b=>b.textContent.includes("بعدی")).click()');
   assert.equal(await ev('document.querySelectorAll(".ra-data-card").length'),4);
   assert.equal(await ev('!window.__cm108Calls.some(x=>x.name==="rewards_set_mode"||x.name==="rewards_cm113_configure_rule")'),true);
 }

 for(const [kind,width] of [['adaptive-owner',390],['adaptive-team',390],['adaptive-schedule',320],['adaptive-roster',390],['adaptive-remove',390]]){
   await cdp('Emulation.setDeviceMetricsOverride',{width,height:844,deviceScaleFactor:1,mobile:true,screenWidth:width,screenHeight:844},session);
   await cdp('Page.navigate',{url:'http://127.0.0.1:4191/'+html+'?kind='+kind},session);
   await waitFor('!!document.querySelector(\'[aria-label="آمار ثبت‌نام"]\')');
   assert.equal(await ev('document.querySelector(\'[aria-label="آمار ثبت‌نام"]\').textContent.includes("۱۶")&&document.querySelector(\'[aria-label="آمار ثبت‌نام"]\').textContent.includes("۳۲")'),true);
   assert.equal(await ev('[...document.querySelectorAll("button")].some(b=>b.textContent==="ذخیره ظرفیت")'),kind==='adaptive-owner'||kind==='adaptive-team');
   if(kind==='adaptive-schedule'){
     assert.equal(await ev('[...document.querySelectorAll(".p05-tabs button")].some(b=>b.textContent==="ثبت‌نام و ذخیره")'),false);
   }else{
     await ev('[...document.querySelectorAll(".p05-tabs button")].find(b=>b.textContent==="ثبت‌نام و ذخیره").click()');
     await waitFor('document.querySelectorAll(".p05-roster-id bdi").length===2');
     assert.deepEqual(await ev('[...document.querySelectorAll(".p05-roster-id bdi")].map(e=>[e.textContent,e.dir,e.parentElement.previousElementSibling.className])'),kind==='adaptive-team'?[['CAP-01','ltr','p05-roster-name'],['Team-MiXeD_02','ltr','p05-roster-name']]:[['ExAcT-01','ltr','p05-roster-name'],['Reserve-ID_02','ltr','p05-roster-name']]);
     assert.equal(await ev('[...document.querySelectorAll(".p05-list button")].some(b=>["حذف از مسابقه","ثبت انصراف"].includes(b.textContent))'),kind!=='adaptive-roster');
   }
   assert.equal(await ev('document.documentElement.scrollWidth<=document.documentElement.clientWidth'),true,'adaptive overflow '+kind);
   assert.equal(await ev('window.__cm108Calls.every(c=>c.method==="GET")&&window.__cm108External.length===0'),true);
 }
 console.log('CM115_ADAPTIVE_PASS: exact visible individual/reserve/team Plato IDs, mobile manager aggregate and separate removal affordance; no writes');
 // Real owner/delegate context with synthetic auth and read-only RPCs; crown must exist in both navigation surfaces.
 const crownFit = `(()=>{const panel=document.querySelector('.kc-panel');if(!panel||document.documentElement.scrollWidth>document.documentElement.clientWidth+1)return false;const bounds=panel.getBoundingClientRect();const visible=e=>e.getClientRects().length&&e.getBoundingClientRect().width>0&&e.getBoundingClientRect().height>0;const fits=(e,b)=>{const r=e.getBoundingClientRect();return r.left>=b.left-2&&r.right<=b.right+2};return [...panel.querySelectorAll('section,fieldset,form,details,button,input:not([type=checkbox]),textarea,select,.kc-box,.kc-bracket,.kc-row,.kc-match,.kc-jalali-fields')].filter(visible).every(e=>{const round=e.closest('.kc-round');const b=round?round.getBoundingClientRect():bounds;const parent=e.parentElement.getBoundingClientRect();return fits(e,b)&&(e===round||fits(e,parent))})})()`;
 for(const width of [320,375,390,402,430,768,900]){
   await cdp('Emulation.setDeviceMetricsOverride',{width,height:844,deviceScaleFactor:1,mobile:width<700,screenWidth:width,screenHeight:844},session);
   await cdp('Page.navigate',{url:'http://127.0.0.1:4191/'+html+'?kind=admin-owner'},session);
   await waitFor('document.querySelector(".ra-mobile-switch option[value=king]")&&[...document.querySelectorAll(".ra-nav-item")].some(b=>b.textContent.includes("پادشاه پلاتولند"))&&!document.querySelector(".ra-refresh").disabled');
   if(width<850){await ev('(()=>{const s=document.querySelector(".ra-mobile-switch select");s.value="king";s.dispatchEvent(new Event("change",{bubbles:true}));})()');}else await ev('[...document.querySelectorAll(".ra-nav-item")].find(b=>b.textContent.includes("پادشاه پلاتولند")).click()');
   await waitFor('document.querySelector(".kc-panel")?.textContent.includes("در انتظار آغاز افتتاحیه")');
   assert.equal(await ev('window.__cm108Calls.some(c=>c.name==="rewards_king_state"&&c.args.p_owner===true)&&window.__cm108External.length===0'),true);
   assert.equal(await ev('!document.querySelector(".kc-panel")?.textContent.includes("قانون نتیجه:")'),true);
   assert.equal(await ev('!window.__cm108Calls.some(c=>["rewards_king_start","rewards_king_config","rewards_king_reward_pay"].includes(c.name))'),true);
   await waitFor('!!document.querySelector(".kc-opening .kc-jalali")');
   await ev('[...document.querySelectorAll(".kc-panel details")].forEach(e=>e.open=true)');
   await waitFor('document.querySelectorAll(".kc-panel .kc-jalali").length===3');
   assert.equal(await ev(crownFit),true,'expanded crown controls overflow '+width);
   assert.equal(await ev('!document.querySelector(".kc-panel input[type=date]")&&document.querySelector(".kc-opening .kc-jalali input").value==="۱۴۰۵"&&document.querySelector(".kc-opening .kc-jalali select:nth-of-type(1)")!==null'),true);
   assert.equal(await ev('(()=>{const f=document.querySelector(".kc-opening .kc-jalali");const a=f.querySelectorAll("select");return a[0].value==="11"&&a[1].value==="10"&&f.getBoundingClientRect().right<=document.querySelector(".kc-opening").getBoundingClientRect().right+1})()'),true);
   await ev('(()=>{const f=document.querySelector(".kc-opening .kc-jalali");const day=f.querySelector("select");day.value="12";day.dispatchEvent(new Event("change",{bubbles:true}));})()');
   await waitFor('document.querySelector(".kc-opening .kc-jalali small")?.textContent.includes("۱۲ دی")');
   await ev('(()=>{window.confirm=()=>true;document.querySelector(".kc-opening form").requestSubmit()})()');
   await waitFor('window.__cm108Calls.some(c=>c.name==="rewards_king_opening_config"&&c.args.p_day==="2027-01-02")');

 }
 await cdp('Page.navigate',{url:'http://127.0.0.1:4191/'+html+'?kind=admin-delegate'},session);
 await waitFor('window.__cm108Calls.some(c=>c.name==="current_user_role")&&document.querySelectorAll(".ra-nav-item").length===14&&!document.querySelector(".ra-refresh").disabled');
 assert.equal(await ev('!document.querySelector(".ra-mobile-switch option[value=king]")&&![...document.querySelectorAll(".ra-nav-item")].some(b=>b.textContent.includes("پادشاه پلاتولند"))'),true);
 console.log('KING_R10_JALALI_DATE_PASS: Persian day/month/year on mobile and desktop; 12 Dey converts to exact Gregorian RPC ISO; synthetic calls only');
 await cdp('Page.navigate',{url:'http://127.0.0.1:4191/'+html+'?kind=crown-member&view=king'},session);
 await waitFor('document.querySelector(".kc-panel")?.textContent.includes("رقابت دائمی فعال است")');
 assert.equal(await ev('window.__cm108Calls.some(c=>c.name==="rewards_king_state"&&c.args.p_owner===false)&&!window.__cm108Calls.some(c=>c.name==="rewards_king_rewards_state")'),true);
 assert.equal(await ev('document.querySelector(".kc-panel")?.textContent.includes("ثبت‌نام نبرد فردا")&&!document.querySelector(".kc-panel")?.textContent.includes("ثبت پادشاه اولیه")'),true);
 console.log('KING_MEMBER_NAV_PASS: verified active signed-in normal member sees crown without manager role; no owner controls');
 for(const width of [320,375,390,402,430,768,900]){
 await cdp('Emulation.setDeviceMetricsOverride',{width,height:844,deviceScaleFactor:1,mobile:width<700,screenWidth:width,screenHeight:844},session);
 await cdp('Page.navigate',{url:'http://127.0.0.1:4191/'+html+'?kind=opening-member&view=king'},session);
 await waitFor('document.querySelector(".kc-bracket .kc-mine")?.textContent.includes("OPP-01")');
 assert.equal(await ev('document.querySelectorAll(".kc-match").length===3&&!document.querySelector(".kc-match form")'),true);
 assert.equal(await ev(crownFit),true,'member bracket overflow '+width);
 await cdp('Page.navigate',{url:'http://127.0.0.1:4191/'+html+'?kind=opening-owner'},session);
 await waitFor('document.querySelector(".ra-mobile-switch option[value=king]")&&!document.querySelector(".ra-refresh").disabled');
 if(width<850){await ev('(()=>{const s=document.querySelector(".ra-mobile-switch select");s.value="king";s.dispatchEvent(new Event("change",{bubbles:true}));})()');}else await ev('[...document.querySelectorAll(".ra-nav-item")].find(b=>b.textContent.includes("پادشاه پلاتولند")).click()');
 await waitFor('!!document.querySelector(".kc-bracket .kc-match form")');
 assert.equal(await ev('document.querySelectorAll(".kc-match").length===3&&document.querySelectorAll(".kc-match form").length===1&&document.querySelector(".kc-match form button").disabled'),true);
 assert.equal(await ev(crownFit),true,'owner bracket overflow '+width);
 }
 console.log('KING_R10_CROWN_RESPONSIVE_PASS: all expanded owner controls, three Jalali pickers, long ID, owner and member brackets at 320/375/390/402/430/768/900; no document overflow');
 console.log('KING_R08_OPENING_BRACKET_UI_PASS: owner score controls and member opponent visible; future rounds waiting');
 await cdp('Page.navigate',{url:'http://127.0.0.1:4191/'+html+'?kind=king-operator&view=king'},session);
 await waitFor('[...document.querySelectorAll("button")].some(b=>b.textContent==="مدیریت نتایج پادشاه")');
 await ev('[...document.querySelectorAll("button")].find(b=>b.textContent==="مدیریت نتایج پادشاه").click()');
 await waitFor('!!document.querySelector(".kc-bracket .kc-match form")');
 assert.equal(await ev('document.querySelectorAll(".kc-match form").length===1 && !document.querySelector(".kc-jalali") && !document.querySelector(".kc-panel").textContent.includes("قرعه‌کشی افتتاحیه") && !document.querySelector(".kc-panel").textContent.includes("اعطای دسترسی")'),true);
 assert.equal(await ev('window.__cm108Calls.some(c=>c.name==="rewards_king_opening_state"&&c.args.p_owner===true)&&!window.__cm108Calls.some(c=>c.name==="rewards_king_rewards_state")'),true);
 console.log('KING_R11_OPERATOR_UI_PASS: limited result form; no owner operations');
 for(const width of [320,390,430,900]){
  await cdp('Emulation.setDeviceMetricsOverride',{width,height:844,deviceScaleFactor:1,mobile:width<700,screenWidth:width,screenHeight:844},session);
  await cdp('Page.navigate',{url:'http://127.0.0.1:4191/'+html+'?kind=king-home'},session);
  await waitFor('document.querySelector(".arena-tile a")?.textContent==="ثبت‌نام افتتاحیه"');
  assert.equal(await ev('document.querySelector(".arena-tile").textContent.includes("۱ از ۶")&&document.querySelector(".arena-tile a").getAttribute("href")==="/account/?page=rewards&view=king"'),true);
  assert.equal(await ev('document.documentElement.scrollWidth<=document.documentElement.clientWidth&&document.querySelector("#temporary-archive").open===false'),true);
  assert.equal(await ev('(()=>{const a=[...document.querySelectorAll(".arena-grid>.arena-tile")].map(e=>e.getBoundingClientRect());return a.length===2&&Math.abs(a[0].top-a[1].top)<2&&Math.abs(a[0].width-a[1].width)<2&&a[0].width>100&&a[1].width>100&&Math.abs(a[0].bottom-a[1].bottom)<2&&document.querySelector(".arena-grid").scrollWidth<=document.querySelector(".arena-grid").clientWidth+2})()'),true,JSON.stringify(await ev('[...document.querySelectorAll(".arena-grid,.arena-grid>.arena-tile")].map(e=>({class:e.className,rect:e.getBoundingClientRect().toJSON(),padding:getComputedStyle(e).padding,display:getComputedStyle(e).display,flex:getComputedStyle(e).flex}))')));
  await ev('document.querySelector("#temporary-archive summary").click()');
  assert.equal(await ev('document.querySelector("#temporary-archive").open&&document.querySelector("#temporary-archive a").getAttribute("href")==="/old"'),true);
 }
 await cdp('Page.navigate',{url:'http://127.0.0.1:4191/'+html+'?kind=king-hidden'},session);
 await waitFor('!!document.querySelector("#admin-challenge-home")');
 assert.equal(await ev('!document.querySelector(".arena-grid>article")&&document.querySelector("#admin-challenge-home").getBoundingClientRect().width>=document.querySelector(".arena-grid").getBoundingClientRect().width-2'),true);
 await cdp('Page.navigate',{url:'http://127.0.0.1:4191/'+html+'?kind=king-focus&view=king'},session);
 await waitFor('!!document.querySelector("#king-crown .kc-opening")');
 assert.equal(await ev('!document.querySelector(".ac-panel,.rp-history,.rp-reward,#admin-challenge-home,.rp-hero")&&document.querySelectorAll(".rp-toolbar a").length===1&&document.querySelector(".rp-toolbar a").getAttribute("href")==="/"'),true);
 await cdp('Page.navigate',{url:'http://127.0.0.1:4191/'+html+'?kind=club-isolation'},session);
 await waitFor('!!document.querySelector(".rp-wallet")&&!!document.querySelector(".rp-history")&&document.querySelectorAll(".rp-reward").length===2');
 assert.equal(await ev('!document.querySelector("#king-crown,#admin-challenge,.ac-panel,.kc-panel")&&!window.__cm108Calls.some(c=>c.name.startsWith("rewards_king_")||c.name.startsWith("rewards_challenge_"))'),true);
 console.log("KING_R13_CLUB_ISOLATION_PASS: independent home entry, crown back to home only, club wallet/history/rewards without duplicate competition panels or competition RPCs");
 await cdp('Page.navigate',{url:'http://127.0.0.1:4191/'+html+'?kind=opening-owner'},session);
 await waitFor('document.querySelector(".ra-mobile-switch option[value=king]")&&!document.querySelector(".ra-refresh").disabled');
 await ev('[...document.querySelectorAll(".ra-nav-item")].find(b=>b.textContent.includes("پادشاه پلاتولند")).click()');
 await waitFor('document.querySelector("[role=switch][aria-label=\\"نمایش پادشاه در صفحه اصلی\\"]")?.getAttribute("aria-checked")==="true"');
 await ev('document.querySelector("[role=switch][aria-label=\\"نمایش پادشاه در صفحه اصلی\\"]").click()');
 await waitFor('document.querySelector("[role=switch][aria-label=\\"نمایش پادشاه در صفحه اصلی\\"]")?.getAttribute("aria-checked")==="false"');
 assert.equal(await ev('window.__cm108Calls.some(x=>x.name==="rewards_king_set_home_visibility"&&x.args.p_visible===false)'),true);
 await ev('document.querySelector("[role=switch][aria-label=\\"نمایش پادشاه در صفحه اصلی\\"]").click()');
 await waitFor('document.querySelector("[role=switch][aria-label=\\"نمایش پادشاه در صفحه اصلی\\"]")?.getAttribute("aria-checked")==="true"');
 console.log('KING_R12_HOME_FOCUS_VISIBILITY_UI_PASS: actual two-column boxes, wheel only when hidden, crown route isolated, owner toggle read-back');


 assert.equal(await ev('window.__cm108External.length'),0);
 console.log('CM114_ADMIN_PASS: 14 capability-filtered sections; 320/390/430/900/1200; Persian readiness; real rule controls; visible technical detail; member pagination; no real mutations');
 console.log('CM108_PLAYER_CLUB_E2E_PASS: mobile 320/390/430 desktop 900; safe field allowlists; Persian totals; actual component callbacks; no external traffic');
}finally{
 chrome?.kill();await server?.close();if(createdHtml)await rm(html,{force:true});if(createdFixture)await rm(fixture,{force:true});await rm(profile,{recursive:true,force:true,maxRetries:5,retryDelay:200});
}
