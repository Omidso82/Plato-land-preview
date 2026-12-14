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
