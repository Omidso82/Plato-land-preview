import {spawn} from 'node:child_process';
import {access,mkdir,rm,writeFile} from 'node:fs/promises';
import {setTimeout as delay} from 'node:timers/promises';
import {randomUUID} from 'node:crypto';
const base=new URL(process.env.SERIES4_CANDIDATE_URL||'http://127.0.0.1:4173');
const ref=process.env.SERIES3_REFERENCE_URL||'http://127.0.0.1:4173/series3/';
const dir=process.env.E2E_ARTIFACT_DIR||'artifacts/series4-iphone';
const profile='/tmp/plato-r140-'+process.pid+'-'+randomUUID();
const choices=['/usr/bin/google-chrome','/usr/bin/google-chrome-stable','/opt/google/chrome/chrome','/usr/bin/chromium','/usr/bin/chromium-browser'];
let chromePath;for(const p of choices){try{await access(p);chromePath=p;break}catch{}}
if(!chromePath)throw new Error('Preinstalled Chrome/Chromium not found');
await mkdir(dir,{recursive:true});
const gs='ABCDEFGH'.split('');
const ps=g=>[1,2,3,4].map(n=>({plato_id:g+n}));
const all=[];for(const g of gs){const p=ps(g);all.push([g,p[0],p[1]],[g,p[0],p[2]],[g,p[0],p[3]],[g,p[1],p[2]],[g,p[1],p[3]],[g,p[2],p[3]])}
const fixtures=all.map((x,i)=>({match_id:'S4-G-'+(i+1),match_date:['2026-12-12','2026-12-13','2026-12-14'][Math.floor(i/16)],round_no:Math.floor((i%6)/2)+1,group_name:x[0],match_no:i%6+1,player_a_plato_id:x[1].plato_id,player_b_plato_id:x[2].plato_id,result_status:'pending',score_a:null,score_b:null}));
const series3Groups='ABCDEFGHIJKL'.split('');const series3Fixtures=[];for(const g of series3Groups){const p=[1,2,3,4].map(n=>`S3${g}${n}`);const pairings=[[0,1],[0,2],[0,3],[1,2],[1,3],[2,3]];pairings.forEach((v,i)=>series3Fixtures.push({match_id:`S3-${g}-${i+1}`,updated_at:'2026-11-24T12:00:00Z',match_date:['2026-11-21','2026-11-22','2026-11-23'][Math.floor(i/2)],round_no:Math.floor(i/2)+1,group_name:g,match_no:i+1,player_a_plato_id:p[v[0]],player_b_plato_id:p[v[1]],result_status:'completed',score_a:5,score_b:2}));}
const q=(g,r)=>({plato_id:g+r,group:g,rank:r,label:(r===1?'نفر اول گروه ':'نفر دوم گروه ')+g});
const pairs=[['A',1,'F',2],['B',1,'G',2],['C',1,'H',2],['D',1,'E',2],['E',1,'A',2],['F',1,'B',2],['G',1,'C',2],['H',1,'D',2]];
const firstRound=pairs.map((x,i)=>({id:'R16-'+(i+1),a:q(x[0],x[1]),b:q(x[2],x[3])}));
const m=(id,a,b)=>({id,fromA:a,fromB:b});
const bracket={mode:'pre_draw_slots',firstRound,laterRounds:[[m('R8-1','R16-1','R16-2'),m('R8-2','R16-3','R16-4'),m('R8-3','R16-5','R16-6'),m('R8-4','R16-7','R16-8')],[m('R4-1','R8-1','R8-2'),m('R4-2','R8-3','R8-4')],[m('R2-1','R4-1','R4-2')]],thirdPlace:m('THIRD-1','R4-1','R4-2')};
const data={active:true,groups:gs.map(g=>({name:g,players:ps(g)})),fixtures,bracket,scores:[],schedule:{dates:{}}};
const resolvedSlots=Object.fromEntries(gs.flatMap(g=>[[g+'1',g+'1'],[g+'2',g+'2']]));
const completedFixtures=fixtures.map(f=>({...f,result_status:'completed',score_a:5,score_b:2}));
const knockoutScores=[...Array.from({length:8},(_,i)=>['R16-'+(i+1),5,2]),['R8-1',5,2],['R8-2',2,5],['R8-3',5,2],['R8-4',2,5],['R4-1',5,2],['R4-2',2,5],['THIRD-1',5,2],['R2-1',5,2]].map(([match_id,score_a,score_b])=>({match_id,score_a,score_b}));
const qualifiedData={...data,fixtures:completedFixtures,bracket:{...bracket,resolvedSlots},scores:knockoutScores};
const semiSlots={...resolvedSlots,E1:'Synthetic_E_one',E2:'Synthetic_E_two',D2:'Synthetic_D_two',F2:'Synthetic_F_two'};
const semiFirstRound=[['E1','A2'],['A1','B2'],['E2','B1'],['C1','C2'],['D2','D1'],['F1','G2'],['F2','G1'],['H1','H2']]
 .map(([a,b],index)=>({id:'R16-'+(index+1),a:q(a[0],Number(a[1])),b:q(b[0],Number(b[1]))}));
const semiData={...qualifiedData,bracket:{...qualifiedData.bracket,firstRound:semiFirstRound,resolvedSlots:semiSlots},
 fixtures:completedFixtures.map(f=>({...f,player_a_plato_id:semiSlots[f.player_a_plato_id]||f.player_a_plato_id,
 player_b_plato_id:semiSlots[f.player_b_plato_id]||f.player_b_plato_id})),
 scores:knockoutScores.filter(s=>!['R4-1','R4-2','R2-1','THIRD-1'].includes(s.match_id)).map(s=>({...s,score_a:5,score_b:2}))};
