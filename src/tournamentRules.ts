export type TieBreaker = 'score_difference' | 'score_for' | 'head_to_head';

export type ScoreRule = {
  min: number;
  max: number;
  winner_min: number;
  loser_max: number;
  allow_draw: boolean;
  winner_method: 'score' | 'tiebreak';
  no_show: 'forfeit' | 'double_no_show' | 'manual_review';
};

export type TournamentRulesV1 = {
  schema_version: 1;
  rules_revision: number;
  game_code: string;
  format: 'knockout_only' | 'groups_knockout';
  capacity_unit: 'players' | 'teams';
  seeding: 'random' | 'ranked';
  knockout: {
    third_place: boolean;
    allow_bye: boolean;
    score: ScoreRule;
    stage_scores: Partial<Record<'preliminary' | 'round' | 'final' | 'third_place', ScoreRule>>;
  };
  group?: {
    score: ScoreRule;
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
    && ['forfeit', 'double_no_show', 'manual_review'].includes(score.no_show));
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
  if (rules.format === 'knockout_only') return rules.group === undefined ? rules : undefined;
  const group = rules.group;
  if (rules.format !== 'groups_knockout' || !group || !validScore(group.score)
      || !['hold', 'playoff', 'owner_review'].includes(group.unresolved_tie) || !integer(group.size, 2, 64)
      || ![1, 2].includes(group.legs) || !integer(group.qualifiers, 1, group.size - 1)
      || !integer(group.points?.win, 0, 100) || !integer(group.points?.draw, 0, 100) || !integer(group.points?.loss, 0, 100)
      || !Array.isArray(group.tie_breakers)
      || group.tie_breakers.some(key => !['score_difference', 'score_for', 'head_to_head'].includes(key))
      || new Set(group.tie_breakers).size !== group.tie_breakers.length) return undefined;
  return rules;
}
