import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

import ts from 'typescript';

const manager = await readFile(new URL('../src/TournamentKnockoutManager.tsx', import.meta.url), 'utf8');
const managerSource = ts.createSourceFile('TournamentKnockoutManager.tsx', manager, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX);
const compact = node => node.getText().replace(/\s+/g, '');
function collect(source, predicate) {
  const matches = [];
  const visit = node => { if (predicate(node)) matches.push(node); ts.forEachChild(node, visit); };
  visit(source);
  return matches;
}
function callback(name) {
  const matches = collect(managerSource, node => ts.isVariableDeclaration(node) && ts.isIdentifier(node.name) && node.name.text === name);
  assert.equal(matches.length, 1, `${name} must be declared exactly once`);
  const call = matches[0].initializer;
  assert.ok(call && ts.isCallExpression(call) && call.expression.getText() === 'useCallback', `${name} must use useCallback`);
  const [handler, dependencies] = call.arguments;
  assert.ok(handler && ts.isArrowFunction(handler) && ts.isBlock(handler.body), `${name} needs a bounded callback body`);
  assert.ok(dependencies && ts.isArrayLiteralExpression(dependencies), `${name} must declare dependencies`);
  return { body: handler.body.getText(), deps: dependencies.elements.map(compact) };
}

test('the manager refresh reloads authoritative registration status and knockout snapshot', async () => {
  const refresh = callback('refreshManagerState');
  assert.match(refresh.body, /await loadTournaments\(\)/);
  assert.match(refresh.body, /await loadSnapshot\(tournamentId\)/);
  assert.deepEqual(refresh.deps, ['loadTournaments', 'loadSnapshot', 'selectedId']);
  assert.match(manager, /onClick=\{\(\) => void refreshManagerState\(\)\}/);
  assert.match(manager, /\[active, registrationRevision, refreshManagerState\]/);
  const app = await readFile(new URL('../src/App.tsx', import.meta.url), 'utf8');
  const appSource = ts.createSourceFile('App.tsx', app, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX);
  const elements = collect(appSource, node => (ts.isJsxSelfClosingElement(node) || ts.isJsxOpeningElement(node)) && node.tagName.getText() === 'TournamentKnockoutManager');
  assert.equal(elements.length, 1, 'exactly one knockout manager is wired into the results section');
  const attribute = name => {
    const props = elements[0].attributes.properties.filter(prop => ts.isJsxAttribute(prop) && prop.name.getText() === name);
    assert.equal(props.length, 1, `manager must receive exactly one ${name} prop`);
    const init = props[0].initializer;
    assert.ok(init && ts.isJsxExpression(init) && init.expression, `${name} must be an explicit expression`);
    return compact(init.expression);
  };
  // Attribute order has no semantic effect. The activation and complete revision
  // expression, not their position before other props, are the contract.
  assert.equal(attribute('active'), "adminSection==='results'");
  assert.equal(attribute('registrationRevision'), 'JSON.stringify(tournaments.map(t=>[t.id,t.published,t.status,t.registrationEnabled,t.registrationEndsAt]))');
  assert.equal(attribute('legacyOnly'), "import.meta.env.VITE_P05_ADAPTIVE_ADMIN==='true'");
});

test('registration-query failures clear the stale draw gate fail-closed', () => {
  const load = callback('loadTournaments');
  assert.deepEqual(load.deps, ['selectedId', 'legacyOnly']);
  assert.match(load.body, /registration_open/);
  assert.match(load.body, /registration_ends_at/);
  assert.match(load.body, /setTournaments\(\[\]\); setSelectedId\(''\); setSnapshot\(null\)/);
  assert.match(load.body, /if \(queryError\) throw queryError/);
  assert.match(load.body, /return null;/);
  assert.match(load.body, /!legacyOnly\|\|t\.platform_settings\?\.p05_managed!==true/);
});


