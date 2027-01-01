import test from 'node:test';
import assert from 'node:assert/strict';
import {resumeScope,readChoice,writeChoice,clearOtherAccounts,routeIdentity,readPosition,writePosition,RESUME_PREFIX} from '../src/navigationResumeState.js';
function memory(){const m=new Map();return {get length(){return m.size},key(i){return [...m.keys()][i]??null},getItem(k){return m.get(k)??null},setItem(k,v){m.set(k,v)},removeItem(k){m.delete(k)}}}
const choice=v=>['overview','matches'].includes(v);
test('all signed-in roles use account-isolated state; no checking/error scope',()=>{
 assert.equal(resumeScope('signed-in','owner-1'),'account-owner-1');
 assert.equal(resumeScope('signed-in','admin-1'),'account-admin-1');
 assert.equal(resumeScope('signed-in','member-1'),'account-member-1');
 assert.equal(resumeScope('checking','member-1'),null);
 assert.equal(resumeScope('error','admin-1'),null);
 assert.equal(resumeScope('signed-out',null),'guest');
});
test('validated navigation choices restore only for the same account',()=>{
 const s=memory();writeChoice(s,'account-a','section','matches',choice);
 assert.equal(readChoice(s,'account-a','section','overview',choice),'matches');
 assert.equal(readChoice(s,'account-b','section','overview',choice),'overview');
 writeChoice(s,'account-a','section','owner-secret',choice);
 assert.equal(readChoice(s,'account-a','section','overview',choice),'matches');
});
test('explicit logout and account switching purge previous account navigation records',()=>{
 const s=memory();writeChoice(s,'account-a','section','matches',choice);writeChoice(s,'account-b','section','matches',choice);
 clearOtherAccounts(s,'account-b');
 assert.equal(readChoice(s,'account-a','section','overview',choice),'overview');
 assert.equal(readChoice(s,'account-b','section','overview',choice),'matches');
 clearOtherAccounts(s,'guest');assert.equal(s.length,0);
});
test('storage unavailable or malformed never breaks navigation',()=>{
 const s=memory();s.setItem(RESUME_PREFIX+'account-a:view:section','{');
 assert.equal(readChoice(s,'account-a','section','overview',choice),'overview');
 const blocked={getItem(){throw Error()},setItem(){throw Error()},get length(){throw Error()}};
 assert.doesNotThrow(()=>writeChoice(blocked,'account-a','section','matches',choice));
 assert.doesNotThrow(()=>clearOtherAccounts(blocked,'guest'));
 assert.equal(readChoice(blocked,'account-a','section','overview',choice),'overview');
});
test('route identity is exact, ordered and excludes auth links and arbitrary parameters',()=>{
 const url=x=>new URL(x,'https://platoland.ir');
 assert.equal(routeIdentity(url('/account/?section=rewards&page=admin')),'/account?page=admin&section=rewards');
 assert.equal(routeIdentity(url('/#temporary-archive')),'/#temporary-archive');
 assert.equal(routeIdentity(url('/adaptive-tournament-admin?id=fixture-1&view=groups')),'/adaptive-tournament-admin?id=fixture-1&view=groups');
 assert.equal(routeIdentity(url('/account/?page=login')),null);
 assert.equal(routeIdentity(url('/account/#access_token=secret')),null);
 assert.equal(routeIdentity(url('/?code=secret')),null);
 assert.equal(routeIdentity(url('/?page=admin&page=home')),null);
 assert.equal(routeIdentity(url('/?search=private')),null);
});
test('scroll position is specific to the route and account and expires',()=>{
 const s=memory(),route='/account?page=admin&section=rewards';
 const position={route,y:640,dialogY:180,at:Date.now()};
 writePosition(s,'account-a',position);
 assert.deepEqual(readPosition(s,'account-a',route),position);
 assert.equal(readPosition(s,'account-a','/'),null);
 assert.equal(readPosition(s,'account-b',route),null);
 writePosition(s,'account-a',{...position,at:Date.now()-25*3600000});
 assert.equal(readPosition(s,'account-a',route),null);
 writePosition(s,'account-a',{...position,y:-1});
 assert.equal(readPosition(s,'account-a',route),null);
});

test('guests never leave navigation metadata in storage',()=>{
 const s=memory(),route='/';
 writeChoice(s,'guest','section','matches',choice);writePosition(s,'guest',{route,y:640,dialogY:0,at:Date.now()});
 assert.equal(s.length,0);assert.equal(readChoice(s,'guest','section','overview',choice),'overview');assert.equal(readPosition(s,'guest',route),null);
 s.setItem(RESUME_PREFIX+'guest:position','{}');clearOtherAccounts(s,'guest');assert.equal(s.length,0);
});
