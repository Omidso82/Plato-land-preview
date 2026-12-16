import { spawn } from 'node:child_process';
import { mkdir } from 'node:fs/promises';
import { setTimeout as delay } from 'node:timers/promises';
import assert from 'node:assert/strict';
const {chromium}=await import(process.env.R14_PLAYWRIGHT_MODULE || 'playwright');
const origin='http://127.0.0.1:4184';
const server=spawn('node',['node_modules/vite/bin/vite.js','--host','127.0.0.1','--port','4184','--strictPort'],{stdio:'inherit'});
const evidence=process.env.R14_SCREENSHOTS || 'r14-screenshots';
let browser;
try {
  for(let i=0;i<100;i++){
    if(await fetch(origin+'/tests/r14/index.html').then(response=>response.ok).catch(()=>false))break;
    if(i===99||server.exitCode!==null)throw Error('Fixture server unavailable');
    await delay(100);
  }
  await mkdir(evidence,{recursive:true});
  browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  for(const n of [15,16,24,32]) for(const width of [360,390,430,1440]){
    const page=await browser.newPage({viewport:{width,height:844},isMobile:width<600,hasTouch:width<600,reducedMotion:'reduce'});
    await page.route('**/*',route=>route.request().url().startsWith(origin+'/')?route.continue():route.abort());
    await page.goto(origin+'/tests/r14/index.html?n='+n);
    await page.locator('.pkd-card').first().waitFor();
    await page.evaluate(()=>document.fonts.ready);
    const roster=(await page.locator('#root').getAttribute('data-roster')).split(',');
    const expected=(await page.locator('#root').getAttribute('data-byes')).split(',').filter(Boolean).sort();
    assert.equal(new Set(roster).size,n);
    assert.equal(expected.length,({15:1,16:0,24:8,32:0})[n]);
    const direct=await page.locator('.pkd-player:has(.pkd-bye)').evaluateAll(rows=>rows.map(row=>row.dataset.player).sort());
    assert.deepEqual(direct,expected);
    assert(direct.every(player=>roster.includes(player)));
    assert.equal(await page.locator('.pkd-card').count(),n);
    assert.equal(await page.locator('.pkd-lines path').count(),n);
    assert.equal(await page.locator('.pkd-player strong').getByText('0',{exact:true}).count()>0,true);
    const metrics=await page.locator('.pkd-scroll').evaluate(el=>({
      rtl:getComputedStyle(el).direction==='rtl',
      scrollWidth:el.scrollWidth,clientWidth:el.clientWidth,scrollLeft:el.scrollLeft,
      height:el.scrollHeight,documentFits:document.documentElement.scrollWidth<=innerWidth,
      scale:el.querySelector('.pkd-card').getBoundingClientRect().width/168,
    }));
    assert(metrics.rtl&&metrics.documentFits&&metrics.scale>=.89);
    assert.equal(metrics.scrollLeft,0);
    assert(metrics.height<=Math.ceil((108*(n===32?16:n===24?12:n===15?8:8)+32)*metrics.scale)+20);
    const geometry=await page.locator('.pkd-card').evaluateAll(cards=>cards.map(card=>({
      stage:card.dataset.stage, x:card.offsetLeft, y:card.offsetTop, bottom:card.offsetTop+card.offsetHeight,
      fits:card.scrollHeight<=card.clientHeight,
    })));
    assert(geometry.every(card=>card.fits));
    assert(geometry.every((card,i)=>geometry.slice(i+1).every(other=>card.x!==other.x||card.bottom<=other.y||other.bottom<=card.y)));
    await page.screenshot({path:evidence+'/'+n+'-'+width+'.png',fullPage:true});
    const nav=page.getByRole('combobox',{name:'رفتن به مرحله'});
    const stages=await page.locator('.pkd-heading').evaluateAll(headings=>headings.map(heading=>heading.dataset.stage));
    for(const stage of stages){
      await nav.selectOption(stage);
      const heading=page.locator('.pkd-heading[data-stage="'+stage+'"]');
      assert(await heading.evaluate(el=>{
        const position=el.getBoundingClientRect();
        const viewport=el.closest('.pkd-scroll').getBoundingClientRect();
        return position.left>=viewport.left-1&&position.right<=viewport.right+1;
      }));
    }
    if(width<600){
      assert(metrics.scrollWidth>metrics.clientWidth);
      assert((await page.locator('.pkd-scroll').evaluate(el=>el.scrollLeft))<0);
    }
    await page.getByRole('button',{name:'بزرگ‌نمایی',exact:true}).click();
    assert((await page.locator('.pkd-card').first().evaluate(el=>el.getBoundingClientRect().width/168))>metrics.scale);
    if(expected.length&&width===390){
      await page.getByRole('button',{name:'اندازهٔ مناسب'}).click();
      const bye=page.locator('.pkd-bye').first();
      await bye.scrollIntoViewIfNeeded();
      await bye.locator('xpath=ancestor::article').screenshot({path:evidence+'/'+n+'-bye-detail.png'});
    }
    await page.close();
    console.log('PASS',n,width,'BYE',expected.length);
  }
} finally { await browser?.close(); server.kill(); }
