import {scoreOptions,scoreOption,actualOption,eligibleExact,validConfig,walkoverResult} from '../src/exactScore.ts';
const c={players:['A','B'] as [string,string],target:5};
function eq(a:unknown,b:unknown){if(JSON.stringify(a)!==JSON.stringify(b))throw Error(JSON.stringify({a,b}));}
Deno.test('ten unique legal scores',()=>{eq(new Set(scoreOptions(c)).size,10);});
Deno.test('exact result and reversed fixture order',()=>{eq(actualOption(c,['A','B'],5,2),'A | 5-2');eq(actualOption(c,['B','A'],2,5),'A | 5-2');});
Deno.test('invalid scores and changed players',()=>{eq(scoreOption(c,5,5),null);eq(scoreOption(c,4,2),null);eq(actualOption(c,['A','C'],5,2),null);});
Deno.test('only exact predictions eligible',()=>{eq(eligibleExact([{id:'1',prediction:'A | 5-2'},{id:'2',prediction:'A | 5-1'},{id:'3',prediction:'B | 5-2'},{id:'4',prediction:'A | 5-2'}],'A | 5-2'),['1','4']);});
Deno.test('no correct predictions means no winner',()=>{eq(eligibleExact([{id:'1',prediction:'A | 5-1'}],'A | 5-2'),[]);});
Deno.test('different target and invalid players',()=>{eq(scoreOptions({...c,target:7}).length,14);eq(validConfig({players:['A','a'],target:5}),false);});

Deno.test('WO has no winners or prize and preserves participant count',()=>{const r=walkoverResult(20);eq(r.cancelled_reason,'walkover');eq(r.winner_plato_ids,[]);eq(r.prize_winner_plato_id,'');eq(r.prize_description,'');eq(r.total_participants,20);});
Deno.test('played five zero remains eligible',()=>{eq(eligibleExact([{id:'1',prediction:'A | 5-0'}],actualOption(c,['A','B'],5,0)),['1']);});
