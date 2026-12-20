import {scoreOption,scoreOptions,actualOption} from '../src/exactScore.ts';

const config:{players:[string,string];target:number;maxScore:number}={players:['_Rz_','ghashang'],target:5,maxScore:7};
function eq(a:unknown,b:unknown){if(JSON.stringify(a)!==JSON.stringify(b))throw Error(JSON.stringify({a,b}));}

Deno.test('Series 4 final allows independent 5, 6, or 7 winner scores and 0–4 loser scores',()=>{
 const options=scoreOptions({...config,players:[...config.players] as [string,string]});
 eq(options.length,30);
 assert.equal(scoreOption({...config,players:[...config.players]},6,4),'_Rz_ | 6-4');
 assert.equal(scoreOption({...config,players:[...config.players]},4,7),'ghashang | 7-4');
 assert.equal(scoreOption({...config,players:[...config.players]},5,0),'_Rz_ | 5-0');
});

test('ties, sub-five wins, loser scores above four, and scores above seven are rejected',()=>{
 const c={...config,players:[...config.players] as [string,string]};
 for(const [a,b] of [[5,5],[4,3],[8,0],[7,5],[0,8]]) assert.equal(scoreOption(c,a,b),null);
});

test('existing 5-x canonical predictions and reversed official player order remain compatible',()=>{
 const c={...config,players:[...config.players]};
 assert(scoreOptions(c).includes('_Rz_ | 5-4'));
 assert.equal(actualOption(c,['ghashang','_Rz_'],4,6),'_Rz_ | 6-4');
 assert.equal(actualOption(c,['_Rz_','ghashang'],5,0),'_Rz_ | 5-0');
});
