import test from 'node:test';
import assert from 'node:assert/strict';
import { footballTournamentRulePreset, tournamentRulePreset } from '../src/tournamentRulePresets.ts';
import { readTournamentRules } from '../src/tournamentRules.ts';
import { createGroupStage, recordGroupResult, readGroupStage } from '../src/tournamentGroupStage.ts';

const football = footballTournamentRulePreset(3,5);
const roster = Array.from({length:4},(_,i)=>({playerId:'p'+i, publicId:'P'+i}));
function stage(rules=football) {
  let seq=0;
  return createGroupStage({tournamentId:'synthetic',rules,optedIn:true,rosterLocked:true,tournamentStatus:'published',
    hasOfficialKnockout:false,entrants:roster,existingMatches:[],random:()=>0.99,matchId:()=>String(++seq)});
}
function save(state, index, result, reason) {
  const match=state.matches[index];
  return recordGroupResult(state,{tournamentId:state.tournamentId,matchId:match.id,expectedRevision:match.revision,result,reason});
}
test('football direct no-show awards 3–0 on either side while preserving group standings',()=>{
  let state=stage();
  const original=state.matches[0];
  const played=save(state,0,{kind:'score',scores:[0,3]}).stage;
  const before=readGroupStage(played)[0].standings;
  const corrected=save(played,0,{kind:'forfeit',winner:1},'verified absence');
  assert.equal(corrected.change.previous.outcome,'score');
  assert.equal(corrected.change.revision,2);
  assert.equal(corrected.change.reason,'verified absence');
  const m=corrected.stage.matches[0];
  assert.deepEqual([m.status,m.outcome,m.winner_id,m.player_one_score,m.player_two_score,m.revision],['completed','forfeit',original.player_two_id,0,3,2]);
  assert.deepEqual(readGroupStage(corrected.stage)[0].standings,before);
  assert.deepEqual(corrected.stage.matches.slice(1),played.matches.slice(1));
  assert.throws(()=>save(corrected.stage,0,{kind:'forfeit',winner:1},'duplicate'),/Duplicate result/);
  const reverse=save(state,0,{kind:'forfeit',winner:0},'confirmed absence').stage.matches[0];
  assert.deepEqual([reverse.winner_id,reverse.player_one_score,reverse.player_two_score],[original.player_one_id,3,0]);
  assert.throws(()=>save(state,0,{kind:'forfeit',winner:1}),/Absence/);
  assert.throws(()=>save(state,0,{kind:'forfeit',winner:2},'invalid'),/Absence/);
});
test('review and double-absence flow preserved; other games are not opted in',()=>{
  const state=stage();
  assert.throws(()=>save(state,0,{kind:'double_no_show'},'both absent'),/Absence/);
  const pending=save(state,0,{kind:'review_pending'},'both absent').stage;
  const resolved=save(pending,0,{kind:'double_no_show'},'reviewed').stage.matches[0];
  assert.deepEqual([resolved.status,resolved.outcome,resolved.winner_id],['completed','double_no_show',null]);
  const legacy=stage(tournamentRulePreset('football'));
  assert.throws(()=>save(legacy,0,{kind:'forfeit',winner:1},'reason'),/Absence/);
  const nonFootball={...football,game_code:'domino'};
  assert.equal(readTournamentRules(nonFootball),undefined);
  assert.equal(readTournamentRules({...football,group:{...football.group,score:{...football.group.score,forfeit_score:undefined}}}),undefined);
  assert.deepEqual(football.knockout.score.no_show,'manual_review');
});
