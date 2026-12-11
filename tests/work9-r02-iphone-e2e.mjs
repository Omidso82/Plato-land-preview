import { spawn } from 'node:child_process';
import { readFile, mkdir, writeFile, rm, access } from 'node:fs/promises';
import { setTimeout as delay } from 'node:timers/promises';
import { randomUUID } from 'node:crypto';

const base = process.env.R02_BASE_URL || 'http://127.0.0.1:5173';
const fixture = JSON.parse(await readFile(process.env.R02_FIXTURE_PATH || '/workspace/scratch/6ee51760857f/r02-fixture-private.json', 'utf8'));
const outDir = process.env.R02_ARTIFACT_DIR || '/workspace/scratch/6ee51760857f/r02-iphone-artifacts';
const profile = `/tmp/plato-r02-${randomUUID()}`;
let chromePath=process.env.CHROME_BIN;
if(chromePath){await access(chromePath)}else{
 for(const candidate of ['/usr/bin/chromium','/usr/bin/google-chrome','/usr/bin/google-chrome-stable','/opt/google/chrome/chrome']){
  try{await access(candidate);chromePath=candidate;break}catch{}
 }
}
if(!chromePath)throw new Error('No usable Chrome/Chromium binary is available; set CHROME_BIN to an installed browser.');
await mkdir(outDir,{recursive:true});
let child, ws, sessionId, nextId=0; const pending=new Map(); const report={viewport:{width:390,height:844,deviceScaleFactor:3,mobile:true},checks:[],screenshots:[],consoleErrors:[],failedNetwork:[]};
async function waitFor(fn, timeout=30000){const end=Date.now()+timeout;let last;while(Date.now()<end){last=await fn();if(last)return last;await delay(200)}throw new Error('Timed out waiting for expected UI state')}
function cdp(method,params={},session=sessionId){const id=++nextId;return new Promise((resolve,reject)=>{pending.set(id,{resolve,reject});ws.send(JSON.stringify({id,method,params,...(session?{sessionId:session}:{})}));setTimeout(()=>{if(pending.has(id)){pending.delete(id);reject(new Error(`CDP timeout: ${method}`))}},20000).unref?.()})}
async function evaluate(expression){const r=await cdp('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(r.exceptionDetails)throw new Error(r.exceptionDetails.text||'Evaluate failed');return r.result.value}
async function navigate(url){await cdp('Page.navigate',{url});await waitFor(async()=>await evaluate('document.readyState')==='complete',45000);}
async function fill(selector,value){const result=await evaluate(`(()=>{const el=document.querySelector(${JSON.stringify(selector)});if(!el)return false;const setter=Object.getOwnPropertyDescriptor(el.constructor.prototype,'value')?.set;setter?.call(el,${JSON.stringify(value)});el.dispatchEvent(new Event('input',{bubbles:true}));el.dispatchEvent(new Event('change',{bubbles:true}));return true})()`);if(!result)throw new Error(`Missing input ${selector}`)}
async function click(selector){const result=await evaluate(`(()=>{const el=document.querySelector(${JSON.stringify(selector)});if(!el)return false;el.click();return true})()`);if(!result)throw new Error(`Missing click target ${selector}`)}
async function screenshot(name){const shot=await cdp('Page.captureScreenshot',{format:'png',captureBeyondViewport:false,fromSurface:true});const path=`${outDir}/${name}.png`;await writeFile(path,Buffer.from(shot.data,'base64'));report.screenshots.push(path);return path}
function check(name,pass,details){report.checks.push({name,pass,...(details===undefined?{}:{details})});if(!pass)throw new Error(`Failed: ${name}`)}
try{
 child=spawn(chromePath,['--headless=new','--no-sandbox','--disable-gpu','--disable-dev-shm-usage','--remote-debugging-port=9222','--remote-allow-origins=*',`--user-data-dir=${profile}`,'about:blank'],{stdio:['ignore','ignore','pipe']});
 let ready=false;for(let i=0;i<80;i++){try{await fetch('http://127.0.0.1:9222/json/version');ready=true;break}catch{await delay(150)}}if(!ready)throw new Error('Chrome DevTools endpoint unavailable');
 const target=await (await fetch('http://127.0.0.1:9222/json/new?about:blank',{method:'PUT'})).json();ws=new WebSocket(target.webSocketDebuggerUrl);await new Promise((resolve,reject)=>{ws.addEventListener('open',resolve,{once:true});ws.addEventListener('error',reject,{once:true})});
 ws.addEventListener('message',ev=>{let m;try{m=JSON.parse(ev.data)}catch{return}if(m.id&&pending.has(m.id)){const p=pending.get(m.id);pending.delete(m.id);m.error?p.reject(new Error(m.error.message)):p.resolve(m.result)}else if(m.method==='Runtime.consoleAPICalled'&&m.params.type==='error')report.consoleErrors.push('console error');else if(m.method==='Network.loadingFailed')report.failedNetwork.push(m.params.errorText)});
 await cdp('Target.createTarget',{url:'about:blank'}).then(async created=>{const a=await cdp('Target.attachToTarget',{targetId:created.targetId,flatten:true},undefined);sessionId=a.sessionId});
 await cdp('Page.enable');await cdp('Runtime.enable');await cdp('Network.enable');await cdp('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:3,mobile:true,screenWidth:390,screenHeight:844});

 // Public detail view: database-derived prize and one copy of each fact.
 await navigate(`${base}/?tournament=${fixture.manch}`);await waitFor(async()=>await evaluate("document.body.innerText.includes('جوایز مسابقه')"));
 const detail=await evaluate(`(()=>{const s=document.body.innerText;return {text:s,registration:(s.match(/شروع ثبت‌نام:/g)||[]).length,start:(s.match(/شروع مسابقه:/g)||[]).length,capacity:(s.match(/ظرفیت:/g)||[]).length,prizes:(s.match(/جوایز مسابقه/g)||[]).length}})()`);
 check('public detail has exactly one of each schedule/capacity fact',detail.registration===1&&detail.start===1&&detail.capacity===1,detail);
 check('public detail renders prize_details generically',detail.prizes===1&&detail.text.includes('جایزه آزمایشی')===false&&detail.text.includes('نفر اول، ١٠ کا آیتم پلاتو'),detail.prizes);

 // Player login using a confirmed synthetic staging-only account.
 await navigate(`${base}/?page=login`);await fill('input[type="email"]',fixture.playerEmail);await fill('input[type="password"]',fixture.playerPassword);await click('form button[type="submit"]');
 await waitFor(async()=>{const t=await evaluate('document.body.innerText');return t.includes('پنل مالک')||t.includes('حساب من')||t.includes('پروفایل بازیکن')});
 await navigate(`${base}/?page=register`);await waitFor(async()=>await evaluate("!!document.querySelector('select[required]')"));
 await fill('select[required]',fixture.manch);await fill('input[maxlength="60"]','R02 QA Player One');await fill('input[maxlength="80"]','R02QAPlayerOne');
 await evaluate(`(()=>{const el=document.querySelector('input[type=checkbox]');if(!el)throw new Error('rules checkbox absent');el.click()})()`);
 await waitFor(async()=>await evaluate("document.body.innerText.includes('R02 TEST ONLY — سری اول حذفی منچ انفرادی')"));
 const formState=await evaluate(`(()=>({text:document.body.innerText,viewport:{w:innerWidth,h:innerHeight},overflow:document.documentElement.scrollWidth>innerWidth,checked:document.querySelector('input[type=checkbox]')?.checked,inputs:[...document.querySelectorAll('form input')].map(x=>({type:x.type,visible:!!x.getClientRects().length}))}))()`);
 check('registration form shows tournament, identity and accepted rules',formState.checked&&formState.text.includes('R02QAPlayerOne')&&formState.text.includes('قوانین'),formState);
 check('registration form fits iPhone width',!formState.overflow,formState.viewport);
 await screenshot('r02-registration-iphone-390x844');
 await click('form button[type="submit"]');await waitFor(async()=>await evaluate("document.body.innerText.includes('درخواست شما با موفقیت ثبت شد')"));
 check('successful registration displays confirmation',true);
 await screenshot('r02-registration-confirmation-iphone-390x844');

 // Duplicate submission must be refused by the server even after the UI form is reset.
 await fill('select[required]',fixture.manch);await fill('input[maxlength="60"]','R02 QA Player One');await fill('input[maxlength="80"]','R02QAPlayerOne');await evaluate(`(()=>document.querySelector('input[type=checkbox]')?.click())()`);await click('form button[type="submit"]');
 await waitFor(async()=>await evaluate("document.body.innerText.includes('ثبت‌نام دوباره مجاز نیست')"));check('duplicate registration is rejected',true);

 // Second player registers in a different fixture to verify grouping and rejection flow.
 await evaluate(`(()=>{localStorage.clear();sessionStorage.clear()})()`);await cdp('Network.clearBrowserCookies');await navigate(`${base}/?page=login`);await fill('input[type="email"]',fixture.rejectEmail);await fill('input[type="password"]',fixture.rejectPassword);await click('form button[type="submit"]');await waitFor(async()=>await evaluate("document.body.innerText.includes('حساب من')"));
 await navigate(`${base}/?page=register`);await waitFor(async()=>await evaluate("!!document.querySelector('select[required]')"));await fill('select[required]',fixture.reject);await fill('input[maxlength="60"]','R02 QA Player Two');await fill('input[maxlength="80"]','R02QAPlayerTwo');await evaluate(`(()=>document.querySelector('input[type=checkbox]')?.click())()`);await click('form button[type="submit"]');await waitFor(async()=>await evaluate("document.body.innerText.includes('درخواست شما با موفقیت ثبت شد')"));
 // Owner login and request dashboard.
 await evaluate(`(()=>{localStorage.clear();sessionStorage.clear()})()`);await cdp('Network.clearBrowserCookies');await navigate(`${base}/?page=login`);await fill('input[type="email"]',fixture.ownerEmail);await fill('input[type="password"]',fixture.ownerPassword);await click('form button[type="submit"]');await waitFor(async()=>await evaluate("document.body.innerText.includes('پنل مالک')"));
 await navigate(`${base}/?page=admin&section=requests`);await waitFor(async()=>await evaluate("document.body.innerText.includes('درخواست‌های ثبت‌نام همه مسابقات')"));
 const adminState=await evaluate(`(()=>({text:document.body.innerText,sections:[...document.querySelectorAll('.manager-dashboard .settings-section')].map(x=>({title:x.querySelector('h3')?.innerText,text:x.innerText,buttons:[...x.querySelectorAll('button')].map(b=>b.innerText.trim())})),overflow:document.documentElement.scrollWidth>innerWidth}))()`);
 check('management panel isolates the two tournaments and exposes review actions',adminState.sections.some(x=>x.title?.includes('سری اول حذفی منچ'))&&adminState.sections.some(x=>x.title?.includes('QA دوم'))&&adminState.sections.every(x=>x.buttons.includes('تأیید')&&x.buttons.includes('رد')),adminState.sections.map(x=>({title:x.title,buttons:x.buttons})));
 check('management panel fits iPhone width',!adminState.overflow);
 const manchSection=await evaluate(`(()=>[...document.querySelectorAll('.manager-dashboard .settings-section')].find(x=>x.innerText.includes('R02QAPlayerOne'))?.scrollIntoView({block:'start'}))()`);await delay(250);await screenshot('r02-manager-iphone-390x844');
 await evaluate(`(()=>{const s=[...document.querySelectorAll('.manager-dashboard .settings-section')].find(x=>x.innerText.includes('R02QAPlayerOne'));s?.querySelector('button')?.click()})()`);
 await waitFor(async()=>await evaluate("document.body.innerText.includes('تأیید شده')"));check('owner approves a registration and status updates',true);
 await evaluate(`(()=>{const s=[...document.querySelectorAll('.manager-dashboard .settings-section')].find(x=>x.innerText.includes('R02QAPlayerTwo'));s?.querySelector('button.reject-button')?.click()})()`);
 await waitFor(async()=>await evaluate("document.body.innerText.includes('رد شده')"));check('owner rejects another tournament registration and status updates',true);
 report.finished=true;
}catch(error){report.fatal=String(error?.stack||error)}finally{
 const json=JSON.stringify(report,null,2);await writeFile(`${outDir}/report.json`,json);console.log(json);try{ws?.close()}catch{}child?.kill('SIGTERM');await delay(100);try{await rm(profile,{recursive:true,force:true})}catch{}
}
if(report.fatal||report.checks.some(c=>!c.pass))process.exitCode=1;
