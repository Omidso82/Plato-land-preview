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
