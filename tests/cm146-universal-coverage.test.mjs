import test from 'node:test';
import assert from 'node:assert/strict';
import {predictionCoverage,publicPredictionEntrants} from '../src/predictionCoverage.ts';
import {acceptsPrediction,officialPredictionValue,predictionMatch} from '../src/universalPrediction.ts';
import {renderTournamentTelegram} from '../src/publishedTournamentTelegram.ts';
const now=Date.parse('2026-12-26T12:00:00Z'),future='2026-12-26T18:00:00Z',past='2026-12-26T11:00:00Z';
const a={publicId:'E1',displayName:'آلفا',platoId:'Alpha_01'},b={publicId:'E2',displayName:'بتا',platoId:'Beta_02'};
const match=(id,stage='group',time=future)=>({matchId:id,stage,status:'scheduled',scheduledAt:time,slots:[{kind:'entrant',entrant:a},{kind:'entrant',entrant:b}]});
const doc={id:'fixture',title:'فوتبال',format:'groups_knockout',team:false,status:'ongoing',archived:false,revision:1,gameCode:'football',groupDrawAllowed:false,
 groups:[{id:'G1',entrants:[a,b],standings:[{entrant:a,rank:1,played:1,wins:1,losses:0,draws:0,points:3,scoreDifference:2}],qualifiers:[a]}],
 groupMatches:[match('g1'),match('g2','group',past),{...match('g3'),scheduledAt:undefined},{...match('g4'),result:{scores:[3,0],winnerPublicId:'E1'}}],
 knockoutMatches:[match('R8-1','R8'),{...match('R4-1','R4'),slots:[{kind:'winner',matchId:'R8-1'},{kind:'entrant',entrant:b}]},{...match('bye','R8'),slots:[{kind:'bye',entrant:a},{kind:'entrant',entrant:b}]}]};
test('group and knockout automatic plan covers future fixtures, champion and exact result without duplicates or BYEs',()=>{
 const p=predictionCoverage(doc,[],now,future);
 assert.equal(p.items.length,7);assert.equal(p.waiting,2);assert.equal(p.expired,1);
 assert.equal(p.items[0].type,'champion');assert.equal(p.items.filter(i=>i.matchId==='g3').length,2);
 const again=predictionCoverage(doc,[{kind:'winner',phase:'group',matchId:'g1'},{kind:'champion'}],now,future);
 assert.equal(again.items.length,5);
 assert.equal(predictionCoverage({...doc,status:'completed'},[],now,future).items.length,0);
 assert.equal(predictionCoverage(doc,[],now,undefined).unscheduled,1);
});
test('legacy uses only scheduled knockout winner, pure knockout and team variants do not invent groups',()=>{
 assert.equal(predictionCoverage(doc,[],now,future,true).items.length,1);
 const ko={...doc,format:'knockout_only',groups:undefined,groupMatches:undefined,team:true};
 assert.equal(predictionCoverage(ko,[],now,future,false,false).items.length,2);
 assert.equal(publicPredictionEntrants(doc).length,2);
});
test('football score constraints reject ties and oversized results; final has stage-specific limit; legacy unchanged',()=>{
 const rule={min:0,max:3,winner_min:3,loser_max:2,allow_draw:false,winner_method:'score',no_show:'manual_review'};
 const spec={kind:'score',phase:'group',matchId:'g1',options:[{id:'E1',label:a.displayName},{id:'E2',label:b.displayName}],scoreRule:rule};
 for(const value of [[0,0],[3,3],[2,1],[4,0],[-1,3],[3,2.1]])assert.equal(acceptsPrediction(spec,value),false);
 assert.equal(acceptsPrediction(spec,[3,2]),true);assert.equal(acceptsPrediction({...spec,scoreRule:{...rule,max:5,winner_min:5,loser_max:4}},[5,4]),true);
 assert.equal(acceptsPrediction({...spec,scoreRule:undefined},[99,99]),true);
 assert.equal(predictionMatch({...doc,groupMatches:[{...doc.groupMatches[0],slots:[{kind:'entrant',entrant:{...a,displayName:'Changed'}},{kind:'entrant',entrant:b}]}]},spec),undefined);
 assert.equal(officialPredictionValue({...doc,status:'completed',podium:[{placement:1,entrants:[a]}]},{kind:'champion',options:[{id:'E1',label:'Old'}]}),undefined);
});
test('Telegram includes real group standing, labels, schedule and unresolved rounds; no invented draws or podium',()=>{
 const overview=renderTournamentTelegram(doc,'overview').join('\n');
 assert.ok(overview.includes('گروه A')&&overview.includes('Alpha_01')&&overview.includes('برد')&&overview.includes('صعود رسمی')&&!overview.includes('مساوی'));
 const knockout=renderTournamentTelegram(doc,'knockout').join('\n');
 assert.ok(knockout.includes('نیمه‌نهایی')&&knockout.includes('برندهٔ R8-1'));
 assert.ok(!knockout.includes('رده‌بندی'));
 assert.ok(renderTournamentTelegram({...doc,groupMatches:[],knockoutMatches:[]},'results').join('\n').includes('هنوز نتیجهٔ رسمی ثبت نشده است'));
});
