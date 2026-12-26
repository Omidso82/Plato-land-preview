import type { TeamLeg } from './teamMatch.ts';
import { calculateSeries4GroupStandings, fixedSeries4TopTwo, type Series4GroupScoreRow } from './series4GroupScoring.ts';
import { readTournamentRules, type TournamentRulesV1 } from './tournamentRules.ts';
import type { TournamentReadModel } from './tournamentReadModel.ts';

type GroupRules = NonNullable<TournamentRulesV1['group']>;
type Side = 0 | 1;
export type GroupEntrant = { playerId: string; publicId: string; displayName?: string };
export type GroupFixture = {
  id: string;
  tournament_id: string;
  groupId: string;
  round: number;
  player_one_id: string;
  player_two_id: string;
  scheduled_at: string | null;
  player_one_score: number | null;
  player_two_score: number | null;
  winner_id: string | null;
  status: 'scheduled' | 'completed';
  outcome?: 'score' | 'tiebreak' | 'forfeit' | 'double_no_show' | 'review_pending';
  revision: number;
  playoff?: boolean;
  teamLegs?: readonly TeamLeg[];
};
export type GroupResultInput =
  | { kind: 'score'; scores: readonly [number, number]; tiebreakWinner?: Side; teamLegs?: readonly TeamLeg[] }
  | { kind: 'forfeit'; winner: Side }
  | { kind: 'double_no_show' }
  | { kind: 'review_pending' };
export type GroupResultChange = {
  tournamentId: string;
  matchId: string;
  revision: number;
  previous: GroupFixture;
  reason?: string;
};
type Group = { id: string; entrants: readonly GroupEntrant[] };
export type GroupStage = {
  tournamentId: string;
  rulesRevision: number;
  rules: GroupRules;
  groups: readonly Group[];
  matches: readonly GroupFixture[];
  revision: number;
  finalized: boolean;
  tieDecisions?: readonly GroupTieDecision[];
};
export type GroupTieDecision = {
  groupId: string;
  order: readonly string[];
  reason: string;
  evidenceRef: string;
  revision: number;
  actorId: string;
};
type Standing = {
  entrant: GroupEntrant; rank: number; played: number; wins: number; losses: number;
  draws: number; points: number; scoreFor: number; scoreAgainst: number;
};

function shuffle<T>(values: readonly T[], random: () => number): T[] {
  const shuffled = [...values];
  for (let i = shuffled.length - 1; i > 0; i--) {
    const value = random();
    if (!(value >= 0 && value < 1)) throw new Error('Invalid random source');
    const j = Math.floor(value * (i + 1));
    [shuffled[i], shuffled[j]] = [shuffled[j], shuffled[i]];
  }
  return shuffled;
}

export function createGroupStage(input: {
  tournamentId: string;
  rules: unknown;
  optedIn: boolean;
  rosterLocked: boolean;
  tournamentStatus: string;
  hasOfficialKnockout: boolean;
  entrants: readonly GroupEntrant[];
  existingMatches: readonly { tournament_id: string }[];
  random?: () => number;
  matchId?: () => string;
}): GroupStage {
  const rules = readTournamentRules(input.rules);
  if (!input.optedIn || !input.rosterLocked || input.tournamentStatus !== 'published' || input.hasOfficialKnockout
      || rules?.format !== 'groups_knockout' || !rules.group
      || !input.tournamentId || input.existingMatches.some(row => row.tournament_id === input.tournamentId)) {
    throw new Error('Group stage requires an opted-in event with a locked roster and no existing matches');
  }
  const { entrants, tournamentId } = input;
  const groupRules = rules.group;
  const count = Math.ceil(entrants.length / groupRules.size);
  if (!count || Math.floor(entrants.length / count) <= groupRules.qualifiers
      || new Set(entrants.map(entry => entry.playerId)).size !== entrants.length
      || new Set(entrants.map(entry => entry.publicId)).size !== entrants.length
      || entrants.some(entry => !entry.playerId.trim() || !entry.publicId.trim())) throw new Error('Invalid group roster');
  const random = input.random ?? Math.random;
  // Ranked input is ordered by the existing seeding source. Each pot supplies one entrant per group.
  const groups = Array.from({ length: count }, (_, index) => ({ id: 'G' + (index + 1), entrants: [] as GroupEntrant[] }));
  const ordered = rules.seeding === 'random' ? shuffle(entrants, random) : entrants;
  for (let offset = 0; offset < ordered.length; offset += count) {
    const pot = ordered.slice(offset, offset + count);
    const drawn = rules.seeding === 'ranked' ? shuffle(pot, random) : pot;
    drawn.forEach((entrant, i) => groups[i].entrants.push({
      playerId: entrant.playerId, publicId: entrant.publicId, displayName: entrant.displayName,
    }));
  }
  const matches = groups.flatMap(group => scheduleGroup(tournamentId, group, groupRules.legs, input.matchId ?? (() => crypto.randomUUID())));
  if (new Set(matches.map(match => match.id)).size !== matches.length || matches.some(match => !match.id)) {
    throw new Error('Invalid match ID source');
  }
  return { tournamentId, rulesRevision: rules.rules_revision, rules: structuredClone(groupRules), groups, matches, revision: 0, finalized: false };
}

