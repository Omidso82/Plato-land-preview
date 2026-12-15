import { chromium } from 'playwright';
import { spawn } from 'node:child_process';
import { mkdir } from 'node:fs/promises';
import { setTimeout as delay } from 'node:timers/promises';
import assert from 'node:assert/strict';
const server=spawn('node',['node_modules/vite/bin/vite.js','--host','127.0.0.1','--port','4184','--strictPort'],{stdio:'ignore'});
let browser;
try {
 for(let i=0;i<100;i++){try{if((await fetch('http://127.0.0.1:4184/tests/r14/index.html')).ok)break;}catch{}await delay(200);}
 await mkdir('r14-screenshots',{recursive:true});
 browser=await chromium.launch({headless:true});
 for(const n of [15,16,24,32]) for(const width of [360,390,430,1440]){
  const page=await browser.newPage({viewport:{width,height:844},isMobile:width<600,hasTouch:width<600});
  await page.goto('http://127.0.0.1:4184/tests/r14/index.html?n='+n);
  await page.locator('.pkd-card').first().waitFor();
  assert.equal(await page.locator('.pkd-card').count(),n-1);
  assert.equal(await page.locator('.pkd-lines path').count(),n-2);
  assert.equal(await page.locator('.pkd-player').count(),2*(n-1));
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth>innerWidth),false);
  await page.screenshot({path:'r14-screenshots/'+n+'-'+width+'.png',fullPage:true});
  await page.getByRole('button',{name:'بزرگ‌نمایی',exact:true}).click();
  await page.close();
  console.log('PASS',n,width);
 }
} finally { await browser?.close(); server.kill(); }
