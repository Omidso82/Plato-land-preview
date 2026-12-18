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
import AdaptiveTournamentAdmin from './AdaptiveTournamentAdmin';
import UniversalPredictionPage from './UniversalPredictionPage';
const params=new URLSearchParams(location.search);
const mode=params.get('mode');const owner=mode!=='delegate',readOnly=mode==='readonly';
const events=['unlocked','locked-a','locked-b','unpublished'].map(id=>({id,title:'Synthetic '+id,status:'published'}));
const getToken=async()=> 'synthetic-owner-only';
const requests:any[]=[];(window as any).__cm65Requests=requests;
const nativeFetch=window.fetch.bind(window);
window.fetch=async (input,init)=>{
 const url=new URL(typeof input==='string'?input:input instanceof URL?input.href:input.url,location.href);
 const endpoint=url.pathname.split('/').pop(),id=url.searchParams.get('id');
 if(!['adaptive-tournament','universal-prediction-admin','universal-prediction','published-tournaments'].includes(endpoint??'')){
  if(url.origin===location.origin)return nativeFetch(input,init);
  throw Error('External requests forbidden');
 }
 requests.push({endpoint,id,method:init?.method??'GET',authorization:new Headers(init?.headers).get('Authorization')});
 if(init?.method==='POST')throw Error('Unexpected mutation');
 const response=(body:any,status=200)=>new Response(JSON.stringify(body),{status,headers:{'Content-Type':'application/json'}});
 if(endpoint==='adaptive-tournament'){
  if(!id)return response({events,owner,readOnly,series:[]});
  return response({event:events.find(e=>e.id===id),owner,permissions:['registrations'],rules:{format:'knockout_only',rules_revision:1},registrationOpen:id==='unlocked',rosterLocked:id!=='unlocked',publicBracket:false});
 }
 if(endpoint==='published-tournaments')return id==='unpublished'?response({error:'not published'},404):response({groupMatches:[],knockoutMatches:[]});
 return response({questions:[{id:'q-'+id,title:'Question '+id,status:'draft',closes_at:'2027-01-01T00:00:00Z',spec:{kind:'champion',options:[]},own_answer:null,is_open:false}]});
};
createRoot(document.getElementById('root')!).render(params.has('standalone')?<UniversalPredictionPage getToken={getToken}/>:<AdaptiveTournamentAdmin getToken={getToken}/>);
`;
function cdp(method,params={},sid){return new Promise((resolve,reject)=>{const id=++seq;const timeout=setTimeout(()=>{pending.delete(id);reject(Error('CDP timeout '+method))},15000);pending.set(id,{resolve:x=>{clearTimeout(timeout);resolve(x)},reject:e=>{clearTimeout(timeout);reject(e)}});chrome.stdio[3].write(JSON.stringify({id,method,params,...(sid?{sessionId:sid}:{})})+'\0')})}
async function ev(expression){const r=await cdp('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true},session);if(r.exceptionDetails)throw Error(r.exceptionDetails.text);return r.result.value}
async function waitFor(expression){for(let i=0;i<100;i++){try{if(await ev(expression))return}catch{}await delay(100)}throw Error('Missing UI: '+expression)}
async function navigate(search=''){await cdp('Page.navigate',{url:'http://127.0.0.1:4189/'+html+search},session);await waitFor('location.search==='+JSON.stringify(search)+'&&!!document.querySelector(".p05-admin,.p07-page")')}
const tab='[aria-label="بخش‌های مدیریت"] button';
const hasTab='[...document.querySelectorAll('+JSON.stringify(tab)+')].some(b=>b.textContent==="پیش‌بینی‌ها")';
const openTab='[...document.querySelectorAll('+JSON.stringify(tab)+')].find(b=>b.textContent==="پیش‌بینی‌ها").click()';
const selectEvent=id=>ev('(()=>{const e=document.querySelector(".p05-toolbar select");e.value='+JSON.stringify(id)+';e.dispatchEvent(new Event("change",{bubbles:true}));})()');
try{
 await writeFile(html,'<!doctype html><html lang="fa"><meta name="viewport" content="width=device-width, initial-scale=1"><div id="root"></div><script type="module" src="/'+fixture+'"></script></html>',{flag:'wx'});createdHtml=true;
 await writeFile(fixture,source,{flag:'wx'});createdFixture=true;
 process.env.VITE_P07_PREDICTIONS='true';process.env.VITE_P08_API_TRANSPORT='supabase';
 server=await createServer({server:{host:'127.0.0.1',port:4189,strictPort:true}});await server.listen();
 chrome=spawn(chromePath,['--headless=new','--no-sandbox','--disable-gpu','--disable-dev-shm-usage','--remote-debugging-pipe','--user-data-dir='+profile,'about:blank'],{stdio:['ignore','ignore','ignore','pipe','pipe']});
 chrome.stdio[4].setEncoding('utf8');chrome.stdio[4].on('data',c=>{buf+=c;let n;while((n=buf.indexOf('\0'))>=0){const raw=buf.slice(0,n);buf=buf.slice(n+1);if(!raw)continue;const x=JSON.parse(raw),p=pending.get(x.id);if(p){pending.delete(x.id);x.error?p.reject(Error(x.error.message)):p.resolve(x.result)}}});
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
}finally{
 chrome?.kill();await server?.close();if(createdHtml)await rm(html,{force:true});if(createdFixture)await rm(fixture,{force:true});await rm(profile,{recursive:true,force:true,maxRetries:5,retryDelay:200});
}