function scheduleGroup(tournamentId: string, group: Group, legs: 1 | 2, matchId: () => string): GroupFixture[] {
  const rotation: (GroupEntrant | null)[] = [...group.entrants];
  if (rotation.length % 2) rotation.push(null);
  const rounds = rotation.length - 1;
  const firstLeg: GroupFixture[] = [];
  for (let round = 1; round <= rounds; round++) {
    for (let i = 0; i < rotation.length / 2; i++) {
      const pair = [rotation[i], rotation[rotation.length - 1 - i]];
      const [a, b] = round % 2 ? pair : pair.reverse();
      if (!a || !b) continue;
      firstLeg.push({
        id: matchId(), tournament_id: tournamentId,
        groupId: group.id, round, player_one_id: a.playerId, player_two_id: b.playerId,
        scheduled_at: null, player_one_score: null, player_two_score: null, winner_id: null,
        status: 'scheduled', revision: 0,
      });
    }
    rotation.splice(1, 0, rotation.pop()!);
  }
  return legs === 1 ? firstLeg : firstLeg.concat(firstLeg.map(match => ({
    ...match, id: matchId(), round: match.round + rounds,
    player_one_id: match.player_two_id, player_two_id: match.player_one_id,
  })));
}

export function recordGroupResult(stage: GroupStage, command: {
  tournamentId: string; matchId: string; expectedRevision: number; result: GroupResultInput; reason?: string; expectedStageRevision?: number;
}): { stage: GroupStage; change: GroupResultChange } {
  const match = stage.matches.find(row => row.id === command.matchId);
  if ((stage.finalized && (command.expectedStageRevision !== stage.revision || !command.reason?.trim())) || command.tournamentId !== stage.tournamentId || !match
      || match.revision !== command.expectedRevision) throw new Error('Stale, unknown or finalized group result');
  const reason = command.reason?.trim();
  if ((match.revision || match.playoff) && !reason) throw new Error('Correction reason required');
  if (!match.playoff && (stage.tieDecisions?.some(decision => decision.groupId === match.groupId) ||
      stage.matches.some(row => row.groupId === match.groupId && row.playoff))) {
    throw new Error('Review the existing tie resolution before correcting this group');
  }
  const { result } = command;
  const rule = stage.rules.score;
  let outcome: GroupFixture['outcome'] = result.kind;
  let scores: readonly [number | null, number | null] = [null, null];
  let winner: Side | undefined;
  if (result.kind === 'score') {
    scores = result.scores;
    const [a, b] = result.scores;
    if (![a, b].every(score => Number.isInteger(score) && score >= rule.min && score <= rule.max)) {
      throw new Error('Score outside configured range');
    }
    if (a === b) {
      if (!rule.allow_draw || (result.tiebreakWinner !== undefined &&
          (rule.winner_method !== 'tiebreak' || ![0, 1].includes(result.tiebreakWinner)))) throw new Error('Invalid tie');
      winner = result.tiebreakWinner;
      if (winner !== undefined) outcome = 'tiebreak';
    } else {
      if (result.tiebreakWinner !== undefined || Math.max(a, b) < rule.winner_min || Math.min(a, b) > rule.loser_max) {
        throw new Error('Invalid winning score');
      }
      winner = a > b ? 0 : 1;
    }
  } else if (result.kind === 'review_pending') {
    if (rule.no_show !== 'manual_review' || !reason) throw new Error('Review reason required by absence policy');
  } else {
    const reviewed = rule.no_show === 'manual_review' && match.outcome === 'review_pending' && Boolean(reason);
    const directForfeit = stage.rules.direct_forfeit === true && rule.no_show === 'manual_review' &&
      result.kind === 'forfeit' && Boolean(reason) && Boolean(rule.forfeit_score);
    if ((!reviewed && !directForfeit && result.kind !== rule.no_show) || (result.kind === 'forfeit' && ![0, 1].includes(result.winner))) {
      throw new Error('Absence requires the configured decision or manual review');
    }
    if (result.kind === 'forfeit') {
      winner = result.winner;
      const awarded = rule.forfeit_score;
      if (awarded) scores = winner === 0 ? awarded : [awarded[1], awarded[0]];
    }
  }
  if (match.playoff && outcome !== 'review_pending' && winner === undefined) throw new Error('Playoff requires a decided winner');
  const winner_id = winner === undefined ? null : winner === 0 ? match.player_one_id : match.player_two_id;
  const teamLegs = result.kind === 'score' ? result.teamLegs : undefined;
  if (match.outcome === outcome && match.player_one_score === scores[0] && match.player_two_score === scores[1]
      && match.winner_id === winner_id && JSON.stringify(match.teamLegs ?? null) === JSON.stringify(teamLegs ?? null)) throw new Error('Duplicate result');
  const updated: GroupFixture = {
    ...match, player_one_score: scores[0], player_two_score: scores[1], winner_id, outcome, teamLegs,
    revision: match.revision + 1, status: outcome === 'review_pending' ? 'scheduled' : 'completed',
  };
  return {
    stage: { ...stage, revision: stage.revision + 1, finalized: false, matches: stage.matches.map(row => row === match ? updated : row) },
    change: { tournamentId: stage.tournamentId, matchId: match.id, revision: updated.revision, previous: { ...match }, reason },
  };
}

