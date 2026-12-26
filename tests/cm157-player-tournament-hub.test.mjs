import {test} from 'node:test';
import assert from 'node:assert/strict';
import {projectPlayerTournament,personalMatchState,isManagedTournament,eligibleForDetails,readPlayerPublication} from '../src/playerTournamentProjection.ts';
const id='00000000-0000-4000-8000-000000000001';
const a={publicId:'opaque-a',platoId:'Example_A',displayName:'Player A'};
const b={publicId:'opaque-b',platoId:'Example_B',displayName:'Player B'};
const slot=entrant=>({kind:'entrant',entrant});
const match=(matchId,stage,slots,more={})=>({matchId,stage,slots,...more});
const base={id,title:'Fixture',format:'groups_knockout',team:false,status:'ongoing',archived:false,revision:1};
const group={id:'G7',entrants:[a,b],standings:[{entrant:a,rank:2,played:1,wins:0,losses:1,points:0}],qualifiers:[]};
const completed=match('g1','group',[slot(b),slot(a)],{groupId:'G7',scheduledAt:'2026-12-26T17:30:00Z',result:{scores:[3,0],winnerPublicId:'opaque-b'}});
test('managed source is selected only by explicit marker; approved nonreserve only',()=>{
 assert.equal(isManagedTournament({p05_managed:true}),true);
 assert.equal(isManagedTournament({p05_managed:'true'}),true);
 assert.equal(isManagedTournament({p05_managed:false}),false);
 assert.equal(isManagedTournament({}),false);
 for(const status of ['pending','rejected','withdrawn'])assert.equal(eligibleForDetails(status,false),false);
 assert.equal(eligibleForDetails('approved',true),false);
 assert.equal(eligibleForDetails('registered',false),true);
});
test('published seeding, group, rank, results and zero points are real values',()=>{
 const p=projectPlayerTournament({...base,seeding:{metric:'win_rate',entries:[{rank:18,pot:3,entrant:a,gamesPlayed:100,gamesWon:50,winRate:50}]},groups:[group],groupMatches:[completed]},' example_a ');
 assert.equal(p.matched,true);assert.equal(p.seed.rank,18);assert.equal(p.seed.pot,3);
 assert.equal(p.group.id,'G7');assert.equal(p.standing.points,0);
 assert.equal(p.groupMatches[0].side,1);assert.equal(p.groupMatches[0].match.result.scores[1],0);
 assert.equal(personalMatchState(completed,1),'باخت');
});
test('opaque reference links the same entrant even when handle omitted in match',()=>{
 const m=match('k1','R16',[slot({publicId:a.publicId}),slot(b)]);
 const p=projectPlayerTournament({...base,roster:[a,b],knockoutMatches:[m]},'EXAMPLE_A');
 assert.equal(p.knockout.length,1);assert.equal(p.knockout[0].side,0);
});
test('early official bracket placement appears before group finalization',()=>{
 const m=match('k1','R16',[{kind:'group_rank',groupId:'G7',rank:1,entrant:a},{kind:'group_rank',groupId:'G8',rank:2}]);
 const p=projectPlayerTournament({...base,groupFinalized:false,groups:[{...group,qualifiers:[a]}],bracket:{matches:[m]},knockoutMatches:[m]},'Example_A');
 assert.equal(p.groupQualified,true);assert.equal(p.knockout.length,1);
 assert.equal(personalMatchState(m,0),'در انتظار تعیین حریف');
});
test('single-night elimination, direct advance and final podium',()=>{
 const m=match('f','final',[slot(a),slot(b)],{result:{scores:[100,0],winnerPublicId:a.publicId}});
 const bye=match('r','R16',[slot(a),{kind:'bye'}]);
 const p=projectPlayerTournament({...base,format:'knockout_only',knockoutMatches:[bye,m],podium:[{placement:1,entrants:[a]}]},'example_a');
 assert.equal(p.knockout.length,2);assert.equal(p.placement,1);
 assert.equal(personalMatchState(bye,0),'صعود مستقیم');assert.equal(personalMatchState(m,0),'برد');
});
test('never match by name or opaque identifier alone; conflicting IDs fail closed',()=>{
 assert.equal(projectPlayerTournament({...base,roster:[a]},a.displayName).matched,false);
 assert.equal(projectPlayerTournament({...base,roster:[a]},a.publicId).matched,false);
 assert.equal(projectPlayerTournament({...base,roster:[a,{...a,publicId:'other'}]},a.platoId).matched,false);
 assert.equal(projectPlayerTournament({...base,roster:[a,{...a,platoId:'other'}]},a.platoId).matched,false);
});
test('unpublished sections are not invented, and team without public ID cannot be inferred',()=>{
 const p=projectPlayerTournament({...base,team:true,roster:[{displayName:'Team A',publicId:'team'}]},'Example_A');
 assert.equal(p.matched,false);assert.equal(p.seed,undefined);assert.equal(p.group,undefined);assert.equal(p.knockout.length,0);
});
test('cancelled matches and unfinished scores do not invent wins',()=>{
 assert.equal(personalMatchState({...completed,status:'cancelled'},0),'لغوشده');
 assert.equal(personalMatchState({...completed,result:{scores:[0,0]}},0),'نتیجه ثبت‌شده');
 assert.equal(personalMatchState({...completed,result:{scores:[0,null]}},0),'در انتظار بازی');
});
test('404 vs transport or wrong tournament distinguished; no legacy fallback',async()=>{
 const get=(status,data)=>async(path,init)=>{assert.equal(path,'/api/published-tournaments?id='+id);assert.ok(init.signal);return new Response(JSON.stringify(data),{status});};
 assert.deepEqual(await readPlayerPublication(id,get(404,{})),{kind:'unpublished'});
 assert.deepEqual(await readPlayerPublication(id,get(503,{})),{kind:'unavailable'});
 assert.deepEqual(await readPlayerPublication(id,get(200,{...base,id:'other'})),{kind:'unavailable'});
 assert.deepEqual(await readPlayerPublication(id,async()=>{throw Error('offline');}),{kind:'unavailable'});
 assert.deepEqual(await readPlayerPublication(id,get(200,base)),{kind:'ready',event:base});
});
