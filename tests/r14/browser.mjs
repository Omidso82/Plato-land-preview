import {spawn} from 'node:child_process';
import assert from 'node:assert/strict';
import {setTimeout as delay} from 'node:timers/promises';
const vite=spawn('node',['node_modules/vite/bin/vite.js','--host','127.0.0.1','--port','4184','--strictPort'],{stdio:'ignore'});
const chrome=spawn(process.env.CHROME_BIN||'google-chrome',['--headless','--no-sandbox','--disable-dev-shm-usage','--remote-debugging-port=9222','--user-data-dir=/tmp/plato-r14-chrome','about:blank'],{stdio:'ignore'});
async function ready(url){for(let i=0;i<100;i++){try{let r=await fetch(url);if(r.ok)return r;}catch{}await delay(200);}throw Error('Unavailable '+url);}
let ws;
try{
 await ready('http://127.0.0.1:4184/tests/r14/index.html');
 await ready('http://127.0.0.1:9222/json/version');
 const target=await (await fetch('http://127.0.0.1:9222/json/new?about:blank',{method:'PUT'})).json();
 ws=new WebSocket(target.webSocketDebuggerUrl);
 await new Promise((resolve,reject)=>{ws.onopen=resolve;ws.onerror=reject;});
 let id=0;const pending=new Map();
 ws.onmessage=e=>{let m=JSON.parse(e.data);if(m.id&&pending.has(m.id)){let [res,rej]=pending.get(m.id);pending.delete(m.id);m.error?rej(Error(m.error.message)):res(m.result);}};
 function send(method,params={}){return new Promise((res,rej)=>{let n=++id;pending.set(n,[res,rej]);ws.send(JSON.stringify({id:n,method,params}));});}
 for(const n of [15,16,24,32])for(const width of [360,390,430,1440]){
  await send('Emulation.setDeviceMetricsOverride',{width,height:844,deviceScaleFactor:1,mobile:width<600});
  await send('Page.navigate',{url:'http://127.0.0.1:4184/tests/r14/index.html?n='+n});
  let result;
  for(let i=0;i<80;i++){
   await delay(100);
   let r=await send('Runtime.evaluate',{expression:`(() => {const cards=[...document.querySelectorAll('.pkd-card')];if(!cards.length)return null;return {count:cards.length,edges:document.querySelectorAll('.pkd-lines path').length,overflow:document.documentElement.scrollWidth>innerWidth,positions:cards.map(c=>c.style.left+','+c.style.top),scale:document.querySelector('.pkd-canvas')?.style.transform,names:[...document.querySelectorAll('.pkd-player')].length}})()`,returnByValue:true});
   result=r.result.value;if(result?.count===n-1)break;
  }
  assert.equal(result?.count,n-1);assert.equal(result.names,2*(n-1));assert.equal(result.edges,n-2);assert.equal(result.overflow,false);assert.equal(new Set(result.positions).size,n-1);
  await send('Runtime.evaluate',{expression:"document.querySelectorAll('.pkd-controls button')[1].click()"});
  console.log('PASS',n,width,result.scale);
 }
}finally{ws?.close();chrome.kill();vite.kill();}
