export type TieBreaker = 'score_difference' | 'score_for' | 'head_to_head';

export type ScoreRule = {
  min: number;
  max: number;
  winner_min: number;
  loser_max: number;
  allow_draw: boolean;
  winner_method: 'score' | 'tiebreak';
  forfeit_score?: readonly [number, number];
  no_show: 'forfeit' | 'double_no_show' | 'manual_review';
};

export type TeamRules = {
  size: number;
  mode: 'shared' | 'member_matrix';
  aggregation?: 'total_score' | 'wins';
  member_score_max?: number;
  member_forfeit_score?: readonly [number,number];
  roster_changes: 'locked' | 'replace_member_before_lock';
};

export type TournamentRulesV1 = {
  schema_version: 1;
  rules_revision: number;
  game_code: string;
  format: 'knockout_only' | 'groups_knockout';
  capacity_unit: 'players' | 'teams';
  seeding: 'random' | 'ranked';
  team?: TeamRules;
  knockout: {
    third_place: boolean;
    allow_bye: boolean;
    score: ScoreRule;
    stage_scores: Partial<Record<'preliminary' | 'round' | 'final' | 'third_place', ScoreRule>>;
  };
  group?: {
    score: ScoreRule;
    /** Owner-approved, evidence-backed single-side football absence; other review paths remain unchanged. */
    direct_forfeit?: boolean;
    early_qualification?: 'points_bound' | 'series4_exact';
    unresolved_tie: 'hold' | 'playoff' | 'owner_review';
    size: number;
    legs: 1 | 2;
    qualifiers: number;
    points: { win: number; draw: number; loss: number };
    tie_breakers: readonly TieBreaker[];
  };
};

export type OfficialSeriesRef = {
  seriesId: string;
  leagueCode: string;
  seriesNumber: number;
};

export function readTournamentRules(value: unknown): TournamentRulesV1 | undefined {
  const rules = value as TournamentRulesV1 | undefined;
  const integer = (n: unknown, min: number, max: number) =>
    typeof n === 'number' && Number.isSafeInteger(n) && n >= min && n <= max;
  const validScore = (score: ScoreRule | undefined) => Boolean(score
    && integer(score.min, 0, 999) && integer(score.max, score.min, 999)
    && integer(score.winner_min, score.min, score.max)
    && integer(score.loser_max, score.min, score.max)
    && typeof score.allow_draw === 'boolean'
    && ['score', 'tiebreak'].includes(score.winner_method)
    && ['forfeit', 'double_no_show', 'manual_review'].includes(score.no_show)
    && (score.forfeit_score === undefined || (Array.isArray(score.forfeit_score)
      && score.forfeit_score.length === 2
      && integer(score.forfeit_score[0], score.winner_min, score.max)
      && integer(score.forfeit_score[1], score.min, score.loser_max)
      && score.forfeit_score[0] > score.forfeit_score[1])));
  const overrides = rules?.knockout?.stage_scores;
  if (!rules || rules.schema_version !== 1 || !integer(rules.rules_revision, 1, 2147483647)
      || typeof rules.game_code !== 'string' || !/^[a-z][a-z0-9_]{0,31}$/.test(rules.game_code)
      || !['players', 'teams'].includes(rules.capacity_unit)
      || !['random', 'ranked'].includes(rules.seeding)
      || typeof rules.knockout?.third_place !== 'boolean'
      || typeof rules.knockout?.allow_bye !== 'boolean'
      || !validScore(rules.knockout?.score)
      || !overrides || typeof overrides !== 'object' || Array.isArray(overrides)
      || Object.entries(overrides).some(([stage, score]) =>
        !['preliminary', 'round', 'final', 'third_place'].includes(stage) || !validScore(score))) return undefined;
  const team=rules.team;
  if (team !== undefined && (rules.capacity_unit !== 'teams' || !team || !integer(team.size,2,12)
      || !['shared','member_matrix'].includes(team.mode) || !['locked','replace_member_before_lock'].includes(team.roster_changes)
      || (team.mode==='member_matrix' && (!['total_score','wins'].includes(team.aggregation ?? '')
        || !integer(team.member_score_max,1,99)
        || (team.member_forfeit_score !== undefined && (!Array.isArray(team.member_forfeit_score)
          || team.member_forfeit_score.length!==2
          || !integer(team.member_forfeit_score[0],1,team.member_score_max ?? 0)
          || !integer(team.member_forfeit_score[1],0,team.member_forfeit_score[0]-1)))))
      || (team.mode==='shared' && (team.aggregation!==undefined || team.member_score_max!==undefined || team.member_forfeit_score!==undefined)))) return undefined;
  if (rules.format === 'knockout_only') return rules.group === undefined ? rules : undefined;
  const group = rules.group;
  if (rules.format !== 'groups_knockout' || !group || !validScore(group.score)
      || (group.early_qualification !== undefined && !['points_bound', 'series4_exact'].includes(group.early_qualification))
      || !['hold', 'playoff', 'owner_review'].includes(group.unresolved_tie) || !integer(group.size, 2, 64)
      || ![1, 2].includes(group.legs) || !integer(group.qualifiers, 1, group.size - 1)
      || !integer(group.points?.win, 0, 100) || !integer(group.points?.draw, 0, 100) || !integer(group.points?.loss, 0, 100)
      || !Array.isArray(group.tie_breakers)
      || group.tie_breakers.some(key => !['score_difference', 'score_for', 'head_to_head'].includes(key))
      || new Set(group.tie_breakers).size !== group.tie_breakers.length) return undefined;
  if (group.direct_forfeit !== undefined && (typeof group.direct_forfeit !== 'boolean' ||
      (group.direct_forfeit && (rules.game_code !== 'football' || group.score.no_show !== 'manual_review' ||
        group.score.winner_method !== 'score' || group.score.forfeit_score?.[0] !== group.score.winner_min ||
        group.score.forfeit_score?.[1] !== 0)))) return undefined;
  if (group.early_qualification === 'series4_exact' && (
    group.size !== 4 || group.legs !== 1 || group.qualifiers !== 2 ||
    group.points.win !== 3 || group.points.draw !== 0 || group.points.loss !== 0 ||
    group.score.min !== 0 || group.score.max !== 7 || group.score.winner_min !== 5 || group.score.loser_max !== 4 ||
    group.score.allow_draw || group.score.winner_method !== 'score' ||
    (group.score.no_show !== 'double_no_show' && group.score.no_show !== 'manual_review') ||
    (group.score.no_show === 'manual_review' && !group.score.forfeit_score) ||
    group.tie_breakers.join(',') !== 'score_difference,score_for,head_to_head'
  )) return undefined;
  return rules;
}
