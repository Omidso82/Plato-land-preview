import test from 'node:test';
import assert from 'node:assert/strict';
import {createTelegramIdentities,renderTournamentTelegram} from '../src/publishedTournamentTelegram.ts';
const E=(publicId,displayName)=>({publicId,displayName});
const a=E('E1','بازیکن الف'),b=E('E2','Player B');
const match={matchId:'R2-1',stage:'final',slots:[{kind:'entrant',entrant:a},{kind:'entrant',entrant:b}],result:{scores:[100,85],winnerPublicId:'E1'}};
const doc={id:'fixture',title:'نمونه',format:'knockout_only',team:false,status:'completed',archived:false,revision:1,roster:[a,b],knockoutMatches:[match],groups:[{id:'A',entrants:[a,b],qualifiers:[a]}],podium:[{placement:1,entrants:[a]}]};
const registration=(id,display_name,plato_id,team_name=null)=>({id,display_name,plato_id,team_name});
const rows=[registration('r1',a.displayName,'alpha_01'),registration('r2',b.displayName,'beta.02')];
const strip=s=>s.replace(/[\u2066\u2069]/g,'');
const report=(d,t,rs=rows,ms=[])=>strip(renderTournamentTelegram(d,t,createTelegramIdentities(d,rs,ms)).join('\n'));
test('all four report templates label exact name and Plato ID; result, winner, podium and qualification included',()=>{
 for(const t of ['overview','schedule','results','knockout']){
  const text=report(doc,t);
  assert.ok(text.includes('بازیکن الف (alpha_01)')&&text.includes('Player B (beta.02)'),t);
  assert.ok(!text.includes('r1')&&!text.includes('r2'),t);
 }
 const result=report(doc,'results');
 assert.ok(result.includes('100')&&result.includes('85')&&result.includes('برنده بازیکن الف (alpha_01)')&&result.includes('رتبهٔ'));
 assert.ok(report(doc,'overview').includes('صعود رسمی · بازیکن الف (alpha_01)'));
 assert.equal(a.platoId,undefined);
});
test('stale or reordered roster and duplicate names cannot attach a wrong ID',()=>{
 for(const bad of [[...rows].reverse(),[rows[0]], [...rows,registration('r3','Other','other')]]) {
  const text=report(doc,'results',bad);
  assert.ok(text.includes('آیدی تأیید نشده')&&!text.includes('alpha_01')&&!text.includes('beta.02'));
 }
 const duplicate={...doc,roster:[a,E('E2',a.displayName)],groups:undefined,knockoutMatches:undefined,podium:undefined};
 assert.ok(!report(duplicate,'overview',[rows[0],registration('r2',a.displayName,'beta.02')]).includes('beta.02'));
});
test('trusted projected bracket ID survives stale roster; unknown slot does not invent an ID',()=>{
 const d={...doc,team:false,roster:[{...a,platoId:'verified-A'}],groups:undefined,podium:undefined,
 knockoutMatches:[{...match,slots:[{kind:'entrant',entrant:{...a,platoId:'verified-A'}},{kind:'winner',matchId:'R4-2'}],result:undefined}]};
 const text=report(d,'schedule',[]);
 assert.ok(text.includes('بازیکن الف (verified-A)')&&text.includes('برندهٔ R4-2')&&!text.includes('آیدی تأیید نشده'));
});
test('team member IDs are restricted to visible members and correct team, including legs and no-show',()=>{
 const ta={...E('E1','تیم A'),members:[{name:'Same',captain:true}]},tb={...E('E2','تیم B'),members:[{name:'Same',captain:true}]};
 const tr=[registration('t1','captain A','first-id','تیم A'),registration('t2','captain B','second-id','تیم B')];
 const members=[{registration_id:'t1',name:'Same',plato_id:'first-id'},{registration_id:'t2',name:'Same',plato_id:'second-id'},{registration_id:'t1',name:'Hidden',plato_id:'hidden-id'}];
 const d={...doc,team:true,roster:[ta,tb],groups:undefined,podium:undefined,knockoutMatches:[{...match,slots:[{kind:'entrant',entrant:ta},{kind:'entrant',entrant:tb}],result:{...match.result,legs:[{first:'Same',second:'Same',scores:[3,1]},{first:'Same',second:'Same',forfeitWinner:0}]}}]};
 assert.ok(report(d,'overview',tr,members).includes('Same (first-id)')&&report(d,'overview',tr,members).includes('Same (second-id)'));
 const result=report(d,'results',tr,members);
 assert.ok(result.includes('Same (first-id)')&&result.includes('عدم حضور Same (second-id)')&&!result.includes('hidden-id'));
 const hidden={...d,roster:[E('E1','تیم A'),E('E2','تیم B')],knockoutMatches:undefined};
 assert.ok(!report(hidden,'overview',tr,members).includes('first-id'));
});
test('invalid handles excluded; large lists keep every verified ID and stay within Telegram length',()=>{
 const roster=Array.from({length:80},(_,i)=>E('E'+(i+1),'نام '+i+' '+('x'.repeat(100))));
 const large={...doc,roster,groups:[{id:'1',entrants:roster}],knockoutMatches:undefined,podium:undefined};
 const rr=roster.map((e,i)=>registration('row'+i,e.displayName,'handle_'+i));
 const pages=renderTournamentTelegram(large,'overview',createTelegramIdentities(large,rr));
 assert.ok(pages.every(p=>p.length<=3900));
 for(const row of rr)assert.ok(strip(pages.join('\n')).includes('('+row.plato_id+')'));
 const malformed=report(doc,'overview',[registration('r1',a.displayName,'bad id'),rows[1]]);
 assert.ok(!malformed.includes('bad id')&&malformed.includes('آیدی تأیید نشده'));
});