function totals(entrants: readonly GroupEntrant[], matches: readonly GroupFixture[], rules: GroupRules): Standing[] {
  const rows = new Map(entrants.map(entrant => [entrant.playerId, {
    entrant, rank: 0, played: 0, wins: 0, losses: 0, draws: 0, points: 0, scoreFor: 0, scoreAgainst: 0,
  }]));
  for (const match of matches) {
    const a = rows.get(match.player_one_id), b = rows.get(match.player_two_id);
    if (!a || !b || match.status !== 'completed') continue;
    a.played++; b.played++;
    if (match.outcome === 'double_no_show') continue;
    if (match.player_one_score !== null && match.player_two_score !== null) {
      a.scoreFor += match.player_one_score; a.scoreAgainst += match.player_two_score;
      b.scoreFor += match.player_two_score; b.scoreAgainst += match.player_one_score;
    }
    if (match.winner_id === null) {
      a.draws++; b.draws++; a.points += rules.points.draw; b.points += rules.points.draw;
    } else {
      const [winner, loser] = match.winner_id === a.entrant.playerId ? [a, b] : [b, a];
      winner.wins++; loser.losses++; winner.points += rules.points.win; loser.points += rules.points.loss;
    }
  }
  return [...rows.values()];
}

function splitBy(rows: Standing[], value: (row: Standing) => number): Standing[][] {
  const buckets = new Map<number, Standing[]>();
  for (const row of rows) {
    const key = value(row);
    const bucket = buckets.get(key) ?? [];
    bucket.push(row);
    buckets.set(key, bucket);
  }
  return [...buckets.entries()].sort(([a], [b]) => b - a).map(([, bucket]) => bucket);
}

