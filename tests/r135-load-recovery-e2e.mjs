// Real owner page, session provider and notification bell; synthetic read-only transport.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {access,mkdtemp,rm,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {setTimeout as delay} from 'node:timers/promises';
import {createServer} from 'vite';
const chromePath=await (async()=>{for(const path of ['/usr/bin/google-chrome','/usr/bin/google-chrome-stable','/opt/google/chrome/chrome','/usr/bin/chromium'])try{await access(path);return path}catch{}throw Error('Chrome unavailable')})();
const profile=await mkdtemp(join(tmpdir(),'r135-browser-'));
const html='r135-load-fixture.html',fixture='src/r135-load-fixture.tsx';
let server,chrome,session,seq=0,buf='',createdHtml=false,createdFixture=false;
const pending=new Map();
const source=String.raw`import React from 'react';
import {createRoot} from 'react-dom/client';
const win=window as any;const calls:any[]=[];win.calls=calls;
const nativeFetch=window.fetch.bind(window);
window.fetch=async (input,init)=>{const u=new URL(typeof input==='string'?input:input instanceof URL?input.href:input.url,location.href);if(u.origin!==location.origin){calls.push('EXTERNAL');throw Error('External requests forbidden')}return nativeFetch(input,init)};
const {supabase}=await import('./supabase');
if(!supabase)throw Error('Missing synthetic client');
let account='synthetic-owner';let onAuth:any;let profileResolve:any;let listResolve:any;
const user=()=>({id:account,email:account+'@example.invalid',user_metadata:{display_name:account,plato_id:'SYNTHETIC'}});
const session=()=>({user:user(),access_token:'synthetic-only'});
(supabase.auth as any).onAuthStateChange=(cb:any)=>{onAuth=cb;setTimeout(()=>cb('INITIAL_SESSION',session()),0);return {data:{subscription:{unsubscribe(){}}}}};
(supabase.auth as any).getSession=async()=>({data:{session:session()},error:null});
(supabase.auth as any).getUser=async()=>{calls.push('getUser');return {data:{user:user()},error:null}};
win.completeProfile=()=>profileResolve({data:{display_name:account,plato_id:'SYNTHETIC',avatar_url:null},error:null});
win.completeList=()=>listResolve({data:[{user_id:'member-1',display_name:'Synthetic Member',plato_id:'MEMBER1',email:'member@example.invalid',created_at:'2026-12-01T10:00:00Z'}],error:null});
win.failList=()=>listResolve({data:null,error:{message:'Synthetic read failure'}});
win.switchAccount=()=>{account='synthetic-member';onAuth('SIGNED_IN',session())};
win.goPage=(page:string,section?:string)=>{history.pushState({},'','?page='+page+(section?'&section='+section:''));dispatchEvent(new PopStateEvent('popstate'))};
const build=(name:string)=>{
 let signal:AbortSignal|undefined, single=false;
 const run=()=>{
  calls.push(name);
  if(name==='profiles')return new Promise(resolve=>{profileResolve=resolve});
  if(name==='admin_list_site_users')return new Promise(resolve=>{listResolve=resolve;signal?.addEventListener('abort',()=>{calls.push('abort-list');resolve({error:{message:'aborted'}})},{once:true})});
  if(name==='current_user_role')return Promise.resolve({data:account==='synthetic-owner'?'owner':'member',error:null});
  return Promise.resolve({data:single?null:[],error:null,count:0});
 };
 const q:any={then:(a:any,b:any)=>run().then(a,b),abortSignal:(s:AbortSignal)=>{signal=s;return q},maybeSingle:()=>{single=true;return q},single:()=>{single=true;return q}};
 for(const method of ['select','eq','neq','in','is','order','limit','range','or','not','filter','gte','lte'])q[method]=()=>q;
 // No mutating method is exposed.
 return q;
};
(supabase as any).from=(name:string)=>build(name);
(supabase as any).rpc=(name:string)=>build(name);
(supabase as any).channel=()=>{const c:any={on:()=>c,subscribe:()=>c};return c};
(supabase as any).removeChannel=async()=>{};
const cache=await import('./publicReadCache');
win.exerciseCache=async()=>{let completeLate:any;const key='public:r135-test';const first=cache.requestPublicRead(key,0,()=>new Promise(resolve=>{completeLate=resolve}),false,30);const shared=cache.requestPublicRead(key,0,()=>Promise.resolve('wrong'),true,30);if(first!==shared)throw Error('dedup failed');await first.catch(()=>{});const next=await cache.requestPublicRead(key,0,()=>Promise.resolve('fresh'),true,100);completeLate('late');await new Promise(r=>setTimeout(r,20));return [next,cache.peekPublicRead(key)?.value]};
const [{default:App},{AuthProfileProvider}]=await Promise.all([import('./App'),import('./AuthProfileContext')]);
createRoot(document.getElementById('root')!).render(<AuthProfileProvider><App initialPage="admin-users"/></AuthProfileProvider>);`;
function cdp(method,params={},sid){return new Promise((resolve,reject)=>{const id=++seq;const timeout=setTimeout(()=>{pending.delete(id);reject(Error('CDP timeout '+method))},15000);pending.set(id,{resolve:x=>{clearTimeout(timeout);resolve(x)},reject:e=>{clearTimeout(timeout);reject(e)}});chrome.stdio[3].write(JSON.stringify({id,method,params,...(sid?{sessionId:sid}:{})})+'\0')})}
async function ev(expression){const r=await cdp('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true},session);if(r.exceptionDetails)throw Error(r.exceptionDetails.text);return r.result.value}
async function waitFor(expression){for(let i=0;i<100;i++){try{if(await ev(expression))return}catch{}await delay(100)}throw Error('Missing UI: '+expression+'; '+JSON.stringify(await ev('({url:location.href,text:document.body?.innerText?.slice(0,500)})')))}

try{
 await writeFile(html,'<!doctype html><html lang="fa"><meta name="viewport" content="width=device-width, initial-scale=1"><div id="root"></div><script type="module" src="/'+fixture+'"></script></html>',{flag:'wx'});createdHtml=true;
 await writeFile(fixture,source,{flag:'wx'});createdFixture=true;
 process.env.VITE_SUPABASE_URL='https://r132-synthetic.invalid';process.env.VITE_SUPABASE_PUBLISHABLE_KEY='sb_publishable_r132_synthetic_only';
 server=await createServer({server:{host:'127.0.0.1',port:4192,strictPort:true}});await server.listen();
 chrome=spawn(chromePath,['--headless=new','--no-sandbox','--disable-gpu','--disable-dev-shm-usage','--remote-debugging-pipe','--user-data-dir='+profile,'about:blank'],{stdio:['ignore','ignore','ignore','pipe','pipe']});
 chrome.stdio[4].setEncoding('utf8');chrome.stdio[4].on('data',c=>{buf+=c;let n;while((n=buf.indexOf('\0'))>=0){const raw=buf.slice(0,n);buf=buf.slice(n+1);if(!raw)continue;const x=JSON.parse(raw),p=pending.get(x.id);if(x.method==='Runtime.exceptionThrown')console.error('BROWSER_EXCEPTION',x.params.exceptionDetails.exception?.description??x.params.exceptionDetails.text);if(p){pending.delete(x.id);x.error?p.reject(Error(x.error.message)):p.resolve(x.result)}}});
 const t=await cdp('Target.createTarget',{url:'about:blank'});session=(await cdp('Target.attachToTarget',{targetId:t.targetId,flatten:true})).sessionId;
 await cdp('Page.enable',{},session);await cdp('Runtime.enable',{},session);
 await cdp('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true,screenWidth:390,screenHeight:844},session);
 await cdp('Page.navigate',{url:'http://127.0.0.1:4192/'+html+'?page=admin-users'},session);
 await waitFor('window.calls?.includes("profiles")');
 assert.equal(await ev('window.calls.includes("current_user_role")'),false,'preserve ordered Auth/Profile role resolution');
 assert.equal(await ev('!!document.querySelector(".site-users-panel")'),false,'role must not become visible before profile verification');
 await ev('completeProfile()');
 await waitFor('window.calls.includes("admin_list_site_users")&&!!document.querySelector(".site-users-panel")');
 await waitFor('window.calls.includes("user_notifications")');
 assert.equal(await ev('window.calls.filter(x=>x==="tournaments").length'),0);
 assert.equal(await ev('window.calls.filter(x=>x==="getUser").length'),1);
 assert.equal(await ev('document.querySelector(".site-users-panel").textContent.includes("۰ حساب ثبت‌شده")'),false);
 await ev('document.querySelector(".notification-bell").click()');
 await ev('completeList()');
 assert.equal(await ev('window.calls.filter(x=>x==="user_notifications").length'),1);
 await waitFor('document.querySelector(".site-users-panel")?.textContent.includes("Synthetic Member")');
 await ev('[...document.querySelectorAll("button")].find(b=>b.textContent.includes("بروزرسانی فهرست")).click()');
 await waitFor('window.calls.filter(x=>x==="admin_list_site_users").length===2');
 await ev('failList()');
 await waitFor('document.querySelector(".site-users-panel")?.textContent.includes("Synthetic read failure")');
 assert.equal(await ev('document.querySelector(".site-users-panel").textContent.includes("۰ حساب ثبت‌شده")'),false);
 await ev('[...document.querySelectorAll("button")].find(b=>b.textContent.includes("بروزرسانی فهرست")).click()');
 await waitFor('window.calls.filter(x=>x==="admin_list_site_users").length===3');
 await ev('goPage("admin","users")');
 await waitFor('window.calls.includes("abort-list")');
 assert.equal(await ev('window.calls.filter(x=>x==="tournaments").length'),0);
 await ev('goPage("admin-users")');
 await waitFor('window.calls.filter(x=>x==="admin_list_site_users").length===4');
 await ev('completeList()');await waitFor('document.querySelector(".site-users-panel")?.textContent.includes("Synthetic Member")');
 await ev('switchAccount()');await waitFor('!document.querySelector(".site-users-panel")');
 await waitFor('window.calls.filter(x=>x==="profiles").length===2');await ev('completeProfile()');
 await waitFor('window.calls.filter(x=>x==="current_user_role").length===2');
 assert.equal(await ev('document.body.textContent.includes("member@example.invalid")'),false);
 assert.equal(await ev('window.calls.includes("EXTERNAL")'),false);
 assert.deepEqual(await ev('exerciseCache()'),['fresh','fresh'],'stalled cache must be evicted; late data cannot overwrite fresh response');
 console.log('R135_BROWSER_PASS: stalled cache evicted and retry recovered;  preserved role/profile ordering and fail closed, zero catalog calls and one verified Auth lookup on users route, real loading/error/retry/cancellation, no private data across account switch, no real writes.');
}finally{
 chrome?.kill();await server?.close();if(createdHtml)await rm(html,{force:true});if(createdFixture)await rm(fixture,{force:true});await rm(profile,{recursive:true,force:true,maxRetries:5,retryDelay:200});
}
