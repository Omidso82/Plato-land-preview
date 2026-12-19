import { tournamentRulePreset, withDominoScoreTarget } from '../src/tournamentRulePresets.ts';
import { readTournamentRules } from '../src/tournamentRules.ts';

Deno.test('Domino is an independent editable game with generic grouped and knockout formats', () => {
  const base=tournamentRulePreset('domino')!;
  const rules=withDominoScoreTarget(base,100)!;
  if(!readTournamentRules(rules)||rules.game_code!=='domino'||rules.group?.score.winner_min!==100||rules.knockout.score.loser_max!==99||rules.knockout.score.max!==999)throw Error('Incorrect Domino points');
  const {group,...rest}=rules;
  const knockout=readTournamentRules({...rest,format:'knockout_only',capacity_unit:'players'});
  if(!knockout||withDominoScoreTarget(knockout,3)?.knockout.score.winner_min!==3)throw Error('Incorrect Domino knockout target');
  if(!readTournamentRules({...knockout,format:'groups_knockout',group:rules.group}))throw Error('Format conversion failed');
  const team=readTournamentRules({...rules,capacity_unit:'teams',team:{size:2,mode:'shared',roster_changes:'locked'}});
  if(!team||withDominoScoreTarget(team,5)?.team?.size!==2)throw Error('Team rules changed');
});
Deno.test('Domino cannot assign invalid targets or change any other game',()=>{
  const base=tournamentRulePreset('domino')!;
  for(const n of [0,-1,1.5,1000,NaN,Infinity])if(withDominoScoreTarget(base,n))throw Error('Invalid target accepted');
  for(const n of [1,999])if(!readTournamentRules(withDominoScoreTarget(base,n)))throw Error('Valid boundary rejected');
  for(const code of ['football','mench','monster','backgammon']){
    const prior=tournamentRulePreset(code)!;
    if(withDominoScoreTarget(prior,10))throw Error('Unrelated game can be changed');
    if(!readTournamentRules(prior))throw Error('Existing game invalid');
  }
  if(tournamentRulePreset('unknown'))throw Error('Unknown game accepted');
});