// Relative synthetic windows keep open/future/closed assertions valid on every CI date.
const predictionFixtureNow=Date.now();
const predictionFixtureDate=(days)=>new Date(predictionFixtureNow+days*86400000).toISOString();
const predictionPayload=[
 {id:'r141-open',title:'R141 Synthetic Match Forecast',description:'Synthetic only',campaign_type:'match_predictions',status:'published',is_open:true,opens_at:predictionFixtureDate(-7),closes_at:predictionFixtureDate(7),questions:[{id:'match_G-A-1',label:'مرحلهٔ گروهی · lleiila مقابل GuestB',type:'select',required:true,options:['lleiila','GuestB'],displayOptions:['LEiL4','GuestB'],match:{matchId:'G-A-1',stage:'مرحلهٔ گروهی'}}],prize_rules:{},public_config:{}},
 {id:'r141-knockout',title:'R141 Synthetic Knockout Forecast',description:'Synthetic only',campaign_type:'match_predictions',status:'published',is_open:true,opens_at:predictionFixtureDate(-7),closes_at:predictionFixtureDate(7),questions:[{id:'match_R8-1',label:'حذفی · b1 مقابل a1',type:'select',required:true,options:['b1','a1'],match:{matchId:'R8-1',stage:'حذفی'}}],prize_rules:{},public_config:{}},
 {id:'r141-semi-slots',title:'R141 Synthetic Semifinal Slots',description:'Synthetic only',campaign_type:'match_predictions',status:'published',is_open:true,opens_at:predictionFixtureDate(-7),closes_at:predictionFixtureDate(7),questions:[['R4-1','E1','E2'],['R4-2','D2','F2']].map(([matchId,a,b])=>({id:'match_knockout_'+matchId,label:'نیمه‌نهایی · '+a+' مقابل '+b,type:'select',required:true,options:[a,b],displayOptions:[a,b],match:{matchId,stage:'نیمه‌نهایی'}})),prize_rules:{},public_config:{}},
 {id:'r141-future',title:'R141 Future Forecast',description:'Synthetic only',campaign_type:'champion',status:'published',is_open:true,opens_at:predictionFixtureDate(7),closes_at:predictionFixtureDate(30),questions:[],prize_rules:{},public_config:{}},
 {id:'r141-closed',title:'R141 Closed Forecast',description:'Synthetic only',campaign_type:'champion',status:'published',is_open:false,opens_at:predictionFixtureDate(-30),closes_at:predictionFixtureDate(-7),questions:[],prize_rules:{},public_config:{}}
];
const cm52Id='91000000-0000-4000-8000-000000000052';
const cm52Player=(plato_id,display_name)=>({plato_id,display_name});
const cm52Bracket={entrant_count:4,preliminary_count:0,bye_count:0,bye_entrants:[],matches:[
 {key:'R4-1',stage:'R4',player_one:cm52Player('Synthetic_A','بازیکن الف'),player_two:cm52Player('Synthetic_B','بازیکن ب'),score_one:5,score_two:2,winner_plato_id:'Synthetic_A'},
 {key:'R4-2',stage:'R4',player_one:cm52Player('Synthetic_C','بازیکن ج'),player_two:cm52Player('Synthetic_D','بازیکن د'),score_one:5,score_two:3,winner_plato_id:'Synthetic_C'},
 {key:'final',stage:'final',player_one:cm52Player('Synthetic_A','بازیکن الف'),player_two:cm52Player('Synthetic_C','بازیکن ج'),feeders:[{match_key:'R4-1',outcome:'winner'},{match_key:'R4-2',outcome:'winner'}]}
]};
const cm52Base={title:'حذفی آزمایشی مانستر',game:'مانستر',description:'توضیحات آزمایشی مستقل برای بررسی راست‌چین بودن صفحه و خوانایی متن طولانی',rules:'قوانین آزمایشی مسابقه\n'+('SyntheticLongRule'.repeat(12)),capacity:16,prize:'جایزه آزمایشی',starts_at:'2026-12-24T18:30:00Z',registration_starts_at:'2026-12-19T18:00:00Z',status:'published',registration_available:false,registration_upcoming:true,bracket:null};
const cm52Fixtures={upcoming:cm52Base,open:{...cm52Base,registration_available:true,registration_upcoming:false},draw:{...cm52Base,title:'حذفی آزمایشی منچ',game:'منچ',registration_upcoming:false,bracket:cm52Bracket}};
const cm52Row={id:cm52Id,title:cm52Base.title,game_type:'مانستر',description:cm52Base.description,rules:cm52Base.rules,status:'published',registration_open:true,capacity:16,platform_settings:{require_profile_screenshot:false},prize_details:{text:cm52Base.prize}};
const mock='(()=>{if(location.hostname!=="127.0.0.1")return;const payload='+JSON.stringify(JSON.stringify(data))+';const qualifiedPayload='+JSON.stringify(JSON.stringify(qualifiedData))+';const semiPayload='+JSON.stringify(JSON.stringify(semiData))+';const predictionCampaigns='+JSON.stringify(JSON.stringify(predictionPayload))+';const cm52Fixtures='+JSON.stringify(JSON.stringify(cm52Fixtures))+';const cm52Row='+JSON.stringify(JSON.stringify(cm52Row))+';const old=window.fetch.bind(window);window.__r140Calls=[];window.fetch=async(i,o)=>{const u=new URL(typeof i==="string"?i:i.url,location.href);if(u.hostname.endsWith(".supabase.co")){const cm52Phase=new URLSearchParams(location.search).get("cm52");const cm104Phase=new URLSearchParams(location.search).get("cm104");if(cm104Phase&&u.pathname.startsWith("/auth/v1/")){const p=u.pathname.split("/").pop();window.__r140Calls.push(u.pathname);const headers={"content-type":"application/json","access-control-allow-origin":"*","access-control-allow-headers":"*","access-control-allow-methods":"GET,POST,OPTIONS"};const errors={token:[400,"email_not_confirmed","Email not confirmed"],signup:[429,"over_email_send_rate_limit","For security purposes, you can only request this after 54 seconds."],resend:[429,"over_email_send_rate_limit","For security purposes, you can only request this after 54 seconds."],verify:[400,"otp_expired","Token has expired or is invalid"]};const error=errors[p];if(!error)throw Error("Unexpected synthetic Auth call "+p);return new Response(JSON.stringify({code:error[1],error_code:error[1],msg:error[2],message:error[2]}),{status:error[0],headers})}if(!cm52Phase&&u.pathname.toLowerCase().includes("series3"))return old(i,o);let b="[]";if(cm52Phase&&u.pathname.endsWith("/rpc/tournament_public_experience"))b=JSON.stringify(JSON.parse(cm52Fixtures)[cm52Phase]);else if(cm52Phase&&u.pathname.endsWith("/rest/v1/tournaments"))b=JSON.stringify([JSON.parse(cm52Row)]);else if(u.pathname.endsWith("/rpc/plato_temp_public_series4_active"))b=location.search.includes("r140=semi")?semiPayload:location.search.includes("r140=qualified")?qualifiedPayload:payload;else if(u.pathname.endsWith("/rpc/plato_public_prediction_series_status"))b=JSON.stringify({lifecycle_status:"started"});else if(u.pathname.endsWith("/rpc/series4_public_prediction_campaigns"))b=predictionCampaigns;else if(u.pathname.endsWith("/rpc/plato_temp_public_series3_active"))b=JSON.stringify({active:true,stages:[]});else if(u.pathname.endsWith("/plato_land_series3_public_fixtures"))b=JSON.stringify(series3Fixtures);else if(u.pathname.endsWith("/plato_land_series3_public_draw"))b=JSON.stringify({ranking_snapshot:[],pots_snapshot:[],groups_snapshot:series3Groups.map(g=>({name:g,players:[1,2,3,4].map(n=>({plato_id:`S3${g}${n}`,games_played:3,games_won:3}))}))});else if(u.pathname.endsWith("/plato_land_series3_public_bracket"))b=JSON.stringify({bracket_snapshot:null,created_at:"2026-11-24T12:00:00Z"});else if(u.pathname.endsWith("/plato_land_series3_public_knockout_results"))b="[]";else if(u.pathname.includes("/functions/v1/plato-land-black-friday-registration"))b=JSON.stringify({archived:true});window.__r140Calls.push(u.pathname);return new Response(b,{status:200,headers:{"content-type":"application/json","access-control-allow-origin":"*","access-control-allow-headers":"*","access-control-allow-methods":"GET,POST,OPTIONS","content-range":"0-0/*"}})}return old(i,o)}})();';
const report={chrome:null,viewport:{width:390,height:844,dpr:3},candidateServer:'loopback only',candidateData:'controlled synthetic Series 4 fixture; Series 3 visual reference uses published read-only data',guestProfile:true,checks:[],screenshots:[]};
let server,chrome,session,buf='',seq=0;const pending=new Map(),events=[];
async function waitHttp(){for(let i=0;i<80;i++){try{const r=await fetch(base);if(r.ok)return}catch{}await delay(250)}throw new Error('Loopback preview did not start')}
await mkdir(dir,{recursive:true});
server=spawn('npx',['vite','preview','--host','127.0.0.1','--port','4173','--strictPort'],{stdio:'ignore'});await waitHttp();
chrome=spawn(chromePath,['--headless=new','--no-sandbox','--disable-gpu','--disable-dev-shm-usage','--remote-debugging-pipe','--user-data-dir='+profile,'about:blank'],{stdio:['ignore','ignore','pipe','pipe','pipe']});
chrome.stdio[4].setEncoding('utf8');chrome.stdio[4].on('data',c=>{buf+=c;let n;while((n=buf.indexOf('\0'))>=0){const raw=buf.slice(0,n);buf=buf.slice(n+1);if(!raw)continue;let x;try{x=JSON.parse(raw)}catch{continue}if(x.id&&pending.has(x.id)){const p=pending.get(x.id);pending.delete(x.id);x.error?p.reject(Error(x.error.message)):p.resolve(x.result)}else events.push(x)}});
function cdp(method,params={},sid){const n=++seq;return new Promise((resolve,reject)=>{pending.set(n,{resolve,reject});chrome.stdio[3].write(JSON.stringify({id:n,method,params,...(sid?{sessionId:sid}:{})})+'\0');setTimeout(()=>{if(pending.has(n)){pending.delete(n);reject(Error('CDP timeout '+method))}},20000).unref?.()})}
async function ev(expr){const r=await cdp('Runtime.evaluate',{expression:expr,returnByValue:true,awaitPromise:true},session);if(r.exceptionDetails)throw Error(r.exceptionDetails.exception?.description||r.exceptionDetails.text);return r.result.value}
async function nav(url){events.length=0;await cdp('Page.navigate',{url},session);for(let i=0;i<250;i++){if(events.some(x=>x.method==='Page.loadEventFired'&&x.sessionId===session))break;await delay(100)}}
async function waitText(test,ms=20000){let x;for(let i=0;i<ms/250;i++){x=await ev('(()=>({text:document.body&&document.body.innerText||"",ready:document.readyState}))()');if(test(x))return x;await delay(250)}return x}
async function waitLocation(test,ms=5000){for(let i=0;i<ms/100;i++){const u=await ev('location.href');if(test(u))return u;await delay(100)}return await ev('location.href')}
async function shot(name){const x=await cdp('Page.captureScreenshot',{format:'png',captureBeyondViewport:false},session);const path=dir+'/'+name+'.png';await writeFile(path,Buffer.from(x.data,'base64'));report.screenshots.push(path)}
async function tokens(){return ev('(()=>{const e=document.querySelector("header")||document.body,c=getComputedStyle(e),h=document.querySelector("h1"),s=h&&getComputedStyle(h);return {headerWidth:Math.round(e.getBoundingClientRect().width),headerBg:c.backgroundColor,font:s&&s.fontFamily,titleSize:s&&s.fontSize,titleColor:s&&s.color,width:document.documentElement.clientWidth,scrollWidth:document.documentElement.scrollWidth,tableCount:document.querySelectorAll("table").length,visibleTableCount:[...document.querySelectorAll("table")].filter(t=>t.getBoundingClientRect().width>0).length,heading:h?.innerText}})()')}
try{
 report.chrome=chromePath;
 const t=await cdp('Target.createTarget',{url:'about:blank'}),a=await cdp('Target.attachToTarget',{targetId:t.targetId,flatten:true});session=a.sessionId;
 await cdp('Page.enable',{},session);await cdp('Runtime.enable',{},session);await cdp('Page.addScriptToEvaluateOnNewDocument',{source:mock},session);
 await cdp('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:3,mobile:true,screenWidth:390,screenHeight:844},session);
 // CM52: real shared component with synthetic data; never submit a registration.
 for(const width of [320,390,440,1280]){
  await cdp('Emulation.setDeviceMetricsOverride',{width,height:844,deviceScaleFactor:1,mobile:width<600,screenWidth:width,screenHeight:844},session);
  await nav(new URL('/?tournament='+cm52Id+'&cm52=upcoming',base).href);
  await waitText(x=>x.text.includes(cm52Base.title)&&x.text.includes('ثبت‌نام به‌زودی آغاز می‌شود'));
  const check=await ev(`(()=>{const page=document.querySelector('.r09-page'),article=page?.querySelector(':scope > article'),title=article?.querySelector('h1'),a=article?.querySelector('a'),summary=article?.querySelector('summary');if(!page||!article||!title||!a||!summary)return null;summary.click();const bounds=e=>{const r=e.getBoundingClientRect();return {left:r.left,right:r.right,width:r.width}};const all=[...article.querySelectorAll('h1,p,a,summary')];const rangeRects=all.flatMap(e=>{const range=document.createRange();range.selectNodeContents(e);return [...range.getClientRects()].map(r=>({left:r.left,right:r.right}))});return {width:document.documentElement.clientWidth,scrollWidth:document.documentElement.scrollWidth,page:bounds(page),article:bounds(article),textsFit:rangeRects.every(r=>r.left>=11&&r.right<=document.documentElement.clientWidth-11),dir:getComputedStyle(page).direction,titleSize:parseFloat(getComputedStyle(title).fontSize),linkColor:getComputedStyle(a).color,linkTarget:a.getAttribute('href'),rulesOpen:summary.parentElement.open,capacity:article.innerText.includes('۱۶'),date:article.innerText.includes('۲۱:۳۰'),registrationHidden:!page.querySelector('form')}})()`);
  report.checks.push({name:'CM52 upcoming public page fits '+width+'px',pass:!!check&&check.width===width&&check.scrollWidth<=width&&check.page.left>=13&&check.page.right<=width-13&&check.page.width<=920&&check.textsFit&&check.dir==='rtl'&&check.titleSize===(width<=680?24:32)&&check.linkColor==='rgb(240, 217, 145)'&&check.linkTarget==='/#temporary-upcoming'&&check.rulesOpen&&check.capacity&&check.date&&check.registrationHidden,detail:check});
  await shot('cm52-monster-upcoming-'+width);
  if(width===390){
   await ev('document.querySelector(".r09-page article a").click()');
   const returned=await waitLocation(href=>href.includes('#temporary-upcoming'));
   let selected=false;
   for(let i=0;i<60;i++){selected=await ev('document.querySelector("#temporary-tab-upcoming")?.getAttribute("aria-selected")==="true"');if(selected)break;await delay(200)}
   report.checks.push({name:'CM103 contextual Back opens the upcoming directory tab',pass:returned.includes('#temporary-upcoming')&&selected,detail:returned});
  }
 }
 await cdp('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:3,mobile:true,screenWidth:390,screenHeight:844},session);
 await nav(new URL('/?tournament='+cm52Id+'&cm52=open',base).href);
 await waitText(x=>x.text.includes(cm52Base.title)&&x.text.includes('ثبت‌نام باز')&&x.text.includes('ثبت‌نام مسابقه'));
 for(let i=0;i<60;i++){if(await ev('!!document.querySelector(".r09-page form")'))break;await delay(200)}
 const registrationFit=await ev(`(()=>{const page=document.querySelector('.r09-page'),form=page?.querySelector('form');if(!form)return false;const r=form.getBoundingClientRect();return r.left>=12&&r.right<=document.documentElement.clientWidth-12&&document.documentElement.scrollWidth<=document.documentElement.clientWidth})()`);
 report.checks.push({name:'CM52 open registration form stays visible and inside viewport',pass:registrationFit===true});
 await shot('cm52-monster-registration-390');
 // CM104: reproduce the exact embedded login defect using synthetic Auth replies, no real account or email.
 const expectUi=async(expression)=>{for(let i=0;i<80;i++){if(await ev(expression))return;await delay(100)}throw Error('CM104 UI missing: '+expression+'; '+JSON.stringify(await ev('({text:document.querySelector(".login-card")?.innerText?.slice(0,600),calls:window.__r140Calls?.filter(p=>p.startsWith("/auth/v1/"))})')))};
 const fillAuth=(selector,value)=>ev('(()=>{const e=document.querySelector('+JSON.stringify(selector)+');Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,"value").set.call(e,'+JSON.stringify(value)+');e.dispatchEvent(new Event("input",{bubbles:true}));})()');
 const clickText=(label)=>ev('(()=>{const b=[...document.querySelectorAll("button")].find(x=>x.textContent.trim()==='+JSON.stringify(label)+');if(!b)throw Error("missing "+'+JSON.stringify(label)+');b.click()})()');
 const enterCredentials=async()=>{await expectUi('!!document.querySelector(".login-card input[type=email]")');await fillAuth('.login-card input[type=email]','cm104-only@example.invalid');await fillAuth('.login-card input[type=password]','synthetic-password-only');};
 const otpSelector='.login-card input[autocomplete="one-time-code"]';
 const awaitOtp=async()=>{await expectUi('!!document.querySelector('+JSON.stringify(otpSelector)+')');return ev('(()=>{const e=document.querySelector('+JSON.stringify(otpSelector)+');return e.maxLength===8&&e.pattern==="[0-9]{8}"&&e.getBoundingClientRect().width>0&&document.documentElement.scrollWidth<=document.documentElement.clientWidth})()')};
 await nav(new URL('/?tournament='+cm52Id+'&cm52=open&cm104=login',base).href);
 await expectUi('!!document.querySelector(".r09-page form")');
 await clickText('ورود به حساب کاربری');
 await enterCredentials();
 await ev('document.querySelector(".login-card form button[type=submit]").click()');
 report.checks.push({name:'CM104 unconfirmed login inside tournament displays eight-digit OTP',pass:await awaitOtp()&&await ev('new URLSearchParams(location.search).get("tournament")==='+JSON.stringify(cm52Id)+'&&document.body.innerText.includes("ایمیل این حساب هنوز تأیید نشده است")')});
 await shot('cm104-embedded-otp-390');
 await clickText('ارسال دوبارهٔ کد تأیید');
 await expectUi('document.body.innerText.includes("۶۰ ثانیه")');
 report.checks.push({name:'CM104 resend cooldown remains on OTP form',pass:await awaitOtp()&&await ev('window.__r140Calls.filter(p=>p.endsWith("/auth/v1/resend")).length===1')});
 await fillAuth(otpSelector,'۱۲۳۴۵۶۷۸');
 await expectUi('document.querySelector('+JSON.stringify(otpSelector)+').value==="12345678"');
 await ev('document.querySelector(".login-card form button[type=submit]").click()');
 await expectUi('document.body.innerText.includes("کد تأیید معتبر نیست")');
 report.checks.push({name:'CM104 OTP is server-verified; rejected code does not sign in',pass:await awaitOtp()&&await ev('window.__r140Calls.filter(p=>p.endsWith("/auth/v1/verify")).length===1')});
 await clickText('بازگشت به ورود');
 await expectUi('!!document.querySelector(".login-card input[type=password]")');
 report.checks.push({name:'CM104 Back returns to login instead of signup',pass:await ev('document.querySelector(".login-card h1").textContent==="خوش آمدید"')});
 await nav(new URL('/account/?cm104=signup',base).href);
 await enterCredentials();
 await clickText('ثبت‌نام کنید');
 await expectUi('!!document.querySelector(".login-card input[placeholder=\\"نام بازیکن\\"]")');
 await fillAuth('.login-card input[placeholder="نام بازیکن"]','Synthetic');
 await fillAuth('.login-card input[placeholder="Plato ID"]','SyntheticCM104');
 await enterCredentials();
 await ev('document.querySelector(".login-card form button[type=submit]").click()');
 await expectUi('document.body.innerText.includes("۶۰ ثانیه")');
 report.checks.push({name:'CM104 signup cooldown displays OTP rather than generic signup error',pass:await awaitOtp()&&await ev('window.__r140Calls.filter(p=>p.endsWith("/auth/v1/signup")).length===1')});
 await shot('cm104-signup-cooldown-390');

 await nav(new URL('/?tournament='+cm52Id+'&cm52=draw',base).href);
 await waitText(x=>x.text.includes('حذفی آزمایشی منچ')&&x.text.includes('نمودار حذفی'));
 const drawFit=await ev(`(()=>{const page=document.querySelector('.r09-page'),pkd=page?.querySelector('.pkd'),sc=pkd?.querySelector('.pkd-scroll');if(!sc)return false;const r=sc.getBoundingClientRect();return r.left>=12&&r.right<=document.documentElement.clientWidth-12&&document.documentElement.scrollWidth<=document.documentElement.clientWidth&&pkd.querySelectorAll('[data-match]').length===3&&sc.scrollWidth>sc.clientWidth&&!page.querySelector('form')})()`);
 report.checks.push({name:'CM52 Mench bracket retains local scrolling without page overflow',pass:drawFit===true});
 await shot('cm52-mench-bracket-390');
 const refPath='/series3/#series3-dashboard';report.series3ReferenceUrl=refPath;await nav(new URL(refPath,base).href);await waitText(x=>x.text.includes('مسیر قهرمانی · سری سوم')&&x.text.includes('گروه‌ها و نتایج'),25000);await ev('(()=>[...document.querySelectorAll("button")].find(x=>x.innerText.includes("گروه‌ها و نتایج"))?.click())()');await ev('(()=>document.querySelector("details summary")?.click())()');const refLoaded=await waitText(x=>x.text.includes('سری سوم'),25000);for(let n=0;n<100;n++){report.series3Tokens=await tokens();if(report.series3Tokens.tableCount>0)break;await delay(200)}await delay(300);report.series3Text=(refLoaded?.text||'').slice(0,2500);report.series3Calls=await ev('window.__r140Calls||[]');report.series3ReferenceLoaded=Boolean(refLoaded?.text.includes('سری سوم')&&report.series3Tokens.visibleTableCount>0);await shot('series3-approved-390x844');
 await nav(new URL('/#temporary-competition-entry',base).href);
 const h=await waitText(x=>x.text.includes('سری چهارم تخته‌نرد')&&x.text.includes('در حال برگزاری'));report.homeLinks=await ev('(()=>[...document.querySelectorAll("a[href]")].map(a=>({text:a.innerText.trim(),href:a.getAttribute("href")})))()');const home=await ev('(()=>({text:document.body.innerText.slice(0,8000),calls:window.__r140Calls||[]}))()');report.home=home;const link=await ev('(()=>{const card=[...document.querySelectorAll(".tournament-directory__card")].find(x=>/سری چهارم تخته‌نرد/.test(x.innerText));const a=card?.querySelector("a[href]");return a?{title:card.querySelector("h3")?.innerText,action:a.innerText.trim(),aria:a.getAttribute("aria-label"),href:a.getAttribute("href")}:null})()');
 report.checks.push({name:'guest active series4 card',pass:!!link,detail:link});report.checks.push({name:'card destination /series4/',pass:!!link&&link.href==='/series4/'});
 await ev('(()=>document.querySelector(".tournament-directory__card a[aria-label*=\\"سری چهارم تخته‌نرد\\"]")?.click())()');const click=await waitLocation(u=>u.includes('/series4/'));report.checks.push({name:'card navigation',pass:new URL(click).pathname==='/series4/',detail:click});
 const hist=await cdp('Page.getNavigationHistory',{},session);if(hist.entries[hist.currentIndex-1]){await cdp('Page.navigateToHistoryEntry',{entryId:hist.entries[hist.currentIndex-1].id},session);await delay(300);const b=await ev('location.href');report.checks.push({name:'browser back',pass:b.includes('#temporary-competition-entry'),detail:b})}
 await nav(new URL('/series4/',base).href);
 // The table tab label exists before the async fixture arrives. Wait for the
 // actual mocked read and all eight rendered group tables, not that label.
 let guestReady=false;
 for(let i=0;i<100;i++){
  guestReady=await ev('location.pathname==="/series4/"&&document.body.innerText.includes("گروه A")&&document.querySelectorAll("table").length===8&&(window.__r140Calls||[]).some(x=>x.endsWith("/rpc/plato_temp_public_series4_active"))');
  if(guestReady)break;
  await delay(200);
 }
 if(!guestReady)throw Error('Series 4 synthetic guest fixture not loaded within 20s: '+JSON.stringify(await ev('({path:location.pathname,visibility:document.visibilityState,tables:document.querySelectorAll("table").length,calls:window.__r140Calls||[]})')));
 const s=await ev('(()=>{const e=document.documentElement,b=document.body,ts=[...document.querySelectorAll("table")].map(t=>({sw:t.scrollWidth,cw:t.clientWidth,h:[...t.querySelectorAll("th")].map(x=>x.getBoundingClientRect().width>0)}));return {text:b.innerText.slice(0,20000),tabs:[...document.querySelectorAll("[role=tab]")].map(x=>x.innerText.trim()),tables:ts,width:{sw:e.scrollWidth,cw:e.clientWidth,bs:b.scrollWidth,bc:b.clientWidth},guest:{cookies:document.cookie.length,local:Object.keys(localStorage).length,session:Object.keys(sessionStorage).length},calls:window.__r140Calls||[]}})()');
 report.series4Tokens=await tokens();report.series4=s;await shot('series4-candidate-390x844');
 report.checks.push({name:'controlled guest data loaded',pass:/گروه A/.test(s.text)&&s.calls.some(x=>x.endsWith('/rpc/plato_temp_public_series4_active')),detail:{calls:s.calls,groups:(s.text.match(/جدول گروه/g)||[]).length}});
 report.checks.push({name:'summary absent',pass:!s.tabs.some(x=>x.includes('خلاصه'))&&!s.text.includes('خلاصهٔ مسابقه'),detail:s.tabs});
 report.checks.push({name:'no page horizontal overflow',pass:s.width.sw<=s.width.cw&&s.width.bs<=s.width.bc,detail:s.width});
 report.checks.push({name:'all eight group tables fit and headers visible',pass:s.tables.length===8&&s.tables.every(t=>t.sw<=t.cw&&t.h.length>=7&&t.h.every(Boolean)),detail:s.tables});
 report.checks.push({name:'guest storage is empty',pass:s.guest.cookies===0&&s.guest.local===0&&s.guest.session===0,detail:s.guest});
 await ev('(()=>[...document.querySelectorAll("[role=tab]")].find(x=>x.innerText.includes("برنامه و نتایج"))?.click())()');await delay(200);
 const collapsed=await ev('(()=>[...document.querySelectorAll("button.series4-round-heading")].filter(x=>x.innerText.includes("مرحلهٔ گروهی")).map(x=>({expanded:x.getAttribute("aria-expanded"),label:x.innerText,hidden:document.getElementById(x.getAttribute("aria-controls"))?.hidden})))()');
 await shot('series4-schedule-collapsed-390x844');
 report.checks.push({name:'day cards show date/count while initially closed',pass:collapsed.length===3&&collapsed.every(x=>x.expanded==='false'&&x.hidden&&/روز/.test(x.label)&&/۱۶ مسابقه/.test(x.label)&&x.label.includes('آذر')&&x.label.includes('۱۴۰۵')),detail:collapsed});
 await ev('(()=>[...document.querySelectorAll("button.series4-round-heading")].filter(x=>x.innerText.includes("مرحلهٔ گروهی")).forEach(x=>x.click()))()');await delay(100);
 const opened=await ev('(()=>{const buttons=[...document.querySelectorAll("button.series4-round-heading")].filter(x=>x.innerText.includes("مرحلهٔ گروهی"));const sections=[...document.querySelectorAll(".series4-section-list > section")];const groups=sections.filter(s=>s.querySelector("button.series4-round-heading")?.innerText.includes("مرحلهٔ گروهی"));return {buttons:buttons.map(x=>({expanded:x.getAttribute("aria-expanded"),hidden:document.getElementById(x.getAttribute("aria-controls"))?.hidden})),count:groups.reduce((n,s)=>n+s.querySelectorAll(".series4-fixture").length,0),dates:[...new Set([...document.querySelectorAll("time[datetime]")].map(x=>x.getAttribute("datetime")))].sort()}})()');
 await ev('(()=>document.querySelector("button.series4-round-heading")?.click())()');await delay(80);const retoggle=await ev('document.querySelector("button.series4-round-heading")?.getAttribute("aria-expanded")');await ev('(()=>document.querySelector("button.series4-round-heading")?.click())()');await delay(80);
 const sch=await ev('document.body.innerText'),gi=await ev('(()=>{const sections=[...document.querySelectorAll(".series4-section-list > section")];const knockout=sections.filter(s=>["یک‌هشتم نهایی","یک‌چهارم نهایی","نیمه‌نهایی","رده‌بندی","فینال"].includes(s.querySelector("h2")?.innerText));return {head:[...document.querySelectorAll(".series4-round-heading")].map(x=>x.innerText),dates:[...new Set([...document.querySelectorAll("time[datetime]")].map(x=>x.getAttribute("datetime")))].sort(),groupFixtureCount:sections.filter(s=>s.querySelector("button.series4-round-heading")?.innerText.includes("مرحلهٔ گروهی")).reduce((n,s)=>n+s.querySelectorAll(".series4-fixture").length,0),knockoutCounts:knockout.map(s=>({stage:s.querySelector("h2")?.innerText,count:s.querySelectorAll(".series4-fixture").length}))}})()');
 await shot('series4-schedule-expanded-390x844');report.schedule={groupInfo:gi,text:sch.slice(0,15000),collapsed,opened,retoggle};
 report.checks.push({name:'day card tap toggles closed and open',pass:retoggle==='false'&&opened.buttons.length===3&&opened.buttons.every(x=>x.expanded==='true'&&!x.hidden),detail:{retoggle,opened:opened.buttons}});
 report.schedule={groupInfo:gi,text:sch.slice(0,15000)};
 report.checks.push({name:'group games by days and dates',pass:['روز ۱ مرحلهٔ گروهی','روز ۲ مرحلهٔ گروهی','روز ۳ مرحلهٔ گروهی'].every(x=>gi.head.some(y=>y.includes(x)))&&JSON.stringify(gi.dates)===JSON.stringify(['2026-12-12','2026-12-13','2026-12-14']),detail:gi});
 report.checks.push({name:'48 group fixtures shown in day sections',pass:gi.groupFixtureCount===48,detail:gi.groupFixtureCount});
 report.checks.push({name:'16 knockout fixtures by required stages',pass:JSON.stringify(gi.knockoutCounts.map(x=>x.count))===JSON.stringify([8,4,2,1,1]),detail:gi.knockoutCounts});
 report.checks.push({name:'knockout schedule has five categories and 16 ids',pass:['یک‌هشتم نهایی','یک‌چهارم نهایی','نیمه‌نهایی','رده‌بندی','فینال','R16-1','R16-8','R8-1','R8-4','R4-1','R4-2','R2-1','THIRD-1'].every(x=>sch.includes(x))});
 report.checks.push({name:'saved slots and feeder paths shown',pass:/نفر اول گروه/.test(sch)&&/برندهٔ بازی/.test(sch)&&/بازندهٔ بازی/.test(sch)});
 await ev('(()=>[...document.querySelectorAll("[role=tab]")].find(x=>x.innerText.includes("مسیر تا قهرمانی"))?.click())()');await delay(200);const br=await ev('document.body.innerText');
 const bracketRows=await ev('(()=>[...document.querySelectorAll(".series4-section-list > section")].map(s=>({stage:s.querySelector("h2")?.innerText,count:s.querySelectorAll(".series4-knockout-list article").length})).filter(x=>x.count))()');
 report.checks.push({name:'saved bracket route and 16 match slots',pass:JSON.stringify(bracketRows.map(x=>x.count))===JSON.stringify([8,4,2,1,1]),detail:bracketRows});
 report.checks.push({name:'all five bracket labels and feeders',pass:['یک‌هشتم نهایی','یک‌چهارم نهایی','نیمه‌نهایی','رده‌بندی','فینال'].every(x=>br.includes(x))&&/برندهٔ بازی/.test(br)&&/بازندهٔ بازی/.test(br)});
 const pendingFeeders=await ev(`(()=>[...document.querySelectorAll('.series4-knockout-list .series4-side bdi')].map(slot=>slot.textContent.trim()).filter(text=>/^(برنده|بازنده)ٔ بازی [A-Z0-9-]+$/.test(text)))()`);
 const expectedPendingFeeders=[
  ...Array.from({length:8},(_,i)=>'برندهٔ بازی R16-'+(i+1)),
  ...Array.from({length:4},(_,i)=>'برندهٔ بازی R8-'+(i+1)),
  ...[1,2].map(n=>'بازندهٔ بازی R4-'+n),...[1,2].map(n=>'برندهٔ بازی R4-'+n),
 ];
 report.checks.push({name:'synthetic unresolved bracket retains all 16 exact feeder labels',pass:JSON.stringify(pendingFeeders)===JSON.stringify(expectedPendingFeeders),detail:pendingFeeders});
 await nav(new URL('/series4-predictions?r140=qualified',base).href);await waitText(x=>x.text.includes('R141 Synthetic Match Forecast'));
 const predictionView=await ev('(()=>{const cards=[...document.querySelectorAll("article")];const active=cards.find(x=>x.innerText.includes("R141 Synthetic Match Forecast"));const future=cards.find(x=>x.innerText.includes("R141 Future Forecast"));const closed=cards.find(x=>x.innerText.includes("R141 Closed Forecast"));const select=active?.querySelector("select");return {activeText:active?.innerText||"",options:select?[...select.options].map(x=>({value:x.value,text:x.innerText})):[],futureText:future?.innerText||"",futureForm:!!future?.querySelector("form"),closedText:closed?.innerText||"",closedForm:!!closed?.querySelector("form"),overflow:document.documentElement.scrollWidth>document.documentElement.clientWidth}})()');
 report.checks.push({name:'series4 prediction displays current IDs while preserving accepted option values',pass:predictionView.activeText.includes('LEiL4')&&!predictionView.activeText.includes('lleiila')&&predictionView.options.some(x=>x.value==='lleiila'&&x.text==='LEiL4')&&predictionView.options.some(x=>x.value==='GuestB'),detail:predictionView.options});
 await waitText(x=>x.text.includes('حذفی · B1 مقابل A1'));
 const knockoutOptions=await ev(`(()=>{const card=[...document.querySelectorAll('article')].find(x=>x.innerText.includes('R141 Synthetic Knockout Forecast'));return [...(card?.querySelector('select')?.options||[])].filter(x=>x.value).map(x=>[x.value,x.textContent.trim()]);})()`);
 report.checks.push({name:'public Series 4 knockout fixture updates labels and preserves reversed stored values',
  pass:JSON.stringify(knockoutOptions)===JSON.stringify([['b1','B1'],['a1','A1']]),detail:knockoutOptions});
 report.checks.push({name:'series4 prediction start/end and response open/closed state',pass:predictionView.futureText.includes('پیش‌بینی هنوز شروع نشده')&&!predictionView.futureForm&&predictionView.closedText.includes('مهلت شرکت در پیش‌بینی بسته است')&&!predictionView.closedForm&&!predictionView.overflow,detail:{future:predictionView.futureText,closed:predictionView.closedText,overflow:predictionView.overflow}});
 await nav(new URL('/series4-predictions?r140=semi',base).href);
 await waitText(x=>x.text.includes('Synthetic_E_one مقابل Synthetic_E_two'));
 const semiForm=await ev(`(()=>{const card=document.getElementById('campaign-r141-semi-slots');return [...(card?.querySelectorAll('select')||[])].map(select=>[...select.options].filter(o=>o.value).map(o=>[o.value,o.textContent.trim()]));})()`);
 report.checks.push({name:'both semifinals show official player labels without changing legacy answers',pass:JSON.stringify(semiForm)===JSON.stringify([[['E1','Synthetic_E_one'],['E2','Synthetic_E_two']],[['D2','Synthetic_D_two'],['F2','Synthetic_F_two']]]),detail:semiForm});
 await nav(new URL('/series4/?r140=qualified',base).href);
 await nav(new URL('/series4/?r140=qualified',base).href);await waitText(x=>x.text.includes('گروه A')&&x.text.includes('قهرمان'));await ev('(()=>[...document.querySelectorAll("[role=tab]")].find(x=>x.innerText.includes("برنامه و نتایج"))?.click())()');await delay(160);await ev('(()=>[...document.querySelectorAll("button.series4-round-heading")].find(x=>x.innerText.includes("روز ۱ مرحلهٔ گروهی"))?.click())()');await delay(120);
 const displayCheck=await ev('(()=>{const fixture=document.querySelector("#series4-day-2026-12-12 .series4-fixture");const players=[...fixture.querySelectorAll(".series4-contestants>bdi")];const a=players[0]?.getBoundingClientRect(),b=players[1]?.getBoundingClientRect();const score=fixture.querySelector(".series4-contestants>strong");return {text:score?.innerText,dir:score?.getAttribute("dir"),label:score?.getAttribute("aria-label"),a:players[0]?.innerText,b:players[1]?.innerText,aOnRight:!!a&&!!b&&a.x>b.x}})()');
 report.checks.push({name:'RTL mobile match scores align with their players',pass:displayCheck.text==='۲ : ۵'&&displayCheck.dir==='ltr'&&displayCheck.aOnRight&&displayCheck.label===displayCheck.a+': ۵؛ '+displayCheck.b+': ۲',detail:displayCheck});
await ev('(()=>[...document.querySelectorAll("[role=tab]")].find(x=>x.innerText.includes("مسیر تا قهرمانی"))?.click())()');await delay(200);const qualifiedRows=await ev('(()=>[...document.querySelectorAll(".series4-section-list > section")].map(s=>({stage:s.querySelector("h2")?.innerText,rows:[...s.querySelectorAll(".series4-knockout-list article")].map(r=>r.innerText)})))()');const byStage=Object.fromEntries(qualifiedRows.map(x=>[x.stage,x.rows]));
 report.checks.push({name:'qualified names replace draw placeholders',pass:JSON.stringify(byStage['یک‌هشتم نهایی']||[]).includes('A1')&&JSON.stringify(byStage['یک‌هشتم نهایی']||[]).includes('F2')&&!JSON.stringify(byStage['یک‌هشتم نهایی']||[]).includes('نفر اول گروه A'),detail:byStage['یک‌هشتم نهایی']?.[0]});
 report.checks.push({name:'automatic winners reach quarterfinal, semifinal, final',pass:(byStage['یک‌چهارم نهایی']?.[0]||'').includes('A1')&&(byStage['نیمه‌نهایی']?.[0]||'').includes('D1')&&(byStage['فینال']?.[0]||'').includes('A1'),detail:{quarter:byStage['یک‌چهارم نهایی']?.[0],semi:byStage['نیمه‌نهایی']?.[0],final:byStage['فینال']?.[0]}});
 report.checks.push({name:'semifinal losers flow into third place',pass:(byStage['رده‌بندی']?.[0]||'').includes('D1')&&(byStage['رده‌بندی']?.[0]||'').includes('E1'),detail:byStage['رده‌بندی']?.[0]});
 await cdp('Page.reload',{ignoreCache:true},session);await waitText(x=>x.text.includes('گروه A')||x.text.includes('جدول'));report.checks.push({name:'direct route refresh',pass:(await ev('location.pathname'))==='/series4/'});
 report.visualComparison={sameViewport:true,series3:report.series3Tokens,series4:report.series4Tokens,note:'Visual screenshots use public Series 3 reference and controlled synthetic Series 4 data.'};
 report.checks.push({name:'series3/candidate viewport capture with loaded reference content',pass:report.series3ReferenceLoaded===true&&report.series3Tokens.width===390&&report.series4Tokens.width===390&&report.series3Tokens.visibleTableCount>=1&&report.series4Tokens.tableCount===8,detail:{referenceLoaded:report.series3ReferenceLoaded,referenceTables:report.series3Tokens.tableCount,candidateTables:report.series4Tokens.tableCount,comparison:report.visualComparison}});
}catch(e){report.fatal=String(e&&e.stack||e)}
finally{try{await writeFile(dir+'/report.json',JSON.stringify(report,null,2))}catch{}if(chrome)chrome.kill('SIGTERM');if(server)server.kill('SIGTERM');await delay(100);try{await rm(profile,{recursive:true,force:true})}catch{}}
console.log(JSON.stringify(report,null,2));if(report.fatal||report.checks.some(x=>!x.pass))process.exitCode=1;
