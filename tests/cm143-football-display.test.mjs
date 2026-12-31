import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {footballGroupLabel,stageLabel,matchLabels} from '../src/publishedTournament.ts';
test('football group label is presentation-only and bounded',()=>{
  assert.deepEqual(Array.from({length:8},(_,i)=>footballGroupLabel('football','G'+(i+1))),['A','B','C','D','E','F','G','H']);
  for(const id of ['A','G9','G10','other'])assert.equal(footballGroupLabel('football',id),id);
  assert.equal(footballGroupLabel('domino','G1'),'G1');
});
test('public knockout labels correspond to actual round sizes',()=>{
  assert.equal(stageLabel('R16'),'یک‌هشتم نهایی');
  assert.equal(stageLabel('R8'),'یک‌چهارم نهایی');
  assert.equal(stageLabel('R4'),'نیمه‌نهایی');
  assert.equal(stageLabel('final'),'فینال');
});
test('publication only displays projected seeds, standings and real bracket; admin retains group ID in writes',()=>{
  const publicPage=readFileSync(new URL('../src/TournamentPublicationPage.tsx',import.meta.url),'utf8');
  const admin=readFileSync(new URL('../src/AdaptiveTournamentAdmin.tsx',import.meta.url),'utf8');
  assert.match(publicPage,/entries=\{detail\.seeding\.entries\}/);
  assert.match(publicPage,/!detail\.bracket&&!detail\.knockoutMatches\?\.length&&<KnockoutPending/);
  assert.match(publicPage,/publicBracketForDiagram\(detail\.bracket\)/);
  assert.match(publicPage,/row\.scoreDifference/);
  assert.match(admin,/footballGroupLabel\(data\.rules\.game_code,group\.groupId\)/);
  assert.match(admin,/kind:'playoff',groupId:group\.groupId/);
  assert.match(admin,/kind:'tie',groupId:group\.groupId/);
});

test('resolved rank label replaces placeholder without changing the rank-plan slot',()=>{
  const rankSlot={kind:'group_rank',groupId:'A',rank:1};
  const match={slots:[rankSlot,{kind:'group_rank',groupId:'B',rank:2}]};
  assert.deepEqual(matchLabels(match),['رتبهٔ 1 گروه A','رتبهٔ 2 گروه B']);
  const entrant={publicId:'SYN1',displayName:'Test Winner',platoId:'SYN-ID'};
  assert.deepEqual(matchLabels({...match,slots:[{...rankSlot,entrant},match.slots[1]]}),['Test Winner','رتبهٔ 2 گروه B']);
  assert.deepEqual(matchLabels(match),['رتبهٔ 1 گروه A','رتبهٔ 2 گروه B']);
});
test('dedicated football dashboard displays secured status independently of official qualification',()=>{
  const dashboard=readFileSync(new URL('../src/FootballPublicDashboard.tsx',import.meta.url),'utf8');
  assert.match(dashboard,/!detail\.groupFinalized&&group\.securedQualifiers\?\.some\(entrant=>entrant\.publicId===row\.entrant\.publicId\)/);
  assert.match(dashboard,/صعود قطعی/);
  assert.match(dashboard,/group\.qualifiers\.map/);
  assert.match(dashboard,/Identity entrant=\{a\.entrant\}/);
  assert.match(dashboard,/entrant\?\.platoId/);
});
