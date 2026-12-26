import test from 'node:test';
import assert from 'node:assert/strict';
import {genericTournamentRulePreset,withGenericScoreTargets,tournamentRulePreset} from '../src/tournamentRulePresets.ts';
import {readTournamentRules} from '../src/tournamentRules.ts';
test('new games can define independent score rules',()=>{
 for(const game of ['carrom','basketball','new_game']) {
  const rules=genericTournamentRulePreset(game,3,5);
  assert.equal(readTournamentRules(rules)?.game_code,game);
  assert.equal(rules.knockout.score.winner_min,3);
  assert.equal(rules.knockout.score.max,5);
  const changed=withGenericScoreTargets(rules,1,1);
  assert.equal(readTournamentRules(changed)?.group?.score.max,1);
 }
});
test('invalid generic rules are rejected; existing games unchanged',()=>{
 for(const game of ['backgammon','football','mench','monster','domino']){
  assert.ok(tournamentRulePreset(game));assert.equal(genericTournamentRulePreset(game,1,1),undefined);
 }
 for(const [target,max] of [[0,1],[2,1],[1.5,5],[1,1000]])assert.equal(genericTournamentRulePreset('carrom',target,max),undefined);
 assert.equal(genericTournamentRulePreset('invalid-game',1,1),undefined);
});
test('knockout-only format stays knockout-only when changing target',()=>{
 const {group,...rules}=genericTournamentRulePreset('carrom',1,1);
 const next=withGenericScoreTargets({...rules,format:'knockout_only'},3,3);
 assert.ok(readTournamentRules(next));assert.equal(next.group,undefined);
});
