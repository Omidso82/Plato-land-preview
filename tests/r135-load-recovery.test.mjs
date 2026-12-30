import assert from 'node:assert/strict';
import test from 'node:test';
import {readWithDeadline,boundedReadFetch,isBoundedSupabaseRead,createBoundedSupabaseFetch,isReadRpc} from '../src/readPerformance.ts';
const base='https://synthetic.invalid';
const path=name=>base+'/rest/v1/rpc/'+name;
test('exact read allowance; writes, password recovery, profile changes and unknown RPCs bypass',()=>{
 for(const name of ['rewards_my_wallet','rewards_challenge_state','current_user_role','admin_list_site_users'])assert.equal(isBoundedSupabaseRead(path(name),'POST',base),true,name);
 for(const name of ['rewards_challenge_spin','rewards_challenge_action','rewards_challenge_results_submit','rewards_owner_approve_late_referral','rewards_request_reward','rewards_cm113_registration_queue','weekly_game_poll_vote','unknown'])assert.equal(isBoundedSupabaseRead(path(name),'POST',base),false,name);
 for(const method of ['POST','PATCH','DELETE','PUT'])assert.equal(isBoundedSupabaseRead(base+'/rest/v1/profiles',method,base),false);
 assert.equal(isBoundedSupabaseRead(base+'/auth/v1/token','POST',base),false);
 assert.equal(isBoundedSupabaseRead(base+'/auth/v1/recover','POST',base),false);
 assert.equal(isBoundedSupabaseRead(base+'/rest/v1/profiles','GET',base),true);
 assert.equal(isBoundedSupabaseRead('https://other.invalid/rest/v1/profiles','GET',base),false);
});
test('stalled transport is ended even if it ignores abort; retry is a fresh read',async()=>{
 let calls=0, signal;
 const fetcher=async(_,init)=>{calls++;signal=init.signal;return calls===1?new Promise(()=>{}):new Response('{"ok":true}',{headers:{'Content-Type':'application/json'}})};
 await assert.rejects(boundedReadFetch(fetcher,base,{method:'GET'},20),/طولانی/);assert.equal(signal.aborted,true);assert.equal(calls,1);
 const result=await boundedReadFetch(fetcher,base,{method:'GET'},100);assert.deepEqual(await result.json(),{ok:true});assert.equal(calls,2);
});
test('a response that sends headers but stalls the body also times out',async()=>{
 let signal;const fetcher=async(_,init)=>{signal=init.signal;return new Response(new ReadableStream({start(){}}))};
 await assert.rejects(boundedReadFetch(fetcher,base,{},20),/طولانی/);assert.equal(signal.aborted,true);
});
test('caller cancellation before and during fetch stops read',async()=>{
 const outer=new AbortController();let entered=0;
 const read=boundedReadFetch(async()=>{entered++;return new Promise(()=>{})},base,{signal:outer.signal},1000);
 await Promise.resolve();outer.abort();await assert.rejects(read,/لغو/);assert.equal(entered,1);
 const aborted=new AbortController();aborted.abort();
 await assert.rejects(boundedReadFetch(async()=>{entered++;return new Response('bad')},base,{signal:aborted.signal},100),/لغو/);assert.equal(entered,1);
});
test('write path is unchanged, sends exactly once and preserves its own response and signal',async()=>{
 const marker=new AbortController();const calls=[];const response=new Response('ok');const wrapped=createBoundedSupabaseFetch(base,async(i,v)=>{calls.push([i,v]);return response});
 const init={method:'POST',signal:marker.signal,body:'{}'};
 assert.equal(await wrapped(path('rewards_challenge_spin'),init),response);assert.equal(calls.length,1);assert.equal(calls[0][1],init);
});
test('late response after deadline never becomes the result',async()=>{
 let finish;const stalled=readWithDeadline(()=>new Promise(r=>finish=r),20);
 await assert.rejects(stalled,/طولانی/);finish('late');assert.equal(await readWithDeadline(()=>Promise.resolve('fresh'),100),'fresh');
});
