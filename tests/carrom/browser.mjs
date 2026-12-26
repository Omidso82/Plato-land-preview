import { chromium, webkit } from '@playwright/test';
import { spawn } from 'node:child_process';
import assert from 'node:assert/strict';
import fs from 'node:fs';
const origin='http://127.0.0.1:4179';
const server=spawn('node',['node_modules/vite/bin/vite.js','--host','127.0.0.1','--port','4179','--strictPort'],{stdio:'inherit'});
try{
  for(let i=0;i<50;i++){try{if((await fetch(origin+'/tests/carrom/browser.html')).ok)break;}catch{}await new Promise(r=>setTimeout(r,200));}
  for(const [engine,browserType,width] of [['Chromium',chromium,1280],['WebKit',webkit,390]]){
    const browser=await browserType.launch();
    try{
      const context=await browser.newContext({viewport:{width,height:844},isMobile:width===390&&engine==='WebKit',hasTouch:width===390});
      const page=await context.newPage();
      page.on('pageerror',error=>console.error(error));
      for(const view of ['16-first','16-final','14-first','14-final']){
        const doc=JSON.parse(fs.readFileSync('tests/carrom/browser-data/carrom-'+view+'.json','utf8'));
        await page.goto(origin+'/tests/carrom/browser.html?view='+view);
        await page.locator('.pkd-card').first().waitFor();
        assert.equal(await page.locator('.pkd-card').count(),doc.knockoutMatches.length);
        assert.equal(await page.locator('.pkd-card[data-stage="third_place"]').count(),0);
        for(const m of doc.knockoutMatches){
          const card=page.locator('.pkd-card[data-match="'+m.matchId+'"]');
          for(const [i,slot] of m.slots.entries()){
            const el=card.locator('.pkd-player').nth(i);
            if(slot.entrant?.displayName)assert.match(await el.innerText(),new RegExp(slot.entrant.displayName));
            if(slot.entrant?.platoId)assert.match(await el.innerText(),new RegExp(slot.entrant.platoId));
            if(m.result?.scores[i]!=null)assert.equal(await el.locator('strong').innerText(),String(m.result.scores[i]));
            if(m.result?.winnerPublicId&&slot.entrant?.publicId===m.result.winnerPublicId)assert.equal(await el.getAttribute('data-winner'),'true');
          }
        }
        if(view.includes('final')){
          const champ=doc.podium[0].entrants[0];
          assert.equal(await page.locator('.pkd-champion-name').innerText(),champ.displayName);
          assert.equal(await page.locator('.pkd-champion-id').innerText(),champ.platoId);
        }else assert.match(await page.locator('.pkd-champion').innerText(),/در انتظار تعیین قهرمان/);
        assert.equal(await page.locator('.pkd-bye').count(),view.startsWith('14')?2:0);
        assert(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth),'No whole-page horizontal overflow');
        await page.getByRole('combobox',{name:'رفتن به مرحله'}).selectOption('final');
        await page.screenshot({path:'carrom-'+engine+'-'+view+'.png'});
        console.log('BROWSER PASS '+engine+' '+width+'px '+view);
      }
      await context.close();
    }finally{await browser.close();}
  }
}finally{server.kill();}
