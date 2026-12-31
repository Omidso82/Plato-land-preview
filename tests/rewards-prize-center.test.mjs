import test from 'node:test';
import assert from 'node:assert/strict';
import {groupPrizeRequests,pendingPrizeCount,collectPrizeRequests,previousPrizeMonth} from '../src/rewardsPrizeCenterModel.ts';
import {adminCards,canOpenAdminSection,adminSectionLabel} from '../src/adminCardRoutes.ts';
const req=(i,status)=>({request_id:String(i),status,reward_name:'Test',plato_id:'TEST',points:100,created_at:'2026-12-31'});
test('new, approved, delivered, rejected, cancelled and unknown statuses stay distinct',()=>{const r=['pending','approved','delivered','rejected','cancelled','future'].map((s,i)=>req(i,s));const g=groupPrizeRequests(r);assert.deepEqual(Object.values(g).map(x=>x.length),[1,1,1,1,1,1]);assert.equal(pendingPrizeCount(r,[{delivered:false},{delivered:true}]),3)});
test('collects rows beyond first server page and de-duplicates identical IDs',async()=>{const a=Array.from({length:100},(_,i)=>req(i,'pending'));const b=[req(99,'pending'),req(100,'approved')];const r=await collectPrizeRequests(async(l,o)=>o===0?a:b);assert.equal(r.rows.length,101);assert.equal(r.complete,true)});
test('failed fetch is not represented as an empty list',async()=>{await assert.rejects(collectPrizeRequests(async()=>{throw new Error('failed')}),/failed/)});
test('stale request stops additional pages',async()=>{let calls=0;await assert.rejects(collectPrizeRequests(async()=>{calls++;return Array.from({length:100},(_,i)=>req(i,'pending'))},()=>calls>0),/cancelled/);assert.equal(calls,1)});
test('empty source is a real zero and old undelivered wheel prize still counts',async()=>{const v=await collectPrizeRequests(async()=>[]);assert.equal(v.complete,true);assert.equal(pendingPrizeCount(v.rows,[{delivered:false,earned_day:'2026-11-01'}]),1)});
test('previous month anchor crosses year correctly',()=>assert.equal(previousPrizeMonth('2027-01-21'),'2027-01-20'));
test('owner only route preserves old cards',()=>{assert.equal(adminCards.filter(x=>x.id==='prize-center').length,1);assert.equal(canOpenAdminSection('owner','prize-center'),true);assert.equal(canOpenAdminSection('manager','prize-center'),false);assert.equal(canOpenAdminSection('denied','prize-center'),false);assert.equal(adminSectionLabel('prize-center'),'مرکز مدیریت جوایز');assert.ok(adminCards.some(x=>x.id==='rewards'))});

test('credited wheel prize is not pending or physically delivered',()=>assert.equal(pendingPrizeCount([],[{delivered:false,credited:true},{delivered:true},{delivered:false}]),1));
