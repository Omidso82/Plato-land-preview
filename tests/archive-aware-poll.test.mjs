import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createArchiveAwarePoll} from '../src/archiveAwarePoll.js';
function setup(values){
 let visible=true,reads=0,seq=0;const timers=new Map(),data=[],errors=[];
 const p=createArchiveAwarePoll({read:async()=>{reads++;const v=values.shift();if(v instanceof Error)throw v;return await v},onData:v=>data.push(v),onError:e=>errors.push(e),isVisible:()=>visible,schedule:(f,n)=>{const id=++seq;timers.set(id,{f,n});return id},clear:id=>timers.delete(id)});
 return {p,timers,data,errors,reads:()=>reads,visible:v=>visible=v,fire:async()=>{let [id,{f}]=timers.entries().next().value;timers.delete(id);f();await new Promise(r=>setImmediate(r))}};
}
test('archived stops polling and foreground refreshes once',async()=>{const f=setup([{archived:true},{archived:true}]);await f.p.start();assert.equal(f.reads(),1);assert.equal(f.timers.size,0);f.visible(false);f.p.visibilityChanged();f.visible(true);await f.p.visibilityChanged();assert.equal(f.reads(),2);assert.equal(f.timers.size,0)});
test('active visible retains 15 second cadence then archive stops',async()=>{const f=setup([{archived:false},{archived:true}]);await f.p.start();assert.equal([...f.timers.values()][0].n,15000);await f.fire();assert.equal(f.reads(),2);assert.equal(f.timers.size,0)});
test('hidden cancels polling and foreground restarts',async()=>{const f=setup([{archived:false},{archived:false}]);await f.p.start();f.visible(false);f.p.visibilityChanged();assert.equal(f.timers.size,0);f.visible(true);await f.p.visibilityChanged();assert.equal(f.reads(),2);assert.equal(f.timers.size,1)});
test('mount while hidden makes no read',async()=>{const f=setup([{archived:false}]);f.visible(false);await f.p.start();assert.equal(f.reads(),0);f.visible(true);await f.p.visibilityChanged();assert.equal(f.reads(),1)});
test('failed read backs off and retries',async()=>{const f=setup([new Error('synthetic'),{archived:true}]);await f.p.start();assert.equal(f.errors.length,1);assert.equal([...f.timers.values()][0].n,60000);await f.fire();assert.equal(f.timers.size,0)});
test('manual refresh after in-flight read is fresh',async()=>{let resolve;const first=new Promise(r=>resolve=r);const f=setup([first,{archived:true}]);const started=f.p.start();const manual=f.p.refresh();resolve({archived:false});await started;await manual;assert.equal(f.reads(),2);assert.equal(f.timers.size,0)});
test('dispose suppresses late response and timers',async()=>{let resolve;const f=setup([new Promise(r=>resolve=r)]);const p=f.p.start();f.p.dispose();resolve({archived:false});await p;assert.equal(f.data.length,0);assert.equal(f.timers.size,0)});
test('archive reopened on foreground resumes active polling',async()=>{const f=setup([{archived:true},{archived:false}]);await f.p.start();f.visible(false);f.p.visibilityChanged();f.visible(true);await f.p.visibilityChanged();assert.equal(f.timers.size,1)});

import {bindVisibleReadPoll} from './archiveAwarePoll.js';
function browserFixture(){
 let clock=0, seq=0, reads=0;
 const doc=new EventTarget(),win=new EventTarget(),timers=new Map(),values=[];
 doc.visibilityState='visible';
 win.setTimeout=(f,n)=>{const id=++seq;timers.set(id,{f,n});return id};
 win.clearTimeout=id=>timers.delete(id);
 const flush=()=>new Promise(r=>setImmediate(r));
 const show=async visible=>{doc.visibilityState=visible?'visible':'hidden';doc.dispatchEvent(new Event('visibilitychange'));await flush()};
 const focus=async()=>{win.dispatchEvent(new Event('focus'));await flush()};
 const attach=(intervalMs,read=async()=>++reads)=>bindVisibleReadPoll({doc,win,now:()=>clock,intervalMs,read,onData:v=>values.push(v),onError:e=>values.push(e)});
 return {doc,win,timers,values,flush,show,focus,attach,reads:()=>reads,time:v=>clock=v};
}
test('home visible timings retain both original cadences; hidden clears both',async()=>{
 const f=browserFixture();const a=f.attach(30000),b=f.attach(60000);await f.flush();
 assert.deepEqual([...f.timers.values()].map(x=>x.n).sort(),[30000,60000]);
 await f.show(false);assert.equal(f.timers.size,0);await f.focus();assert.equal(f.reads(),2);
 f.time(10000);await f.show(true);await f.focus();assert.equal(f.reads(),4);
 a();b();assert.equal(f.timers.size,0);
});
test('home mount hidden waits, foreground then focus does not duplicate',async()=>{
 const f=browserFixture();f.doc.visibilityState='hidden';const stop=f.attach(30000);await f.flush();
 assert.equal(f.reads(),0);await f.show(true);await f.focus();assert.equal(f.reads(),1);
 f.time(3000);await f.focus();assert.equal(f.reads(),2);stop();await f.show(true);await f.focus();assert.equal(f.reads(),2);
});
test('home pending request cannot overlap or publish after unmount',async()=>{
 const f=browserFixture();let resolve,calls=0;const stop=f.attach(30000,()=>{calls++;return new Promise(r=>resolve=r)});await f.flush();
 f.time(5000);await f.focus();await f.show(false);await f.show(true);
 assert.equal(calls,1);stop();resolve({rows:[]});await f.flush();assert.deepEqual(f.values,[]);assert.equal(f.timers.size,0);
});
test('home error preserves retry cadence',async()=>{
 const f=browserFixture();const stop=f.attach(30000,async()=>{throw new Error('test')});await f.flush();
 assert.equal(f.values.length,1);assert.equal([...f.timers.values()][0].n,30000);stop();
});
