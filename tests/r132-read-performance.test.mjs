import assert from 'node:assert/strict';
import test from 'node:test';
import {startBoundedRead,needsTournamentCatalog,isFreshRead} from '../src/readPerformance.ts';
test('only routes and owner sections using the legacy catalog fetch it',()=>{
 for(const page of ['home','tournaments','register'])assert.equal(needsTournamentCatalog(page),true,page);
 for(const page of ['admin-users','profile','rewards','news','guide','about','login','signup'])assert.equal(needsTournamentCatalog(page),false,page);
 for(const section of ['overview','tournaments','requests','schedule','results','players','managers'])assert.equal(needsTournamentCatalog('admin',section),true,section);
 for(const section of ['users','telegram','content','predictions','rewards','tools','analytics'])assert.equal(needsTournamentCatalog('admin',section),false,section);
});
test('freshness expires and future timestamps cannot suppress a refresh',()=>{
 assert.equal(isFreshRead(100,20_099),true);assert.equal(isFreshRead(100,20_100),false);
 assert.equal(isFreshRead(0,100),false);assert.equal(isFreshRead(100,99),false);
});
test('a successful bounded read returns the exact result',async()=>{
 const {promise}=startBoundedRead(()=>Promise.resolve({data:[1],error:null}),100);
 assert.deepEqual(await promise,{data:[1],error:null});
});
test('a stalled request ends even if the SDK ignores abort',async()=>{
 let signal;
 const read=startBoundedRead(s=>{signal=s;return new Promise(()=>{})},15);
 await assert.rejects(read.promise,/طولانی/);assert.equal(signal.aborted,true);
});
test('navigation cancellation ends the outstanding read and aborts its fetch',async()=>{
 let signal;const read=startBoundedRead(s=>{signal=s;return new Promise(()=>{})},5000);
 await Promise.resolve();read.cancel();await assert.rejects(read.promise,/لغو/);assert.equal(signal.aborted,true);
});
test('initial or late transport rejection is handled',async()=>{
 const read=startBoundedRead(()=>Promise.reject(new Error('synthetic failure')),100);
 await assert.rejects(read.promise,/synthetic failure/);
 let reject;
 const slow=startBoundedRead(()=>new Promise((_,r)=>{reject=r}),5);
 await assert.rejects(slow.promise,/طولانی/);reject(Error('late failure'));await new Promise(r=>setTimeout(r,10));
});
