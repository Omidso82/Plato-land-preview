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
    assert.equal(await page.locator('.pkd-lines path:not(.pkd-champion-line)').count(),n);
    assert.equal(await page.locator('.pkd-player strong').getByText('0',{exact:true}).count()>0,true);
    const metrics=await page.locator('.pkd-scroll').evaluate(el=>({
      rtl:getComputedStyle(el).direction==='rtl',
      scrollWidth:el.scrollWidth,clientWidth:el.clientWidth,scrollLeft:el.scrollLeft,
      height:el.scrollHeight,documentFits:document.documentElement.scrollWidth<=innerWidth,
      scale:el.querySelector('.pkd-card').getBoundingClientRect().width/168,
    }));
    assert(metrics.rtl&&metrics.documentFits&&metrics.scale>=.89);
    assert.equal(metrics.scrollLeft,0);
    assert(metrics.height<=Math.ceil((108*(n===32?16:n===24?12:n===15?8:8)+32+8)*metrics.scale)+20);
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
  // Reproduce the actual P06 wrapper (generic article styles), 20 entrants,
  // three-digit Domino scores, and the final border on iPhone-sized viewports.
  for(const width of [360,390,430,1440]){
    const page=await browser.newPage({viewport:{width,height:844},isMobile:width<600,hasTouch:width<600,reducedMotion:'reduce'});
    await page.route('**/*',route=>route.request().url().startsWith(origin+'/')?route.continue():route.abort());
    await page.goto(origin+'/tests/r14/index.html?n=20&publication');
    await page.locator('.pkd-card').first().waitFor();
    await page.evaluate(()=>document.fonts.ready);
    assert.equal(await page.locator('.pkd-card').count(),19);
    for(const zoom of [false,true]){
      if(zoom)await page.getByRole('button',{name:'بزرگ‌نمایی',exact:true}).click();
      const bounds=await page.locator('.pkd-extent').evaluate(extent=>{
        const outer=extent.getBoundingClientRect();
        const cards=[...extent.querySelectorAll('.pkd-card,.pkd-champion')];
        const scores=[...extent.querySelectorAll('.pkd-player strong')].filter(el=>el.textContent==='100');
        return {bottomGap:outer.bottom-Math.max(...cards.map(el=>el.getBoundingClientRect().bottom)),
          cardsFit:cards.every(el=>{const box=el.getBoundingClientRect(),css=getComputedStyle(el);return box.top>=outer.top-1&&box.bottom<=outer.bottom-1&&css.marginTop==='0px'&&css.marginBottom==='0px'&&el.scrollHeight<=el.clientHeight+1}),
          scores:scores.length,scoreFits:scores.every(el=>{const css=getComputedStyle(el),b=el.getBoundingClientRect(),scale=el.closest('.pkd-card').getBoundingClientRect().width/168;return css.whiteSpace==='nowrap'&&b.height<=parseFloat(css.lineHeight)*scale+1&&el.scrollWidth<=el.clientWidth+1}),
          aligned:[...extent.querySelectorAll('.pkd-name')].filter(e=>e.querySelector('em')).every(e=>{const a=e.querySelector(':scope > bdi'),b=e.querySelector('em > bdi');return getComputedStyle(a).textAlign==='right'&&getComputedStyle(b).textAlign==='right'&&Math.abs(a.getBoundingClientRect().right-b.getBoundingClientRect().right)<1})};
      });
      assert(bounds.cardsFit&&bounds.bottomGap>=6&&bounds.scores>0&&bounds.scoreFits&&bounds.aligned,JSON.stringify({width,zoom,bounds}));
    }
    await page.screenshot({path:evidence+'/publication-20-'+width+'.png',fullPage:true});
    await page.close();
    console.log('PASS P06 20 players / full bottom border / single-line 100',width);
  }
  for(const width of [390,1440]){
    const page=await browser.newPage({viewport:{width,height:844},isMobile:width<600,hasTouch:width<600,reducedMotion:'reduce'});
    await page.goto(origin+'/tests/r14/index.html?n=24&polish');
    await page.locator('.pkd-champion').waitFor();
    await page.evaluate(()=>document.fonts.ready);
    const geometry=await page.locator('.pkd-player[data-player]').evaluateAll(rows=>rows.map(row=>{
      const name=row.querySelector('.pkd-name'), text=name.firstElementChild, id=name.querySelector('em');
      const score=row.querySelector('strong'), bye=row.querySelector('.pkd-bye');
      const a=name.getBoundingClientRect(), b=score.getBoundingClientRect();
      return {text:text.textContent,bidi:getComputedStyle(text).direction,
        right:getComputedStyle(text).textAlign==='right'&&getComputedStyle(id).textAlign==='right',
        stacked:id.getBoundingClientRect().top>=text.getBoundingClientRect().bottom-.5,
        spaced:a.left>b.right&&(!bye||(a.left>=bye.getBoundingClientRect().right&&bye.getBoundingClientRect().left>=b.right))};
    }));
    assert(geometry.every(row=>row.right&&row.stacked&&row.spaced));
    assert(geometry.some(row=>row.text.startsWith('بازیکن')&&row.bidi==='rtl'));
    assert(geometry.some(row=>row.text.startsWith('Synthetic')&&row.bidi==='ltr'));
    assert(geometry.some(row=>row.text.startsWith('Mixed')&&row.bidi==='ltr'));
    const card=page.getByRole('article',{name:'قهرمان مسابقات'});
    const final=page.locator('.pkd-card[data-stage="final"]');
    const edges=await card.evaluate(el=>{
      const a=el.getBoundingClientRect(), b=document.querySelector('.pkd-card[data-stage="final"]').getBoundingClientRect();
      return a.right<b.left&&Math.abs(a.top-b.top)<1;
    });
    assert(edges);
    assert.equal(await page.locator('.pkd-champion-line').count(),1);
    assert.match(await card.textContent(),/در انتظار تعیین قهرمان/);
    const capture=async state=>{
      await page.getByRole('combobox',{name:'رفتن به مرحله'}).selectOption('champion');
      await card.scrollIntoViewIfNeeded();
      await page.screenshot({path:evidence+'/r17-'+width+'-'+state+'.png'});
    };
    await capture('pending');
    const ids=await final.locator('.pkd-player').evaluateAll(rows=>rows.map(row=>row.dataset.player));
    for(const winner of [1,2]){
      await page.getByRole('button',{name:'Fixture final '+winner}).click();
      assert.equal(await card.locator('.pkd-champion-id').textContent(),ids[winner-1]);
      assert.match(await card.textContent(),/مقام اول/);
      await capture(winner===1?'winner':'corrected');
    }
    await page.getByRole('button',{name:'Fixture final 3'}).click();
    assert.match(await card.textContent(),/در انتظار تعیین قهرمان/);
    await page.close();
    console.log('PASS R17',width,'alignment, pending, champion, correction and unknown winner');
  }
} finally { await browser?.close(); server.kill(); }
