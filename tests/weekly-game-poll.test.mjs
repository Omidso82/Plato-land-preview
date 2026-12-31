import test from 'node:test';
import assert from 'node:assert/strict';
import { browserVoteToken, normalizePoll, votePercent, WEEKLY_POLL_ID, NEXT_WEEKLY_POLL_ID, pollDeadlineLabel } from '../src/weeklyGamePollModel.mjs';
const a='12345678-4321-4123-8123-123456789abc';
const b='87654321-1234-4234-9123-123456789abc';
const data = {id:WEEKLY_POLL_ID,is_open:true,closes_at:'2026-12-26T08:30:00Z',total_votes:3,own_option:null,winner_id:null,
  options:[{id:'carrom',label:'کاروم',votes:2},{id:'mine',label:'مین',votes:1},{id:'basketball',label:'بسکتبال',votes:0},{id:'gin',label:'جین',votes:0}]};
test('one persistent browser token, no account needed',()=>{
  const map=new Map();const storage={getItem:k=>map.get(k),setItem:(k,v)=>map.set(k,v)};
  assert.equal(browserVoteToken(storage,()=>a),a);assert.equal(browserVoteToken(storage,()=>b),a);
});
test('storage denial and invalid token do not enable voting',()=>{
  assert.equal(browserVoteToken({getItem(){throw Error()}},()=>a),null);
  assert.equal(browserVoteToken({getItem:()=>null,setItem(){}},()=>a),null);
  assert.equal(browserVoteToken({getItem:()=>null,setItem(){}},()=> 'bad'),null);
});
test('live count no winner before deadline; closed unique winner',()=>{
  assert.equal(normalizePoll({...data,winner_id:'carrom'}).winner_id,null);
  assert.equal(normalizePoll({...data,is_open:false,winner_id:'carrom'}).winner_id,'carrom');
  assert.equal(normalizePoll({...data,is_open:false,winner_id:'mine'}).winner_id,null);
});
test('zero, tie, inconsistent totals, duplicate choices and foreign poll',()=>{
  const zero={...data,total_votes:0,is_open:false,winner_id:'carrom',options:data.options.map(o=>({...o,votes:0}))};
  assert.equal(normalizePoll(zero).winner_id,null);
  const tie={...data,total_votes:2,is_open:false,winner_id:'carrom',options:data.options.map(o=>({...o,votes:['carrom','mine'].includes(o.id)?1:0}))};
  assert.equal(normalizePoll(tie).winner_id,null);
  assert.equal(normalizePoll({...data,total_votes:4}),null);
  assert.equal(normalizePoll({...data,options:[data.options[0],...data.options.slice(0,3)]}),null);
  assert.equal(normalizePoll({...data,id:'bad'}),null);
});
test('percentage uses valid totals',()=>{assert.equal(votePercent(2,3),67);assert.equal(votePercent(0,0),0);});

test('new five-option poll accepts exact ids, isolates invalid and duplicate options, and validates totals',()=>{
 const choices=[['mench','منچ'],['dice','دایس'],['plox','پلاکس'],['basketball','بسکتبال'],['bowling','بولینگ']].map(([id,label],i)=>({id,label,votes:i===0?2:0}));
 const next={...data,id:NEXT_WEEKLY_POLL_ID,closes_at:'2027-01-02T08:30:00Z',total_votes:2,options:choices};
 assert.equal(normalizePoll(next).options.length,5);
 assert.equal(normalizePoll({...next,is_open:false,winner_id:'mench'}).winner_id,'mench');
 const four={...next,options:choices.slice(0,4)};
 assert.equal(normalizePoll(four).options.length,4);
 assert.equal(normalizePoll({...four,own_option:'mench'}).own_option,'mench');
 assert.equal(normalizePoll({...four,own_option:'bowling'}),null);
 assert.equal(normalizePoll({...four,is_open:false,winner_id:'mench'}).winner_id,'mench');
 assert.equal(normalizePoll({...next,options:choices.slice(1)}),null);
 assert.equal(normalizePoll({...four,options:[...four.options.slice(0,3),{id:'foreign',label:'foreign',votes:0}]}),null);
 assert.equal(normalizePoll({...next,options:choices.map((o,i)=>i===4?{...o,id:'mench'}:o)}),null);
 assert.equal(normalizePoll({...next,own_option:'gin'}),null);
 assert.equal(normalizePoll({...next,total_votes:3}),null);
});
test('new deadline uses Persian calendar and Tehran time',()=>{
 const label=pollDeadlineLabel('2027-01-02T08:30:00Z');
 assert.match(label,/شنبه ۱۲ دی/);assert.match(label,/۱۲:۰۰/);
});
