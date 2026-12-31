import test from 'node:test';
import assert from 'node:assert/strict';
import {groupMatches,matchGroup,memberTotals,yesterday} from '../src/challengeMatchGroups.ts';
const row=(id,state,day='2026-12-31',winner=null,points=0,attempt=1)=>({id,state,day,winner,points,attempt});
test('all canonical states grouped exactly once, including exceptions',()=>{
 const rows=['reserved','started','submitted','disputed','settled','expired','void','rerolled','future'].map((state,i)=>row(String(i),state));
 const g=groupMatches(rows,'2026-12-31','all');
 assert.deepEqual(Object.values(g).map(r=>r.length),[1,4,1,1,2]);
 assert.equal(new Set(Object.values(g).flat().map(x=>x.id)).size,rows.length);
 assert.equal(matchGroup('disputed'),'active');
});
test('current server match supersedes stale duplicate and moves after settlement',()=>{
 const old=row('x','reserved'),current=row('x','settled','2026-12-31','member',5);
 const g=groupMatches([old],old.day,'all',current);
 assert.equal(g.coordination.length,0);assert.deepEqual(g.settled,[current]);
});
test('Iran server day filter includes prior-day grace rather than viewer timezone',()=>{
 const rows=[row('a','reserved','2026-12-30'),row('b','started'),row('c','expired','2026-12-29')];
 assert.equal(groupMatches(rows,'2026-12-31','yesterday').coordination[0].id,'a');
 assert.equal(groupMatches(rows,'2026-12-31','today').active[0].id,'b');
 assert.equal(yesterday('2027-01-01'),'2026-12-31');assert.equal(yesterday('2024-03-01'),'2024-02-29');
});
test('newest dates and attempts first; member totals exclude other winner and nonfinal outcomes',()=>{
 const rows=[row('old','settled','2026-12-29','member',5),row('loss','settled','2026-12-31','admin',5),row('new','settled','2026-12-31','member',5,2),row('notfinal','submitted','2026-12-31','member',5)];
 const g=groupMatches(rows,'2026-12-31','all');
 assert.deepEqual(g.settled.map(x=>x.id),['new','loss','old']);
 assert.deepEqual(memberTotals(rows),{wins:2,losses:1,points:10});
});
