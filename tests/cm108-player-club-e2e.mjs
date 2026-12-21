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
const source="import React from 'react';\nimport {createRoot} from 'react-dom/client';\nimport './styles.css'; import './typography-overrides.css'; import './vazirmatn-local.css';\nconst params=new URLSearchParams(location.search); const kind=params.get('kind')||'unverified';\nconst calls:any[]=[]; (window as any).__cm108Calls=calls; const external:any[]=[]; (window as any).__cm108External=external;\nconst nativeFetch=window.fetch.bind(window); window.fetch=async (input,init)=>{const u=new URL(typeof input==='string'?input:input instanceof URL?input.href:input.url,location.href);if(u.origin!==location.origin){external.push(u.origin);throw Error('External requests forbidden');}return nativeFetch(input,init);};\nconst [{supabase},{default:RewardsH19}]=await Promise.all([import('./supabase'),import('./RewardsH19')]);\nif(!supabase)throw Error('Synthetic client missing');\n(supabase.auth as any).getUser=async()=>({data:{user:{id:'synthetic-member'}},error:null});\nconst reward='a1111111-1111-4111-8111-111111111111', stockless='b2222222-2222-4222-8222-222222222222';\n(supabase as any).rpc=async(name:string,args:any={})=>{calls.push({name,args});const data:Record<string,unknown>={\nrewards_my_status_h38:[{mode:kind==='paused'?'paused':'active',membership_status:'active',identity_status:kind==='unverified'?'unverified':'verified',verified_plato_id:kind==='unverified'?null:'Synthetic-ID'}],\nrewards_my_wallet:[{lifetime_earned:1000,available:kind==='insufficient'?0:900,reserved:50,spent:50,private_debug:'never show'}],\nrewards_catalog_list:[{reward_id:reward,name:'۱۰۰۰ سکه پلاتو',description:'دریافت 1000 سکه پلاتو با 100 امتیاز',image_ref:null,points_required:100,stock_remaining:20,private_debug:'never show'},{reward_id:stockless,name:'۵۰ پیپ پلاتو',description:'جایزه آزمایشی',image_ref:null,points_required:870,stock_remaining:0}],\nrewards_my_requests:kind==='unverified'?[]:[{request_id:'c3333333-3333-4333-8333-333333333333',reward_name:'۱۰۰۰ سکه پلاتو',status:'pending',points:100,created_at:'2026-12-20T12:00:00Z',delivered_at:null}],\nrewards_my_history:kind==='unverified'?[]:[{transaction_id:'d4444444-4444-4444-8444-444444444444',earned:100,available_change:-50,reserved_change:50,spent_change:0,created_at:'2026-12-20T12:00:00Z'}],\nrewards_request_reward:'ok'};\nif(name==='rewards_my_history_v2'){if(kind==='legacy')return {data:null,error:{code:'PGRST202',message:'Function not found'}};return {data:(data.rewards_my_history as any[]).map(r=>({...r,reason_key:'daily_activity',source_key:'scanner',private_debug:'never show'})),error:null};}if(!(name in data))throw Error('Unexpected RPC '+name);return {data:data[name],error:null};};\ncreateRoot(document.getElementById('root')!).render(<div className='app-shell'><main className='page inner-page narrow-page'><RewardsH19 userId='synthetic-member' mode='player'/></main></div>);";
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
 assert.equal(await ev('document.querySelector("#rp-history-title").parentElement.innerText.includes("فعالیت روزانه")&&document.querySelector("#rp-history-title").parentElement.innerText.includes("اسکنر")'),true);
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
 assert.equal(await ev('document.querySelector("#rp-history-title").parentElement.innerText.includes("تراکنش امتیاز")'),true);
 assert.equal(await ev(clean),true);
 await navigate('paused');
 assert.equal(await ev('[...document.querySelectorAll(".rp-reward button")].every(b=>b.disabled)'),true);
 assert.equal(await ev('document.querySelector(".rp-hint").textContent.includes("فعال نیست")'),true);
 assert.equal(await ev('window.__cm108External.length'),0);
 console.log('CM108_PLAYER_CLUB_E2E_PASS: mobile 320/390/430 desktop 900; safe field allowlists; Persian totals; actual component callbacks; no external traffic');
}finally{
 chrome?.kill();await server?.close();if(createdHtml)await rm(html,{force:true});if(createdFixture)await rm(fixture,{force:true});await rm(profile,{recursive:true,force:true,maxRetries:5,retryDelay:200});
}
