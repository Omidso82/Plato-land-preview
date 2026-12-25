import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {footballGroupLabel,stageLabel} from '../src/publishedTournament.ts';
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
