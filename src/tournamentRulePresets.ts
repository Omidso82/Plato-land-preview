import type { ScoreRule, TournamentRulesV1 } from './tournamentRules.ts';

const decisive = (target: number): ScoreRule => ({
  min:0, max:target, winner_min:target, loser_max:target-1, allow_draw:false,
  winner_method:'score', no_show:'manual_review',
});

export function tournamentRulePreset(game: string): TournamentRulesV1 | undefined {
  const base = { schema_version:1, rules_revision:1, game_code:game,
    capacity_unit:'players', seeding:'random' } as const;
  if (game==='monster') {
    return {...base,format:'knockout_only',knockout:{third_place:false,allow_bye:true,
      score:decisive(1),stage_scores:{}}};
  }
  if (game==='mench') {
    return {...base,format:'knockout_only',knockout:{third_place:true,allow_bye:true,
      score:decisive(2),stage_scores:{final:decisive(4),third_place:decisive(4)}}};
  }
  if (game==='domino') {
    const score = dominoScore(1);
    return {...base,format:'groups_knockout',knockout:{third_place:false,allow_bye:true,score,stage_scores:{}},
      group:{score,unresolved_tie:'owner_review',size:4,legs:1,qualifiers:2,
        points:{win:3,draw:0,loss:0},tie_breakers:['score_difference','score_for','head_to_head']}};
  }
  if (game!=='backgammon' && game!=='football') return undefined;
  const football = game==='football';
  const score:ScoreRule = football
    ? {...decisive(1),max:999,loser_max:998}
    : {...decisive(5),max:7,no_show:'forfeit',forfeit_score:[5,0]};
  return {...base,format:'groups_knockout',
    knockout:{third_place:true,allow_bye:true,score,stage_scores:{}},
    group:{score:{...score,allow_draw:football},unresolved_tie:football?'hold':'owner_review',
      size:4,legs:1,qualifiers:2,points:{win:3,draw:football?1:0,loss:0},
      tie_breakers:['score_difference','score_for','head_to_head']}};
}

/** Owner-approved football goal-target rules. Keep the legacy generic preset unchanged. */
export function withFootballGoalTargets(rules:TournamentRulesV1, regular:number, final:number):TournamentRulesV1|undefined {
  if(rules.game_code!=='football'||![regular,final].every(n=>Number.isSafeInteger(n)&&n>=1&&n<=999))return undefined;
  const score=decisive(regular), last=decisive(final);
  return {...rules,knockout:{...rules.knockout,score,stage_scores:{...rules.knockout.stage_scores,preliminary:score,round:score,final:last,third_place:last}},
    ...(rules.group?{group:{...rules.group,direct_forfeit:true,score:{...score,allow_draw:rules.group.score.allow_draw,forfeit_score:[regular,0] as const}}}:{})};
}

export function footballTournamentRulePreset(regular=3,final=5):TournamentRulesV1|undefined {
  const base=tournamentRulePreset('football');
  return base?withFootballGoalTargets(base,regular,final):undefined;
}

/** Domino match threshold is set by the owner at event definition; overshoot is legal for point-based games. */
const dominoScore = (target:number):ScoreRule => ({...decisive(target),max:999});
export function withDominoScoreTarget(rules:TournamentRulesV1,target:number):TournamentRulesV1|undefined {
  if(rules.game_code!=='domino'||!Number.isSafeInteger(target)||target<1||target>999)return undefined;
  const score=dominoScore(target);
  return {...rules,knockout:{...rules.knockout,score,stage_scores:Object.fromEntries(Object.keys(rules.knockout.stage_scores).map(stage=>[stage,score]))},
    ...(rules.group?{group:{...rules.group,score}}:{})};
}

/** Explicit owner prize decision, never infer placement from free-form prize text. */
export function withThirdPlacePrize(rules:TournamentRulesV1,choice:string):TournamentRulesV1|undefined {
  if(choice!=='none'&&choice!=='awarded')return undefined;
  return {...rules,knockout:{...rules.knockout,third_place:choice==='awarded'}};
}

/** New catalog games require the owner to enter an explicit winning target and score ceiling. */
export function genericTournamentRulePreset(game:string,target:number,max:number):TournamentRulesV1|undefined {
  if(tournamentRulePreset(game)||!(/^[a-z][a-z0-9_]{0,31}$/).test(game)||
    ![target,max].every(n=>Number.isSafeInteger(n)&&n>=1&&n<=999)||max<target)return undefined;
  const score:ScoreRule={...decisive(target),max};
  return {schema_version:1,rules_revision:1,game_code:game,format:'groups_knockout',
    capacity_unit:'players',seeding:'random',
    knockout:{third_place:false,allow_bye:true,score,stage_scores:{}},
    group:{score,unresolved_tie:'owner_review',size:4,legs:1,qualifiers:2,
      points:{win:3,draw:0,loss:0},tie_breakers:['score_difference','score_for','head_to_head']}};
}
export function withGenericScoreTargets(rules:TournamentRulesV1,target:number,max:number):TournamentRulesV1|undefined {
  const preset=genericTournamentRulePreset(rules.game_code,target,max);
  if(!preset)return undefined;
  const score=preset.knockout.score;
  return {...rules,knockout:{...rules.knockout,score,stage_scores:{}},
    ...(rules.group?{group:{...rules.group,score:{...score,allow_draw:rules.group.score.allow_draw}}}:{})};
}
