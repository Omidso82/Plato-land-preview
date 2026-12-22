// CM65: render the real owner components on loopback; all tournament API traffic is synthetic.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {access,mkdtemp,rm,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {setTimeout as delay} from 'node:timers/promises';
import {createServer} from 'vite';

const chromePath=await (async()=>{for(const path of ['/usr/bin/google-chrome','/usr/bin/google-chrome-stable','/opt/google/chrome/chrome','/usr/bin/chromium'])try{await access(path);return path}catch{}throw Error('Chrome unavailable')})();
const profile=await mkdtemp(join(tmpdir(),'cm65-browser-'));
const html='cm65-test-fixture.html',fixture='src/cm65-test-fixture.tsx';
let server,chrome,session,seq=0,buf='',createdHtml=false,createdFixture=false;
const pending=new Map();
const source=String.raw`import React from 'react';
import {createRoot} from 'react-dom/client';
const params=new URLSearchParams(location.search);
const publication=params.get('publication');
const syntheticPublicTitle=publication==='football'?'لیگ فوتبال مصنوعی':'مانستر مصنوعی';
const mode=params.get('mode');const owner=mode!=='delegate',readOnly=mode==='readonly';
const events=['unlocked','locked-a','locked-b','unpublished'].map(id=>({id,title:'Synthetic '+id,status:'published'}));
const getToken=async()=> 'synthetic-owner-only';
const requests:any[]=[];(window as any).__cm65Requests=requests;
const nativeFetch=window.fetch.bind(window);
window.fetch=async (input,init)=>{
 const url=new URL(typeof input==='string'?input:input instanceof URL?input.href:input.url,location.href);
 const endpoint=url.pathname.split('/').pop(),id=url.searchParams.get('id');
 if(publication&&endpoint==='tournament_public_experience'){
  const body=JSON.parse(String(init?.body));
  if(body.p_tournament_id!==params.get('id'))throw Error('CM106 metadata event mismatch');
  requests.push({endpoint,id:body.p_tournament_id,method:'READ'});
  return new Response(JSON.stringify(publication==='error'?{message:'Synthetic read error'}:{
   title:syntheticPublicTitle,game:publication==='football'?'فوتبال':'مانستر',description:'توضیحات واقعی مصنوعی',rules:'قوانین معتبر مصنوعی',capacity:publication==='football'?32:24,prize:'جایزه مصنوعی',
   registration_starts_at:'2026-12-19T18:30:00Z',starts_at:'2026-12-26T17:30:00Z',status:'published',registration_available:publication!=='closed',registration_upcoming:false,bracket:null
  }),{status:publication==='error'?503:200,headers:{'Content-Type':'application/json'}});
 }
 if(publication&&endpoint==='published-tournaments'){
  if(id!==params.get('id')||init?.method==='POST')throw Error('CM106 publication event mismatch or mutation');
  requests.push({endpoint,id,method:'GET'});
  return new Response(JSON.stringify({id,title:syntheticPublicTitle,team:false,format:publication==='football'?'groups_knockout':'knockout_only',archived:publication==='archive',status:publication==='archive'?'completed':'published',roster:publication==='monster'?[{publicId:'public-player',displayName:'بازیکن مصنوعی'}]:[],groups:[],groupMatches:[],knockoutMatches:[]}),{status:200,headers:{'Content-Type':'application/json'}});
 }
 if(!['adaptive-tournament','universal-prediction-admin','universal-prediction','published-tournaments'].includes(endpoint??'')){
  if(url.origin===location.origin)return nativeFetch(input,init);
  throw Error('External requests forbidden');
 }
 const body=init?.method==='POST'?JSON.parse(String(init.body)):undefined;
 requests.push({endpoint,id,method:init?.method??'GET',authorization:new Headers(init?.headers).get('Authorization'),body});
 const response=(body:any,status=200)=>new Response(JSON.stringify(body),{status,headers:{'Content-Type':'application/json'}});
 if(init?.method==='POST'){
  if(mode==='football'&&endpoint==='adaptive-tournament'&&body?.kind==='define'){
   events.push({id:'synthetic-football',title:body.title,status:'draft'});return response({id:'synthetic-football'});
  }
  throw Error('Unexpected mutation');
 }
 if(endpoint==='adaptive-tournament'){
  if(!id)return response({events,owner,readOnly,series:[],...(mode==='football'?{games:[{game_code:'football',game_label:'فوتبال',league_code:'football'},{game_code:'monster',game_label:'مانستر',league_code:'monster'}]}:{})});
  return response({event:events.find(e=>e.id===id),owner,permissions:['registrations'],rules:{format:'knockout_only',rules_revision:1},registrationOpen:id==='unlocked',rosterLocked:id!=='unlocked',publicBracket:false});
 }
 if(endpoint==='published-tournaments')return id==='unpublished'?response({error:'not published'},404):response({groupMatches:[],knockoutMatches:[]});
 return response({questions:[{id:'q-'+id,title:'Question '+id,status:'draft',closes_at:'2027-01-01T00:00:00Z',spec:{kind:'champion',options:[]},own_answer:null,is_open:false}]});
};
// Load Supabase-dependent modules only after installing the synthetic fetch.
const [{default:AdaptiveTournamentAdmin},{default:UniversalPredictionPage},{default:TournamentPublicationPage},{AuthProfileProvider}]=await Promise.all([import('./AdaptiveTournamentAdmin'),import('./UniversalPredictionPage'),import('./TournamentPublicationPage'),import('./AuthProfileContext')]);
createRoot(document.getElementById('root')!).render(publication?<AuthProfileProvider><TournamentPublicationPage/></AuthProfileProvider>:params.has('standalone')?<UniversalPredictionPage getToken={getToken}/>:<AdaptiveTournamentAdmin getToken={getToken}/>);
`;
function cdp(method,params={},sid){return new Promise((resolve,reject)=>{const id=++seq;const timeout=setTimeout(()=>{pending.delete(id);reject(Error('CDP timeout '+method))},15000);pending.set(id,{resolve:x=>{clearTimeout(timeout);resolve(x)},reject:e=>{clearTimeout(timeout);reject(e)}});chrome.stdio[3].write(JSON.stringify({id,method,params,...(sid?{sessionId:sid}:{})})+'\0')})}
async function ev(expression){const r=await cdp('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true},session);if(r.exceptionDetails)throw Error(r.exceptionDetails.text);return r.result.value}
async function waitFor(expression){for(let i=0;i<100;i++){try{if(await ev(expression))return}catch{}await delay(100)}throw Error('Missing UI: '+expression+'; '+JSON.stringify(await ev('({url:location.href,text:document.body?.innerText?.slice(0,500)})')))}
async function navigate(search=''){await cdp('Page.navigate',{url:'http://127.0.0.1:4189/'+html+search},session);await waitFor('location.search==='+JSON.stringify(search)+'&&!!document.querySelector(".p05-admin,.p07-page,.p06-page")')}
const tab='[aria-label="بخش‌های مدیریت"] button';
const hasTab='[...document.querySelectorAll('+JSON.stringify(tab)+')].some(b=>b.textContent==="پیش‌بینی‌ها")';
const openTab='[...document.querySelectorAll('+JSON.stringify(tab)+')].find(b=>b.textContent==="پیش‌بینی‌ها").click()';
const selectEvent=id=>ev('(()=>{const e=document.querySelector(".p05-toolbar select");e.value='+JSON.stringify(id)+';e.dispatchEvent(new Event("change",{bubbles:true}));})()');
try{
 await writeFile(html,'<!doctype html><html lang="fa"><meta name="viewport" content="width=device-width, initial-scale=1"><div id="root"></div><script type="module" src="/'+fixture+'"></script></html>',{flag:'wx'});createdHtml=true;
 await writeFile(fixture,source,{flag:'wx'});createdFixture=true;
 process.env.VITE_P07_PREDICTIONS='true';process.env.VITE_P08_API_TRANSPORT='supabase';
 process.env.VITE_SUPABASE_URL='https://cm106-synthetic.invalid';process.env.VITE_SUPABASE_PUBLISHABLE_KEY='sb_publishable_cm106_synthetic_only';
 server=await createServer({server:{host:'127.0.0.1',port:4189,strictPort:true}});await server.listen();
 chrome=spawn(chromePath,['--headless=new','--no-sandbox','--disable-gpu','--disable-dev-shm-usage','--remote-debugging-pipe','--user-data-dir='+profile,'about:blank'],{stdio:['ignore','ignore','ignore','pipe','pipe']});
 chrome.stdio[4].setEncoding('utf8');chrome.stdio[4].on('data',c=>{buf+=c;let n;while((n=buf.indexOf('\0'))>=0){const raw=buf.slice(0,n);buf=buf.slice(n+1);if(!raw)continue;const x=JSON.parse(raw),p=pending.get(x.id);if(x.method==='Runtime.exceptionThrown')console.error('BROWSER_EXCEPTION',x.params.exceptionDetails.exception?.description??x.params.exceptionDetails.text);if(p){pending.delete(x.id);x.error?p.reject(Error(x.error.message)):p.resolve(x.result)}}});
 const t=await cdp('Target.createTarget',{url:'about:blank'});session=(await cdp('Target.attachToTarget',{targetId:t.targetId,flatten:true})).sessionId;
 await cdp('Page.enable',{},session);await cdp('Runtime.enable',{},session);
 await cdp('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true,screenWidth:390,screenHeight:844},session);
 await navigate('?id=wrong-url-id');await waitFor(hasTab);await ev(openTab);
 await waitFor('document.body.innerText.includes("ابتدا ثبت‌نام را ببندید")');
 assert.equal(await ev('window.__cm65Requests.filter(r=>r.endpoint.includes("prediction")).length'),0);
 for(const id of ['locked-a','locked-b','unpublished']){
  await selectEvent(id);await waitFor('document.querySelector(".p05-card > h2")?.textContent==="Synthetic '+id+'"');await waitFor(hasTab);await ev(openTab);
  await waitFor('document.body.innerText.includes("Question '+id+'")');
  assert.equal(await ev('document.body.innerText.includes("بانک مرکزی بازیکنان")'),false);
  assert.equal(await ev('window.__cm65Requests.some(r=>r.endpoint==="universal-prediction-admin"&&r.id==="'+id+'"&&r.authorization==="Bearer synthetic-owner-only")'),true);
  assert.equal(await ev('window.__cm65Requests.some(r=>r.id==="wrong-url-id"||r.method!=="GET")'),false);
  if(id==='unpublished'){
   await waitFor('document.body.innerText.includes("نسخهٔ عمومی فعال مسابقه در دسترس نیست")');
   assert.equal(await ev('!!document.querySelector(".p07-page form")'),false);
  }else{
   await waitFor('!!document.querySelector(".p07-page form")');
   assert.equal(await ev('[...document.querySelectorAll(".p07-page select option")].map(e=>e.value).join(",")'),'champion,winner,score,custom');
   assert.equal(await ev('document.body.innerText.includes("Question '+(id==='locked-a'?'locked-b':'locked-a')+'")'),false);
  }
 }
 await navigate('?mode=delegate');await waitFor('!!document.querySelector(".p05-card > h2")');assert.equal(await ev(hasTab),false);
 await navigate('?mode=readonly');await waitFor('document.body.innerText.includes("فقط خواندنی")');assert.equal(await ev(hasTab),false);
 await navigate('?standalone=1&id=locked-a');await waitFor('document.body.innerText.includes("Question locked-a")');
 assert.equal(await ev('document.querySelector("h1").textContent'),'پیش‌بینی مسابقه');
 console.log('CM65_PREDICTION_TAB_E2E_PASS: unlocked, two isolated event IDs, unpublished, delegate, read-only, standalone public; no writes');

 // CM66: reproduce the exact mobile draft form with a closed advanced disclosure.
 await navigate('?mode=football');
 await waitFor('!!document.querySelector("select[name=series]")');
 await ev('document.querySelector(".p05-card > summary").click()');
 const fill=(selector,value)=>ev('(()=>{const e=document.querySelector('+JSON.stringify(selector)+');const proto=e instanceof HTMLTextAreaElement?HTMLTextAreaElement.prototype:e instanceof HTMLSelectElement?HTMLSelectElement.prototype:HTMLInputElement.prototype;Object.getOwnPropertyDescriptor(proto,"value").set.call(e,'+JSON.stringify(value)+');e.dispatchEvent(new Event(e instanceof HTMLSelectElement?"change":"input",{bubbles:true}));})()');
 await fill('input[name=title]','Synthetic Football S1');
 await fill('select[name=series]','football');await waitFor('!!document.querySelector("input[name=footballRegularGoals]")');
 assert.equal(await ev('document.querySelector("input[name=footballRegularGoals]").value'),'3');
 assert.equal(await ev('document.querySelector("input[name=footballFinalGoals]").value'),'5');
 await fill('textarea[name=publicRules]','Synthetic football rules');
 await fill('input[name=prize]','Synthetic prize');
 // Explicit third-prize selection controls the fixture, independent of free-form prize text.
 assert.equal(await ev('document.querySelector("select[name=thirdPlacePrize]").required'),true);
 assert.equal(await ev('document.querySelector("select[name=thirdPlacePrize]").value'),'');
 await fill('select[name=thirdPlacePrize]','none');
 assert.equal(await ev('JSON.parse(document.querySelector("form.p05-form details textarea").value).knockout.third_place'),false);
 await fill('select[name=thirdPlacePrize]','awarded');
 assert.equal(await ev('JSON.parse(document.querySelector("form.p05-form details textarea").value).knockout.third_place'),true);
 await fill('input[name=registrationStartDate]','1405/09/28');
 await fill('input[name=registrationStartTime]','22:00');
 await fill('input[name=registrationEndDate]','1405/10/02');
 await fill('input[name=registrationEndTime]','22:00');
 await fill('input[name=startDate]','1405/10/05');
 await fill('input[name=startTime]','21:00');
 const advanced='form.p05-form details textarea';
 assert.equal(await ev('document.querySelector('+JSON.stringify(advanced)+').required'),false);
 assert.equal(await ev('document.querySelector('+JSON.stringify(advanced)+').closest("details").open'),false);
 // Empty advanced JSON used to fail silently. It must now show a visible alert and send no request.
 await fill(advanced,'');
 await ev('document.querySelector("form.p05-form button.gold-button").click()');
 await waitFor('document.querySelector("form.p05-form [role=alert]")?.textContent.includes("قوانین موتور هنوز تکمیل نشده")');
 assert.equal(await ev('window.__cm65Requests.filter(r=>r.method==="POST").length'),0);
 assert.equal(await ev('document.querySelector("input[name=title]").value'),'Synthetic Football S1');
 assert.equal(await ev('document.querySelector("textarea[name=publicRules]").value'),'Synthetic football rules');
 await fill('select[name=series]','monster');await waitFor('!document.querySelector("input[name=footballRegularGoals]")');
 await fill('select[name=series]','football');await waitFor('!!document.querySelector("input[name=footballRegularGoals]")');
 assert.equal(await ev('document.querySelector("form.p05-form").checkValidity()'),false);
 assert.equal(await ev('window.__cm65Requests.filter(r=>r.method==="POST").length'),0);
 await fill('select[name=thirdPlacePrize]','awarded');
 assert.equal(await ev('document.querySelector("form.p05-form").checkValidity()'),true);
 await ev('document.querySelector("form.p05-form button.gold-button").click()');
 await waitFor('window.__cm65Requests.some(r=>r.body?.kind==="define")');
 const body=await ev('window.__cm65Requests.find(r=>r.body?.kind==="define").body');
 assert.equal(body.title,'Synthetic Football S1');assert.equal(body.gameCode,'football');assert.equal(body.capacity,32);
 assert.equal(body.rules.seeding,'ranked');assert.equal(body.rules.group.size,4);assert.equal(body.rules.group.qualifiers,2);
 assert.deepEqual(body.rules.group.points,{win:3,draw:1,loss:0});assert.equal(body.rules.group.score.allow_draw,true);
 assert.equal(body.rules.group.score.winner_min,3);assert.equal(body.rules.group.score.max,3);assert.equal(body.rules.group.score.loser_max,2);
 assert.equal(body.rules.knockout.score.winner_min,3);assert.equal(body.rules.knockout.stage_scores.final.winner_min,5);assert.equal(body.rules.knockout.stage_scores.final.max,5);
 assert.equal(body.rules.knockout.third_place,true);assert.equal(body.rules.knockout.stage_scores.third_place.winner_min,5);assert.equal(body.rules.knockout.stage_scores.third_place.loser_max,4);
 assert.equal(body.details.registrationStartsAt,'2026-12-19T18:30:00.000Z');assert.equal(body.details.publicRules,'Synthetic football rules');assert.equal(body.details.prize,'Synthetic prize');
 await waitFor('document.querySelector("form.p05-form [role=status]")?.textContent.includes("پیش‌نویس مسابقه ساخته شد")');
 console.log('CM66_FOOTBALL_DRAFT_E2E_PASS: original closed JSON field, visible validation, exact 3/5 winner targets, ranked 4x2 group rules, Persian dates, one synthetic define, no production requests');

 // CM106: the real published detail route must not be a blank roster-only view.
 const cm106Id='777c18b8-5500-4bb0-948e-f84377dfd78a';
 for(const kind of ['football','monster','closed','error','archive']){
  await navigate('?publication='+kind+'&id='+cm106Id+'&from=directory-active');
  await waitFor('document.querySelector(".p06-page h1")?.textContent.includes("مصنوعی")');
  if(kind==='archive'){
   assert.equal(await ev('!!document.querySelector(".p06-registration-link")'),false);
   assert.equal(await ev('!!document.querySelector(".p06-event-details")'),false);
   continue;
  }
  if(kind==='error'){
   await waitFor('document.body.innerText.includes("دریافت اطلاعات ثبت‌نام ناموفق بود")');
   assert.equal(await ev('!!document.querySelector(".p06-registration-link")'),false);
   continue;
  }
  await waitFor('document.body.innerText.includes("توضیحات واقعی مصنوعی")');
  assert.equal(await ev('document.body.innerText.includes("جایزه مصنوعی")'),true);
  assert.equal(await ev('document.body.innerText.includes("شروع مسابقه")'),true);
  assert.equal(await ev('document.body.innerText.includes("ظرفیت")'),true);
  await ev('document.querySelector(".p06-event-details summary").click()');
  assert.equal(await ev('document.body.innerText.includes("قوانین معتبر مصنوعی")'),true);
  assert.equal(await ev('document.body.innerText.includes("برنامه و نتایج هنوز در این صفحه منتشر نشده‌اند")'),true);
  assert.equal(await ev('document.documentElement.scrollWidth<=document.documentElement.clientWidth'),true);
  if(kind==='closed'){
   assert.equal(await ev('!!document.querySelector(".p06-registration-link")'),false);
   assert.equal(await ev('document.body.innerText.includes("ثبت‌نام بسته است")'),true);
  }else{
   const link=await ev('document.querySelector(".p06-registration-link")?.getAttribute("href")');
   const dest=new URL(link,'https://platoland.ir');
   assert.equal(dest.searchParams.get('tournament'),cm106Id);
   assert.equal(dest.searchParams.get('from'),'publication-detail');
   assert.equal(dest.searchParams.get('publicationFrom'),'directory-active');
   assert.equal(await ev('document.body.innerText.includes("ثبت‌نام باز")'),true);
   assert.equal(await ev('window.__cm65Requests.some(r=>r.endpoint==="tournament_public_experience"&&r.method==="READ")'),true);
   assert.equal(await ev('window.__cm65Requests.every(r=>r.id==="'+cm106Id+'"&&(r.method==="GET"||r.method==="READ"))'),true);
  }
  if(kind==='monster')assert.equal(await ev('document.querySelector(".p06-roster")?.textContent.includes("بازیکن مصنوعی")'),true);
 }
 console.log('CM106_PUBLIC_DETAIL_E2E_PASS: open football and monster, real information, contextual registration link, closed/error/archived fail closed, mobile fit and safe roster');
}finally{
 chrome?.kill();await server?.close();if(createdHtml)await rm(html,{force:true});if(createdFixture)await rm(fixture,{force:true});await rm(profile,{recursive:true,force:true,maxRetries:5,retryDelay:200});
}