// Exercise the real React manager in a browser with an isolated in-memory API.
// The PostgreSQL integration test separately exercises the real RPCs and public projection.
import { createServer } from 'vite';
import { spawn } from 'node:child_process';
import { access, mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

test('owner can close, draw, reset and redraw after refreshing the mounted manager', { timeout: 90000 }, async () => {
  const fixture = `
const tournament = {id:'synthetic-15',title:'Synthetic Mench',game_type:'منچ',status:'published',registration_open:true,registration_ends_at:null,starts_at:null};
const managed = {...tournament,id:'synthetic-managed',title:'Synthetic adaptive event',platform_settings:{p05_managed:true}};
const players = Array.from({length:15},(_,i)=>({registration_id:'p'+i,display_name:'Synthetic '+i,plato_id:'QA'+i}));
let locked=false, fail=false, history=[], calls=[];
const copy=x=>JSON.parse(JSON.stringify(x));
const snapshot=()=>({eligible_count:15,locked,can_reset_draw:locked,reset_history:copy(history),draw:locked?{entrant_count:15,main_round_size:8,preliminary_count:7,bye_count:1,bye_entrants:[players[0]],matches:Array.from({length:7},(_,i)=>({key:'P'+i,round:0,stage:'preliminary',slot_one:players[1+i*2],slot_two:players[2+i*2],score_one:null,score_two:null,winner_registration_id:null}))}:null});
window.__knockoutFixture={setOpen:v=>{tournament.registration_open=v},setStart:v=>{tournament.starts_at=v},setEnd:v=>{tournament.registration_ends_at=v},setFail:v=>{fail=v},calls};
export const supabase={
 from(name){if(name!=='tournaments')throw Error('unexpected table');return {select(){return {in(){return {async order(){return fail?{data:null,error:{message:'fixture unavailable'}}:{data:[copy(tournament),copy(managed)],error:null}}}}}}}},
 async rpc(name,args){
  calls.push(name);
  if(args.p_tournament_id!==tournament.id)return {error:{message:'wrong tournament'}};
  if(name==='tournament_knockout_admin_snapshot')return {data:snapshot(),error:null};
  if(name==='tournament_knockout_create_draw'){
   if(tournament.registration_open||locked)return {error:{message:'draw blocked'}};
   locked=true;return {data:{},error:null};
  }
  if(name==='tournament_knockout_reset_draw'){
   if(!locked||args.p_confirmation!=='RESET_DRAW_AND_REOPEN_REGISTRATION')return {error:{message:'reset blocked'}};
   locked=false;tournament.registration_open=true;history.push({reset_at:'2026-12-15T00:00:00Z',entrant_count:15,draw_revision:1});
   return {data:{reset_at:'2026-12-15T00:00:00Z'},error:null};
  }
  return {error:{message:'unexpected RPC'}};
 }
};`;
  const plugin = {
    name:'isolated-knockout-ui', enforce:'pre',
    resolveId(source, importer) {
      if(source==='virtual:knockout-entry') return '\0knockout-entry';
      if(source==='./supabase' && importer?.endsWith('/src/TournamentKnockoutManager.tsx')) return '\0knockout-fixture';
    },
    load(id) {
      if(id==='\0knockout-fixture') return fixture;
      if(id==='\0knockout-entry') return `import React,{useState} from 'react'; import {createRoot} from 'react-dom/client'; import Manager from '/src/TournamentKnockoutManager.tsx'; function Owner(){const [active,setActive]=useState(true);const [revision,setRevision]=useState('open');const [legacyOnly,setLegacyOnly]=useState(false);return React.createElement(React.Fragment,null,React.createElement('button',{onClick:()=>setLegacyOnly(v=>!v)},'fixture toggle legacy'),React.createElement('button',{onClick:()=>setActive(false)},'fixture editor'),React.createElement('button',{onClick:()=>{window.__knockoutFixture.setOpen(false);setRevision('closed')}},'fixture save closed'),React.createElement('button',{onClick:()=>setActive(true)},'fixture results'),React.createElement('div',{hidden:!active},React.createElement(Manager,{active,registrationRevision:revision,legacyOnly})));} window.confirm=()=>true; createRoot(document.getElementById('root')).render(React.createElement(Owner));`;
    },
    configureServer(server) {
      server.middlewares.use((req,res,next)=>{
        if(req.url!=='/__knockout_ui_test__')return next();
        res.setHeader('content-type','text/html');
        res.end('<!doctype html><html><body><div id="root"></div><script type="module" src="/@id/virtual:knockout-entry"></script></body></html>');
      });
    }
  };
  const choices=['/usr/bin/google-chrome','/usr/bin/google-chrome-stable','/opt/google/chrome/chrome','/usr/bin/chromium','/usr/bin/chromium-browser'];
  let binary;for(const p of choices){try{await access(p);binary=p;break}catch{}}
  assert.ok(binary,'Chrome/Chromium is required for the isolated UI test');
  const profile=await mkdtemp(join(tmpdir(),'knockout-ui-'));
  let server,chrome;
  try {
    server=await createServer({configFile:false,plugins:[plugin],logLevel:'error',optimizeDeps:{include:['react','react-dom/client']},server:{host:'127.0.0.1',port:4179,strictPort:true}});
    await server.listen();
    chrome=spawn(binary,['--headless=new','--no-sandbox','--disable-gpu','--disable-dev-shm-usage','--remote-debugging-pipe','--user-data-dir='+profile,'about:blank'],{stdio:['ignore','ignore','pipe','pipe','pipe']});
    let buf='',seq=0;const pending=new Map();
    chrome.stdio[4].setEncoding('utf8');
    chrome.stdio[4].on('data',chunk=>{
      buf+=chunk;let end;
      while((end=buf.indexOf('\0'))>=0){
        const raw=buf.slice(0,end);buf=buf.slice(end+1);if(!raw)continue;
        const msg=JSON.parse(raw), p=pending.get(msg.id);
        if(p){pending.delete(msg.id);msg.error?p.reject(Error(msg.error.message)):p.resolve(msg.result);}
      }
    });
    function cdp(method,params={},sessionId) {
      const id=++seq;return new Promise((resolve,reject)=>{
        pending.set(id,{resolve,reject});
        chrome.stdio[3].write(JSON.stringify({id,method,params,...(sessionId?{sessionId}:{})})+'\0');
        setTimeout(()=>{if(pending.delete(id))reject(Error('CDP timeout: '+method))},15000).unref();
      });
    }
    const target=await cdp('Target.createTarget',{url:'about:blank'});
    const {sessionId}=await cdp('Target.attachToTarget',{targetId:target.targetId,flatten:true});
    await cdp('Page.enable',{},sessionId);
    await cdp('Runtime.enable',{},sessionId);
    async function evaluate(expression){
      const r=await cdp('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true},sessionId);
      if(r.exceptionDetails)throw Error(r.exceptionDetails.exception?.description||r.exceptionDetails.text);
      return r.result.value;
    }
    async function wait(expression){
      for(let i=0;i<100;i++){if(await evaluate(expression))return;await delay(100)}
      throw Error('UI condition timed out: '+expression+'; page: '+await evaluate('document.body.innerText.slice(0,1200)'));
    }
    const button=text=>'Array.from(document.querySelectorAll("button")).find(b=>b.textContent.includes('+JSON.stringify(text)+'))';
    const click=async text=>{const b=button(text);assert.equal(await evaluate('Boolean('+b+')'),true);await evaluate('('+b+').click()')};
    const draw='ساخت و قفل قرعهٔ تصادفی',refresh='به‌روزرسانی',reset='پاک‌کردن قرعه و بازگشایی ثبت‌نام';
    await cdp('Page.navigate',{url:'http://127.0.0.1:4179/__knockout_ui_test__'},sessionId);
    await wait('Boolean('+button('پس از بسته‌شدن ثبت‌نام فعال می‌شود')+')');
    const selectorValues='Array.from(document.querySelectorAll("select option")).map(o=>o.value)';
    assert.deepEqual(await evaluate(selectorValues),['synthetic-15','synthetic-managed']);
    await click('fixture toggle legacy');
    await wait(selectorValues+'.join(",")==="synthetic-15"');
    assert.deepEqual(await evaluate(selectorValues),['synthetic-15'],'adaptive event must not enter the legacy draw selector');
    await click('fixture toggle legacy');
    await wait(selectorValues+'.join(",")==="synthetic-15,synthetic-managed"');
    assert.equal(await evaluate('('+button('پس از بسته‌شدن ثبت‌نام فعال می‌شود')+').disabled'),true);
    // The owner editor saves while the results panel remains mounted and hidden.
    // Re-entering results must refresh without pressing its own refresh button.
    await click('fixture editor'); await click('fixture save closed'); await click('fixture results');
    await wait('Boolean('+button(draw)+' && !('+button(draw)+').disabled)');
    await evaluate("window.__knockoutFixture.setOpen(true); window.dispatchEvent(new Event('focus'))");
    await wait('Boolean('+button('پس از بسته‌شدن ثبت‌نام فعال می‌شود')+')');
    await evaluate("window.__knockoutFixture.setStart('2000-01-01T00:00:00Z')");
    await click(refresh);
    await wait('Boolean('+button('پس از بسته‌شدن ثبت‌نام فعال می‌شود')+' && !('+button(refresh)+').disabled)');
    assert.equal(await evaluate('('+button('پس از بسته‌شدن ثبت‌نام فعال می‌شود')+').disabled'),true);
    await evaluate("window.__knockoutFixture.setStart(null); window.__knockoutFixture.setEnd('2000-01-01T00:00:00Z')");
    await click(refresh);await wait('Boolean('+button(draw)+' && !('+button(draw)+').disabled)');
    await evaluate("window.__knockoutFixture.setEnd('2999-01-01T00:00:00Z')");
    await click(refresh);await wait('Boolean('+button('پس از بسته‌شدن ثبت‌نام فعال می‌شود')+' && !('+button(refresh)+').disabled)');
    await evaluate('window.__knockoutFixture.setEnd(null); window.__knockoutFixture.setOpen(false)');
    await click(refresh);
    await wait('Boolean('+button(draw)+' && !('+button(draw)+').disabled)');
    await click(draw);await wait('Boolean('+button(reset)+')');
    assert.match(await evaluate('document.body.innerText'),/قرعه قفل شده/);
    await click(reset);
    await wait('Boolean('+button('پس از بسته‌شدن ثبت‌نام فعال می‌شود')+')');
    assert.equal(await evaluate('('+button('پس از بسته‌شدن ثبت‌نام فعال می‌شود')+').disabled'),true);
    await evaluate('window.__knockoutFixture.setOpen(false)');
    await click(refresh);await wait('Boolean('+button(draw)+' && !('+button(draw)+').disabled)');
    await click(draw);await wait('Boolean('+button(reset)+')');
    const calls=await evaluate('window.__knockoutFixture.calls');
    assert.equal(calls.filter(x=>x==='tournament_knockout_create_draw').length,2);
    assert.equal(calls.filter(x=>x==='tournament_knockout_reset_draw').length,1);
    await evaluate('window.__knockoutFixture.setFail(true)');
    await click(refresh);await wait('Boolean(document.querySelector("[role=alert]"))');
    assert.equal(await evaluate('Boolean('+button(draw)+')'),false);
  } finally {
    if(chrome)chrome.kill();
    if(server)await server.close();
    await rm(profile,{recursive:true,force:true,maxRetries:5,retryDelay:100});
  }
});