export function readGroupStage(stage: GroupStage) {
  return stage.groups.map(group => {
    const matches = stage.matches.filter(match => match.groupId === group.id && !match.playoff);
    const series4Rows: Series4GroupScoreRow[] = matches.map(match => ({
      group_name: group.id, player_a_plato_id: match.player_one_id, player_b_plato_id: match.player_two_id,
      result_status: match.status !== 'completed' ? 'pending' : match.outcome === 'double_no_show' ? 'double_no_show' : 'completed',
      score_a: match.player_one_score, score_b: match.player_two_score,
    }));
    const pending = matches.filter(match => match.status !== 'completed');
    const rows = totals(group.entrants, matches, stage.rules);
    let tiedSets = splitBy(rows, row => row.points);
    for (const breaker of stage.rules.tie_breakers) {
      tiedSets = tiedSets.flatMap(tied => {
        if (tied.length < 2) return [tied];
        if (breaker === 'score_for') return splitBy(tied, row => row.scoreFor);
        if (breaker === 'score_difference') return splitBy(tied, row => row.scoreFor - row.scoreAgainst);
        const ids = new Set(tied.map(row => row.entrant.playerId));
        const relevant = matches.filter(match => ids.has(match.player_one_id) && ids.has(match.player_two_id));
        if (relevant.some(match => match.status !== 'completed')) return [tied];
        const headToHead = new Map(totals(tied.map(row => row.entrant), relevant, stage.rules)
          .map(row => [row.entrant.playerId, row.points]));
        return splitBy(tied, row => headToHead.get(row.entrant.playerId)!);
      });
    }
    const series4 = stage.rules.early_qualification === 'series4_exact';
    if (series4) {
      const byId = new Map(rows.map(row => [row.entrant.playerId, row]));
      const official = calculateSeries4GroupStandings(series4Rows, group.id);
      tiedSets = splitBy(official.map(row => ({ ...byId.get(row.plato_id)!, rank: row.rank })), row => -row.rank);
    }
    const unresolvedSets = pending.length ? [] : tiedSets.filter(tied => tied.length > 1);
    if (!pending.length) tiedSets = tiedSets.flatMap(tied => {
      if (tied.length < 2) return [tied];
      const ids = new Set(tied.map(row => row.entrant.playerId));
      const decision = stage.tieDecisions?.find(entry => entry.groupId === group.id &&
        entry.order.length === ids.size && entry.order.every(id => ids.has(id)));
      if (decision) return decision.order.map(id => [tied.find(row => row.entrant.playerId === id)!]);
      const playoff = stage.matches.find(match => match.playoff && match.groupId === group.id &&
        ids.size === 2 && ids.has(match.player_one_id) && ids.has(match.player_two_id));
      return playoff?.winner_id ? splitBy(tied, row => Number(row.entrant.playerId === playoff.winner_id)) : [tied];
    });
    let position = 1;
    const qualifiers: GroupEntrant[] = [];
    let unresolved = false;
    const standings = tiedSets.flatMap(tied => {
      if (position <= stage.rules.qualifiers) {
        if (position + tied.length - 1 <= stage.rules.qualifiers) qualifiers.push(...tied.map(row => row.entrant));
        if (tied.length > 1) unresolved = true;
      }
      const ranked = tied.map(row => ({ ...row, rank: position }));
      position += tied.length;
      return ranked;
    });
    const maxPoints = Math.max(0, ...Object.values(stage.rules.points));
    const maxPossible = (row: Standing) => row.points + maxPoints * pending.filter(match =>
      [match.player_one_id, match.player_two_id].includes(row.entrant.playerId)).length;
    // Strict bounds prove advancement without guessing a tiebreak or future score.
    const exact = series4 && pending.length ? new Set(fixedSeries4TopTwo(series4Rows, group.id).values()) : undefined;
    const guaranteed = exact ? standings.filter(row => exact.has(row.entrant.playerId)).map(row => row.entrant)
      : pending.length ? standings.filter(row => standings.filter(other =>
      other !== row && maxPossible(other) >= row.points).length < stage.rules.qualifiers).map(row => row.entrant) : qualifiers;
    return {
      groupId: group.id, standings, guaranteed, complete: pending.length === 0,
      unresolvedSets: unresolvedSets.map(tied => tied.map(row => row.entrant.playerId)),
      unresolvedTie: pending.length === 0 && unresolved ? stage.rules.unresolved_tie : undefined,
      officialQualifiers: stage.finalized ? qualifiers : [],
    };
  });
}

