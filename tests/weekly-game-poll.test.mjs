import test from 'node:test';
import assert from 'node:assert/strict';
import { browserVoteToken, normalizePoll, votePercent, WEEKLY_POLL_ID } from '../src/weeklyGamePollModel.mjs';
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
