import {spawn} from 'node:child_process';
import {access, mkdir, rm, writeFile} from 'node:fs/promises';
import {setTimeout as delay} from 'node:timers/promises';
import {randomUUID} from 'node:crypto';

const base=new URL(process.env.WORK10_ACCEPTANCE_URL||'http://work10-acceptance.plato-land-preview.pages.dev:4175');
const outDir=process.env.WORK10_ACCEPTANCE_ARTIFACT_DIR||'/tmp/work10-preview-acceptance';
const profile=`/tmp/work10-preview-${process.pid}-${randomUUID()}`;
const candidates=['/usr/bin/google-chrome','/usr/bin/google-chrome-stable','/opt/google/chrome/chrome','/usr/bin/chromium','/usr/bin/chromium-browser'];
let chrome;
for(const candidate of candidates){try{await access(candidate);chrome=candidate;break}catch{}}
if(!chrome)throw new Error(`No Chrome/Chromium found: ${candidates.join(', ')}`);
await mkdir(outDir,{recursive:true});
const report={viewport:{width:390,height:844,deviceScaleFactor:3},syntheticOnly:true,checks:[],apiHosts:[],screenshot:null};
const child=spawn(chrome,['--headless=new','--no-sandbox','--disable-gpu','--disable-dev-shm-usage','--host-resolver-rules=MAP work10-acceptance.plato-land-preview.pages.dev 127.0.0.1','--remote-debugging-pipe',`--user-data-dir=${profile}`,'about:blank'],{stdio:['ignore','ignore','pipe','pipe','pipe']});
let sessionId,id=0,buffer='';const pending=new Map(),events=[];
child.stdio[4].setEncoding('utf8');
child.stdio[4].on('data',chunk=>{buffer+=chunk;let end;while((end=buffer.indexOf('\0'))>=0){const raw=buffer.slice(0,end);buffer=buffer.slice(end+1);if(!raw)continue;let msg;try{msg=JSON.parse(raw)}catch{continue}if(msg.id&&pending.has(msg.id)){const item=pending.get(msg.id);pending.delete(msg.id);msg.error?item.reject(Error(msg.error.message)):item.resolve(msg.result)}else{events.push(msg);if(msg.sessionId===sessionId&&msg.method==='Network.requestWillBeSent'){const url=new URL(msg.params.request.url);if(url.hostname.endsWith('.supabase.co'))report.apiHosts.push(url.hostname)}}}});
function cdp(method,params={},session=sessionId){const requestId=++id;return new Promise((resolve,reject)=>{pending.set(requestId,{resolve,reject});child.stdio[3].write(JSON.stringify({id:requestId,method,params,...(session?{sessionId:session}:{})})+'\0');setTimeout(()=>{if(pending.has(requestId)){pending.delete(requestId);reject(Error(`CDP timeout: ${method}`))}},15000).unref?.()})}
async function evaluate(expression){const result=await cdp('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(result.exceptionDetails)throw Error(result.exceptionDetails.text||'Browser evaluation failed');return result.result.value}
try{
 const target=await cdp('Target.createTarget',{url:'about:blank'},null);sessionId=(await cdp('Target.attachToTarget',{targetId:target.targetId,flatten:true},null)).sessionId;
 await cdp('Page.enable');await cdp('Runtime.enable');await cdp('Network.enable');
 await cdp('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:3,mobile:true,screenWidth:390,screenHeight:844});
 await cdp('Page.navigate',{url:new URL('/series4/?work10-acceptance=R03',base).href});
 const deadline=Date.now()+30000;let state;
 while(Date.now()<deadline){state=await evaluate(`(()=>({text:document.body?.innerText||'',ready:document.readyState}))()`);if(state.text.includes('داده‌های کاملاً مصنوعی')||state.text.includes('404'))break;await delay(200)}
 const dom=await evaluate(`(()=>{const root=document.documentElement,body=document.body,footer=document.querySelector('.public-common-footer');return {title:document.title,text:body?.innerText||'',tables:[...document.querySelectorAll('table')].map(t=>({headers:[...t.querySelectorAll('th')].map(x=>x.innerText.trim()),width:t.scrollWidth,clientWidth:t.clientWidth})),pageWidth:root.scrollWidth,clientWidth:root.clientWidth,footerPosition:footer?getComputedStyle(footer).position:null,footerBottom:footer?.getBoundingClientRect().bottom,documentHeight:Math.max(root.scrollHeight,body.scrollHeight),viewportHeight:innerHeight}})()`);
 report.page={title:dom.title,pageWidth:dom.pageWidth,clientWidth:dom.clientWidth,groupTableCount:dom.tables.length,headers:dom.tables[0]?.headers,footerPosition:dom.footerPosition};
 report.checks.push({name:'isolated preview banner and synthetic group data rendered',pass:dom.text.includes('داده‌های کاملاً مصنوعی')&&dom.text.includes('گروه A')&&dom.text.includes('TEST-A1')});
 report.checks.push({name:'eight standings tables with nine required columns',pass:dom.tables.length===8&&dom.tables.every(t=>t.headers.length===9&&t.headers[1]==='Plato ID'&&t.headers[8]==='تفاضل ست')});
 report.checks.push({name:'iPhone viewport has no page-level horizontal overflow',pass:dom.pageWidth<=dom.clientWidth,detail:{pageWidth:dom.pageWidth,clientWidth:dom.clientWidth}});
 report.checks.push({name:'shared footer follows page content in normal flow',pass:dom.footerPosition!=='fixed'&&dom.footerBottom>=dom.documentHeight-2,detail:{position:dom.footerPosition,footerBottom:dom.footerBottom,documentHeight:dom.documentHeight}});
 report.checks.push({name:'fixture route made no Supabase requests',pass:report.apiHosts.length===0,detail:report.apiHosts});
 const shot=await cdp('Page.captureScreenshot',{format:'png',captureBeyondViewport:false,fromSurface:true});report.screenshot=`${outDir}/work10-series4-390x844.png`;await writeFile(report.screenshot,Buffer.from(shot.data,'base64'));
}catch(error){report.fatal=String(error?.stack||error)}
finally{await writeFile(`${outDir}/report.json`,JSON.stringify(report,null,2));console.log(JSON.stringify(report,null,2));child.kill('SIGTERM');await delay(100);await rm(profile,{recursive:true,force:true}).catch(()=>{})}
if(report.fatal||report.checks.some(check=>!check.pass))process.exitCode=1;