export function resolveGroupTie(stage: GroupStage, command: {
  groupId: string; expectedRevision: number; order: readonly string[]; reason: string; evidenceRef: string; actorId: string;
}): GroupStage {
  const group = readGroupStage(stage).find(row => row.groupId === command.groupId);
  if (stage.finalized || stage.rules.unresolved_tie !== 'owner_review' || stage.revision !== command.expectedRevision ||
      !command.reason.trim() || !command.evidenceRef.trim() || !command.actorId ||
      new Set(command.order).size !== command.order.length ||
      !group?.unresolvedSets.some(ids => ids.length === command.order.length && ids.every(id => command.order.includes(id))) ||
      stage.tieDecisions?.some(decision => decision.groupId === command.groupId && decision.order.some(id => command.order.includes(id)))) {
    throw new Error('Invalid owner tie decision');
  }
  const decision = { ...command, order: [...command.order], revision: stage.revision + 1 };
  return { ...stage, revision: decision.revision, tieDecisions: [...stage.tieDecisions ?? [], decision] };
}

export function scheduleGroupPlayoff(stage: GroupStage, groupId: string, playerIds: readonly [string, string], expectedRevision: number): GroupStage {
  const group = readGroupStage(stage).find(row => row.groupId === groupId);
  if (stage.finalized || stage.rules.unresolved_tie !== 'playoff' || stage.revision !== expectedRevision ||
      playerIds[0] === playerIds[1] ||
      !group?.unresolvedSets.some(ids => ids.length === 2 && ids.every(id => playerIds.includes(id))) ||
      stage.matches.some(match => match.playoff && match.groupId === groupId &&
        [match.player_one_id, match.player_two_id].some(id => playerIds.includes(id)))) throw new Error('Invalid group playoff');
  const match: GroupFixture = {
    id: crypto.randomUUID(), tournament_id: stage.tournamentId, groupId, playoff: true,
    round: Math.max(...stage.matches.filter(row => row.groupId === groupId).map(row => row.round)) + 1,
    player_one_id: playerIds[0], player_two_id: playerIds[1], scheduled_at: null,
    player_one_score: null, player_two_score: null, winner_id: null, status: 'scheduled', revision: 0,
  };
  return { ...stage, revision: stage.revision + 1, matches: [...stage.matches, match] };
}

export function finalizeGroupStage(stage: GroupStage, expectedRevision: number): GroupStage {
  if (stage.finalized || stage.revision !== expectedRevision || readGroupStage(stage).some(group => !group.complete || group.unresolvedTie)) {
    throw new Error('Group stage cannot be finalized');
  }
  return { ...stage, finalized: true, revision: stage.revision + 1 };
}

export function projectGroupStage(stage: GroupStage): TournamentReadModel {
  const entrants = new Map(stage.groups.flatMap(group => group.entrants.map(({ playerId, publicId, displayName }) =>
    [playerId, { publicId, displayName }] as const)));
  return {
    tournamentId: stage.tournamentId, rulesRevision: stage.rulesRevision, sourceRevision: stage.revision,
    matches: stage.matches.map(match => ({
      matchId: match.id, groupId: match.groupId, stage: match.playoff ? 'group_playoff' : 'group', round: match.round, status: match.status,
      scheduledAt: match.scheduled_at ?? undefined,
      slots: [
        { kind: 'entrant', entrant: entrants.get(match.player_one_id)! },
        { kind: 'entrant', entrant: entrants.get(match.player_two_id)! },
      ],
      result: match.status === 'completed' ? {
        scores: [match.player_one_score, match.player_two_score],
        winnerPublicId: entrants.get(match.winner_id ?? '')?.publicId,
        decision: match.outcome && match.outcome !== 'double_no_show' && match.outcome !== 'review_pending' ? { method: match.outcome } : undefined,
      } : undefined,
    })),
    standings: readGroupStage(stage).flatMap(group => group.standings.map(row => ({
      entrant: entrants.get(row.entrant.playerId)!, groupId: group.groupId, rank: row.rank, played: row.played, points: row.points,
    }))),
  };
}
