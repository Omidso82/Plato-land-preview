import {assert,assertEquals,assertStringIncludes} from 'jsr:@std/assert';
import {buildSeries4KnockoutReport} from '../src/series4TelegramKnockoutReport.ts';
import {projectSeries4Knockout} from "../src/series4KnockoutProjection.ts";
import {adaptSeries4Knockout} from "../src/series4TournamentReadAdapter.ts";
const p=(g:string,r:number)=>({plato_id:g+r,group:g,rank:r,label:(r===1?'نفر اول گروه ':'نفر دوم گروه ')+g});
const m=(id:string,fromA:string,fromB:string)=>({id,fromA,fromB});
const pairs=[['A',1,'F',2],['B',1,'G',2],['C',1,'H',2],['D',1,'E',2],['E',1,'A',2],['F',1,'B',2],['G',1,'C',2],['H',1,'D',2]] as const;
const bracket={firstRound:pairs.map((x,i)=>({id:'R16-'+(i+1),a:p(x[0],x[1]),b:p(x[2],x[3])})),laterRounds:[
 [m('R8-1','R16-1','R16-2'),m('R8-2','R16-3','R16-4'),m('R8-3','R16-5','R16-6'),m('R8-4','R16-7','R16-8')],
 [m('R4-1','R8-1','R8-2'),m('R4-2','R8-3','R8-4')],[m('R2-1','R4-1','R4-2')],
],thirdPlace:m('THIRD-1','R4-1','R4-2')};
const qualifiedBracket={...bracket,resolvedSlots:{A1:'STALE',A2:'STALE'}};
const fixtures='ABCDEFGH'.split('').flatMap(group_name=>[1,2,3,4].flatMap(a=>[1,2,3,4].filter(b=>b>a).map(b=>({group_name,player_a_plato_id:group_name+a,player_b_plato_id:group_name+b,result_status:'completed' as const,score_a:5,score_b:0}))));
const scores=[...Array.from({length:8},(_,i)=>({match_id:'R16-'+(i+1),score_a:5,score_b:2})),
 {match_id:'R8-1',score_a:5,score_b:2},{match_id:'R8-2',score_a:2,score_b:5},{match_id:'R8-3',score_a:5,score_b:2},{match_id:'R8-4',score_a:2,score_b:5},
 {match_id:'R4-1',score_a:5,score_b:2},{match_id:'R4-2',score_a:2,score_b:5},{match_id:'THIRD-1',score_a:2,score_b:5},{match_id:'R2-1',score_a:5,score_b:2}];
Deno.test('all five stages generate independent schedules and result reports',()=>{
 for(const stage of ['R16','R8','R4','THIRD','R2'] as const){
  const schedule=buildSeries4KnockoutReport(bracket,scores,{[stage]:'2026-12-15'},stage,false,fixtures);
  const result=buildSeries4KnockoutReport(bracket,scores,{[stage]:'2026-12-15'},stage,true,fixtures);
  assert(schedule.text.length>0,stage+' schedule missing');assert(result.text.length>0,stage+' results missing');
  assertStringIncludes(schedule.text,stage==='THIRD'?'THIRD-1':stage+'-1');assertStringIncludes(result.text,stage==='THIRD'?'THIRD-1':stage+'-1');
 }
});
Deno.test('reports recompute slots and transfer semifinal winners and losers',()=>{
 const round16=buildSeries4KnockoutReport(bracket,[],undefined,'R16').text;
 assertStringIncludes(round16,'نفر اول گروه A');assertStringIncludes(round16,'نفر دوم گروه F');
 assertStringIncludes(buildSeries4KnockoutReport(qualifiedBracket,scores,undefined,'R2',true,fixtures).text,'R2-1 · \u2068A1 (\u20665\u2069)\u2069 — \u2068H1 (\u20662\u2069)\u2069');
 assertStringIncludes(buildSeries4KnockoutReport(qualifiedBracket,scores,undefined,'THIRD',true,fixtures).text,'THIRD-1 · \u2068D1 (\u20662\u2069)\u2069 — \u2068E1 (\u20665\u2069)\u2069');
});
Deno.test('empty result and missing bracket fail closed without sending',()=>{
 assert(buildSeries4KnockoutReport(undefined,[],undefined).emptyReason==='bracket_missing');
 assert(buildSeries4KnockoutReport(bracket,[],undefined,'THIRD',true,fixtures).emptyReason==='results_missing');
 assert(buildSeries4KnockoutReport(bracket,scores,undefined,'THIRD',true,fixtures).text.includes('THIRD-1'));
});

Deno.test('shared read model retains the Series 4 projection with resolved and pending slots',()=>{
 for (const groupResults of [fixtures,[]]) {
  const prior=projectSeries4Knockout(qualifiedBracket,scores,groupResults);
  const model=adaptSeries4Knockout(qualifiedBracket,scores,groupResults,{'R16':'2026-12-15'});
  assert(model.tournamentId==='series4');
  assert(model.rulesRevision===undefined&&model.sourceRevision===undefined);
  assertEquals(model.matches.map(match=>({
   id:match.matchId,stage:match.stage,
   players:match.slots.map(slot=>slot.kind==='unknown'?null:slot.entrant?.publicId??null),
   feeders:match.slots.map(slot=>slot.kind==='winner'||slot.kind==='loser'?slot.matchId:undefined),
   scores:match.result?.scores,
  })),prior.map(row=>({
   id:row.id,stage:row.stage,players:[row.a,row.b],feeders:[row.sourceA,row.sourceB],
   scores:row.score?[row.score.score_a,row.score.score_b] as const:undefined,
  })));
  assertEquals(model.matches[0].slots[0],{kind:'group_rank',groupId:'A',rank:1,entrant:groupResults.length?{publicId:'A1'}:undefined});
  assertEquals(model.matches[0].scheduledDate,'2026-12-15');
  assertEquals(model.matches[0].scheduledAt,undefined);
  assertEquals(model.matches.find(match=>match.stage==='THIRD')?.slots.map(slot=>slot.kind),['loser','loser']);
  assertEquals(model.matches.find(match=>match.stage==='R2')?.slots.map(slot=>slot.kind),['winner','winner']);
 }
 const zeroScore=scores.map((score,i)=>i===0?{...score,score_b:0}:score);
 assertStringIncludes(buildSeries4KnockoutReport(bracket,zeroScore,undefined,'R16',true,fixtures).text,'\u2068F2 (\u20660\u2069)\u2069');
});
