import {spawn} from 'node:child_process';
import {access,mkdir,rm,writeFile} from 'node:fs/promises';
import {setTimeout as delay} from 'node:timers/promises';
import {randomUUID} from 'node:crypto';
const base=new URL(process.env.SERIES4_CANDIDATE_URL||'http://127.0.0.1:4173');
const ref=process.env.SERIES3_REFERENCE_URL||'https://platoland.org/series3/';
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
const mock='(()=>{if(location.hostname!=="127.0.0.1")return;const payload='+JSON.stringify(JSON.stringify(data))+';const qualifiedPayload='+JSON.stringify(JSON.stringify(qualifiedData))+';const old=window.fetch.bind(window);window.__r140Calls=[];window.fetch=async(i,o)=>{const u=new URL(typeof i==="string"?i:i.url,location.href);if(u.hostname.endsWith(".supabase.co")){let b="[]";if(u.pathname.endsWith("/rpc/plato_temp_public_series4_active"))b=location.search.includes("r140=qualified")?qualifiedPayload:payload;else if(u.pathname.endsWith("/rpc/plato_public_prediction_series_status"))b=JSON.stringify({lifecycle_status:"started"});else if(u.pathname.endsWith("/rpc/plato_temp_public_series3_active"))b=JSON.stringify({active:true,stages:[]});else if(u.pathname.includes("/functions/v1/plato-land-black-friday-registration"))b=JSON.stringify({archived:true});window.__r140Calls.push(u.pathname);return new Response(b,{status:200,headers:{"content-type":"application/json","access-control-allow-origin":"*","access-control-allow-headers":"*","access-control-allow-methods":"GET,POST,OPTIONS","content-range":"0-0/*"}})}return old(i,o)}})();';
const report={chrome:null,viewport:{width:390,height:844,dpr:3},candidateServer:'loopback only',candidateData:'controlled synthetic fixture; fetch stub prevents Supabase service calls',guestProfile:true,checks:[],screenshots:[]};
let server,chrome,session,buf='',seq=0;const pending=new Map(),events=[];
async function waitHttp(){for(let i=0;i<80;i++){try{const r=await fetch(base);if(r.ok)return}catch{}await delay(250)}throw new Error('Loopback preview did not start')}
await mkdir(dir,{recursive:true});
server=spawn('npx',['vite','preview','--host','127.0.0.1','--port','4173','--strictPort'],{stdio:'ignore'});await waitHttp();
chrome=spawn(chromePath,['--headless=new','--no-sandbox','--disable-gpu','--disable-dev-shm-usage','--remote-debugging-pipe','--user-data-dir='+profile,'about:blank'],{stdio:['ignore','ignore','pipe','pipe','pipe']});
chrome.stdio[4].setEncoding('utf8');chrome.stdio[4].on('data',c=>{buf+=c;let n;while((n=buf.indexOf('\0'))>=0){const raw=buf.slice(0,n);buf=buf.slice(n+1);if(!raw)continue;let x;try{x=JSON.parse(raw)}catch{continue}if(x.id&&pending.has(x.id)){const p=pending.get(x.id);pending.delete(x.id);x.error?p.reject(Error(x.error.message)):p.resolve(x.result)}else events.push(x)}});
function cdp(method,params={},sid){const n=++seq;return new Promise((resolve,reject)=>{pending.set(n,{resolve,reject});chrome.stdio[3].write(JSON.stringify({id:n,method,params,...(sid?{sessionId:sid}:{})})+'\0');setTimeout(()=>{if(pending.has(n)){pending.delete(n);reject(Error('CDP timeout '+method))}},20000).unref?.()})}
async function ev(expr){const r=await cdp('Runtime.evaluate',{expression:expr,returnByValue:true,awaitPromise:true},session);if(r.exceptionDetails)throw Error(r.exceptionDetails.text);return r.result.value}
async function nav(url){events.length=0;await cdp('Page.navigate',{url},session);for(let i=0;i<250;i++){if(events.some(x=>x.method==='Page.loadEventFired'&&x.sessionId===session))break;await delay(100)}}
async function waitText(test,ms=20000){let x;for(let i=0;i<ms/250;i++){x=await ev('(()=>({text:document.body&&document.body.innerText||"",ready:document.readyState}))()');if(test(x))return x;await delay(250)}return x}
async function waitLocation(test,ms=5000){for(let i=0;i<ms/100;i++){const u=await ev('location.href');if(test(u))return u;await delay(100)}return await ev('location.href')}
async function shot(name){const x=await cdp('Page.captureScreenshot',{format:'png',captureBeyondViewport:false},session);const path=dir+'/'+name+'.png';await writeFile(path,Buffer.from(x.data,'base64'));report.screenshots.push(path)}
async function tokens(){return ev('(()=>{const e=document.querySelector("header")||document.body,c=getComputedStyle(e),h=document.querySelector("h1"),s=h&&getComputedStyle(h);return {headerWidth:Math.round(e.getBoundingClientRect().width),headerBg:c.backgroundColor,font:s&&s.fontFamily,titleSize:s&&s.fontSize,titleColor:s&&s.color,width:document.documentElement.clientWidth,scrollWidth:document.documentElement.scrollWidth,tableCount:document.querySelectorAll("table").length,heading:h?.innerText}})()')}
try{
 report.chrome=chromePath;
 const t=await cdp('Target.createTarget',{url:'about:blank'}),a=await cdp('Target.attachToTarget',{targetId:t.targetId,flatten:true});session=a.sessionId;
 await cdp('Page.enable',{},session);await cdp('Runtime.enable',{},session);await cdp('Page.addScriptToEvaluateOnNewDocument',{source:mock},session);
 await cdp('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:3,mobile:true,screenWidth:390,screenHeight:844},session);
 await nav(ref);await waitText(x=>x.ready==='complete'&&x.text.length>300,25000);await delay(800);report.series3Tokens=await tokens();await shot('series3-approved-390x844');
 await nav(new URL('/#temporary-competition-entry',base).href);
 const h=await waitText(x=>x.text.includes('سری چهارم تخته‌نرد')&&x.text.includes('در حال برگزاری'));const home=await ev('(()=>({text:document.body.innerText.slice(0,8000),calls:window.__r140Calls||[]}))()');report.home=home;const link=await ev('(()=>{const card=[...document.querySelectorAll(".tournament-directory__card")].find(x=>/سری چهارم تخته‌نرد/.test(x.innerText));const a=card?.querySelector("a[href]");return a?{title:card.querySelector("h3")?.innerText,action:a.innerText.trim(),aria:a.getAttribute("aria-label"),href:a.getAttribute("href")}:null})()');
 report.checks.push({name:'guest active series4 card',pass:!!link,detail:link});report.checks.push({name:'card destination /series4/',pass:!!link&&link.href==='/series4/'});
 await ev('(()=>document.querySelector(".tournament-directory__card a[aria-label*=\\"سری چهارم تخته‌نرد\\"]")?.click())()');const click=await waitLocation(u=>u.includes('/series4/'));report.checks.push({name:'card navigation',pass:new URL(click).pathname==='/series4/',detail:click});
 const hist=await cdp('Page.getNavigationHistory',{},session);if(hist.entries[hist.currentIndex-1]){await cdp('Page.navigateToHistoryEntry',{entryId:hist.entries[hist.currentIndex-1].id},session);await delay(300);const b=await ev('location.href');report.checks.push({name:'browser back',pass:b.includes('#temporary-competition-entry'),detail:b})}
 await nav(new URL('/series4/',base).href);await waitText(x=>x.text.includes('گروه A')||x.text.includes('جدول'));await delay(300);
 const s=await ev('(()=>{const e=document.documentElement,b=document.body,ts=[...document.querySelectorAll("table")].map(t=>({sw:t.scrollWidth,cw:t.clientWidth,h:[...t.querySelectorAll("th")].map(x=>x.getBoundingClientRect().width>0)}));return {text:b.innerText.slice(0,20000),tabs:[...document.querySelectorAll("[role=tab]")].map(x=>x.innerText.trim()),tables:ts,width:{sw:e.scrollWidth,cw:e.clientWidth,bs:b.scrollWidth,bc:b.clientWidth},guest:{cookies:document.cookie.length,local:Object.keys(localStorage).length,session:Object.keys(sessionStorage).length},calls:window.__r140Calls||[]}})()');
 report.series4Tokens=await tokens();report.series4=s;await shot('series4-candidate-390x844');
 report.checks.push({name:'controlled guest data loaded',pass:/گروه A/.test(s.text)&&s.calls.some(x=>x.endsWith('/rpc/plato_temp_public_series4_active')),detail:{calls:s.calls,groups:(s.text.match(/جدول گروه/g)||[]).length}});
 report.checks.push({name:'summary absent',pass:!s.tabs.some(x=>x.includes('خلاصه'))&&!s.text.includes('خلاصهٔ مسابقه'),detail:s.tabs});
 report.checks.push({name:'no page horizontal overflow',pass:s.width.sw<=s.width.cw&&s.width.bs<=s.width.bc,detail:s.width});
 report.checks.push({name:'all eight group tables fit and headers visible',pass:s.tables.length===8&&s.tables.every(t=>t.sw<=t.cw&&t.h.length>=7&&t.h.every(Boolean)),detail:s.tables});
 report.checks.push({name:'guest storage is empty',pass:s.guest.cookies===0&&s.guest.local===0&&s.guest.session===0,detail:s.guest});
 await ev('(()=>[...document.querySelectorAll("[role=tab]")].find(x=>x.innerText.includes("برنامه و نتایج"))?.click())()');await delay(200);
 const sch=await ev('document.body.innerText'),gi=await ev('(()=>{const sections=[...document.querySelectorAll(".series4-section-list > section")];const groups=sections.filter(s=>s.querySelector("h2")?.innerText.startsWith("روز "));const knockout=sections.filter(s=>["یک‌هشتم نهایی","یک‌چهارم نهایی","نیمه‌نهایی","رده‌بندی","فینال"].includes(s.querySelector("h2")?.innerText));return {head:[...document.querySelectorAll(".series4-round-heading")].map(x=>x.innerText),dates:[...new Set([...document.querySelectorAll("time[datetime]")].map(x=>x.getAttribute("datetime")))].sort(),groupFixtureCount:groups.reduce((n,s)=>n+s.querySelectorAll(".series4-fixture").length,0),knockoutCounts:knockout.map(s=>({stage:s.querySelector("h2")?.innerText,count:s.querySelectorAll(".series4-fixture").length}))}})()');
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
 await nav(new URL('/series4/?r140=qualified',base).href);await waitText(x=>x.text.includes('گروه A')&&x.text.includes('قهرمان'));await ev('(()=>[...document.querySelectorAll("[role=tab]")].find(x=>x.innerText.includes("مسیر تا قهرمانی"))?.click())()');await delay(200);const qualifiedRows=await ev('(()=>[...document.querySelectorAll(".series4-section-list > section")].map(s=>({stage:s.querySelector("h2")?.innerText,rows:[...s.querySelectorAll(".series4-knockout-list article")].map(r=>r.innerText)})))()');const byStage=Object.fromEntries(qualifiedRows.map(x=>[x.stage,x.rows]));
 report.checks.push({name:'qualified names replace draw placeholders',pass:JSON.stringify(byStage['یک‌هشتم نهایی']||[]).includes('A1')&&JSON.stringify(byStage['یک‌هشتم نهایی']||[]).includes('F2')&&!JSON.stringify(byStage['یک‌هشتم نهایی']||[]).includes('نفر اول گروه A'),detail:byStage['یک‌هشتم نهایی']?.[0]});
 report.checks.push({name:'automatic winners reach quarterfinal, semifinal, final',pass:(byStage['یک‌چهارم نهایی']?.[0]||'').includes('A1')&&(byStage['نیمه‌نهایی']?.[0]||'').includes('D1')&&(byStage['فینال']?.[0]||'').includes('A1'),detail:{quarter:byStage['یک‌چهارم نهایی']?.[0],semi:byStage['نیمه‌نهایی']?.[0],final:byStage['فینال']?.[0]}});
 report.checks.push({name:'semifinal losers flow into third place',pass:(byStage['رده‌بندی']?.[0]||'').includes('D1')&&(byStage['رده‌بندی']?.[0]||'').includes('E1'),detail:byStage['رده‌بندی']?.[0]});
 await cdp('Page.reload',{ignoreCache:true},session);await waitText(x=>x.text.includes('گروه A')||x.text.includes('جدول'));report.checks.push({name:'direct route refresh',pass:(await ev('location.pathname'))==='/series4/'});
 report.visualComparison={sameViewport:true,series3:report.series3Tokens,series4:report.series4Tokens,note:'Visual screenshots use public Series 3 reference and controlled synthetic Series 4 data.'};
 report.checks.push({name:'series3/candidate viewport capture',pass:report.series3Tokens.width===390&&report.series4Tokens.width===390,detail:report.visualComparison});
}catch(e){report.fatal=String(e&&e.stack||e)}
finally{try{await writeFile(dir+'/report.json',JSON.stringify(report,null,2))}catch{}if(chrome)chrome.kill('SIGTERM');if(server)server.kill('SIGTERM');await delay(100);try{await rm(profile,{recursive:true,force:true})}catch{}}
console.log(JSON.stringify(report,null,2));if(report.fatal||report.checks.some(x=>!x.pass))process.exitCode=1;