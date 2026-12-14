import { fixedSeries4TopTwo, type Series4GroupScoreRow } from '../src/series4GroupScoring.ts';
function fixture(a:string,b:string,sa:number|null,sb:number|null):Series4GroupScoreRow {
 return {group_name:'A',player_a_plato_id:a,player_b_plato_id:b,result_status:sa===null?'pending':'completed',score_a:sa,score_b:sb};
}
function assert(value:boolean){if(!value)throw new Error('Unexpected qualification');}
Deno.test('fixed first and second before final fixture; correction removes certainty',()=>{
 const rows=[fixture('a','b',5,0),fixture('a','c',5,0),fixture('a','d',5,0),fixture('b','c',5,0),fixture('b','d',5,0),fixture('c','d',null,null)];
 const fixed=fixedSeries4TopTwo(rows,'A');
 assert(fixed.size===2&&fixed.get(1)==='a'&&fixed.get(2)==='b');
 rows[4]=fixture('b','d',null,null);
 assert(!fixedSeries4TopTwo(rows,'A').has(2));
});
Deno.test('incomplete fixtures and uncertain initial standings never fill slots',()=>{
 const rows=[fixture('a','b',null,null),fixture('a','c',null,null),fixture('a','d',null,null),fixture('b','c',null,null),fixture('b','d',null,null),fixture('c','d',null,null)];
 assert(fixedSeries4TopTwo(rows,'A').size===0);
 assert(fixedSeries4TopTwo(rows.slice(1),'A').size===0);
});

const restrictedPairs:[string,string][]=[['a','b'],['a','c'],['a','d'],['b','c'],['b','d'],['c','d']];
type RestrictedOutcome=0|1|2; // side A wins 5-0, side B wins 5-0, or double no-show
function restrictedRows(outcomes:Array<RestrictedOutcome|null>):Series4GroupScoreRow[] {
 return restrictedPairs.map(([a,b],i)=>{
  const outcome=outcomes[i];
  if(outcome===null)return fixture(a,b,null,null);
  if(outcome===2)return {group_name:'A',player_a_plato_id:a,player_b_plato_id:b,result_status:'double_no_show',score_a:null,score_b:null} as Series4GroupScoreRow;
  return fixture(a,b,outcome===0?5:0,outcome===1?5:0);
 });
}
function restrictedUniqueTopTwo(outcomes:RestrictedOutcome[]):Array<string|undefined> {
 const points=new Map<string,number>(),setsFor=new Map<string,number>(),setsAgainst=new Map<string,number>();
 const headToHead=new Map<string,string>();
 for(const [a,b] of restrictedPairs){for(const id of [a,b]){points.set(id,0);setsFor.set(id,0);setsAgainst.set(id,0);}}
 outcomes.forEach((outcome,i)=>{
  if(outcome===2)return;
  const [a,b]=restrictedPairs[i], winner=outcome===0?a:b, loser=outcome===0?b:a;
  points.set(winner,points.get(winner)!+3);setsFor.set(winner,setsFor.get(winner)!+5);setsAgainst.set(loser,setsAgainst.get(loser)!+5);headToHead.set(winner,loser);
 });
 const compareCore=(a:string,b:string)=>points.get(b)!-points.get(a)!||
  ((setsFor.get(b)!-setsAgainst.get(b)!)-(setsFor.get(a)!-setsAgainst.get(a)!))||
  setsFor.get(b)!-setsFor.get(a)!;
 const ordered=['a','b','c','d'].sort(compareCore);
 const groups:string[][]=[];
 for(const id of ordered){
  const prev=groups.at(-1)?.[0];
  const same=prev!==undefined&&points.get(prev)===points.get(id)&&
   (setsFor.get(prev)!-setsAgainst.get(prev)!)===(setsFor.get(id)!-setsAgainst.get(id)!)&&setsFor.get(prev)===setsFor.get(id);
  if(same)groups.at(-1)!.push(id);else groups.push([id]);
 }
 const assigned:Array<{id:string;rank:number}>=[];let nextRank=1;
 for(const group of groups){
  let ids=group;
  if(group.length===2){
   if(headToHead.get(group[0])===group[1])ids=[group[0],group[1]];
   else if(headToHead.get(group[1])===group[0])ids=[group[1],group[0]];
  }
  if(group.length===2&&headToHead.get(ids[0])===ids[1]){
   assigned.push({id:ids[0],rank:nextRank},{id:ids[1],rank:nextRank+1});nextRank+=2;
  }else{for(const id of ids)assigned.push({id,rank:nextRank});nextRank+=ids.length;}
 }
 return [1,2].map(rank=>{const at=assigned.filter(x=>x.rank===rank);return at.length===1?at[0].id:undefined;});
}
Deno.test('cutoff above three pending games is safe for every 0-2 settled fixture state',()=>{
 let checkedStates=0;
 for(let settledCount=0;settledCount<=2;settledCount++){
  const choose=(from:number,chosen:number[])=>{
   if(chosen.length<settledCount){for(let i=from;i<restrictedPairs.length;i++)choose(i+1,[...chosen,i]);return;}
   const starting=Array<RestrictedOutcome|null>(6).fill(null);
   const visitStarting=(at:number)=>{
    if(at<chosen.length){for(const outcome of [0,1,2] as RestrictedOutcome[]){starting[chosen[at]]=outcome;visitStarting(at+1);}starting[chosen[at]]=null;return;}
    checkedStates++;
    const rows=restrictedRows(starting);
    assert(rows.filter(r=>r.result_status==='pending').length>3);
    assert(fixedSeries4TopTwo(rows,'A').size===0);
    const pending=rows.map((r,i)=>r.result_status==='pending'?i:-1).filter(i=>i>=0);
    const seen=[new Set<string>(),new Set<string>()];
    const finish=(at:number)=>{
     if(at===pending.length){
      const ranks=restrictedUniqueTopTwo(rows.map(r=>r.result_status==='double_no_show'?2:r.score_a===5?0:r.score_b===5?1:null) as RestrictedOutcome[]);
      for(let rank=0;rank<2;rank++)seen[rank].add(ranks[rank]??'<shared rank>');
      return;
     }
     const index=pending[at];
     for(const outcome of [0,1,2] as RestrictedOutcome[]){
      const [a,b]=restrictedPairs[index];
      rows[index]=outcome===2
       ?{group_name:'A',player_a_plato_id:a,player_b_plato_id:b,result_status:'double_no_show',score_a:null,score_b:null} as Series4GroupScoreRow
       :fixture(a,b,outcome===0?5:0,outcome===1?5:0);
      finish(at+1);
     }
    };
    finish(0);
    assert(seen.every(values=>values.size>1));
   };
   visitStarting(0);
  };
  choose(0,[]);
 }
 assert(checkedStates===154);
});
Deno.test('double no-show and an unresolved equal top pair never invent a second-place slot',()=>{
 const rows:Series4GroupScoreRow[]=[fixture('a','b',null,null),fixture('a','c',5,0),fixture('a','d',5,0),fixture('b','c',5,0),fixture('b','d',5,0),
  {group_name:'A',player_a_plato_id:'c',player_b_plato_id:'d',result_status:'double_no_show',score_a:null,score_b:null}];
 const tied=fixedSeries4TopTwo(rows,'A');
 assert(tied.size===0);
 const noShow:Series4GroupScoreRow[]=rows.map(r=>({...r}));
 noShow[0]={...noShow[0],result_status:'double_no_show',score_a:null,score_b:null};
 const afterNoShow=fixedSeries4TopTwo(noShow,'A');
 assert(!afterNoShow.has(1)&&!afterNoShow.has(2));
});
