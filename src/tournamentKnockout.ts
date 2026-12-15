import type { TeamLeg } from './teamMatch.ts';
import type { ScoreRule, TournamentRulesV1 } from './tournamentRules.ts';

export type KnockoutEntrant = {
  registrationId: string;
  displayName: string;
  platoId: string;
};

export type KnockoutSlot =
  | { kind: 'entrant'; entrant: KnockoutEntrant }
  | { kind: 'winner'; matchId: string }
  | { kind: 'loser'; matchId: string };

export type KnockoutMatch = {
  id: string;
  round: number;
  stage: string;
  slotOne: KnockoutSlot;
  slotTwo: KnockoutSlot;
  scoreOne: number | null;
  scoreTwo: number | null;
  winnerRegistrationId: string | null;
  recordedDecision?: KnockoutDecision;
  scheduledAt?: string;
};

export type KnockoutPlan = {
  entrantCount: number;
  mainRoundSize: number;
  preliminaryCount: number;
  byeCount: number;
  byeEntrants: KnockoutEntrant[];
  matches: KnockoutMatch[];
};

function shuffled<T>(values: readonly T[], random: () => number): T[] {
  const result = [...values];
  for (let i = result.length - 1; i > 0; i--) {
    const value = random();
    if (!Number.isFinite(value) || value < 0 || value >= 1) throw new Error('Invalid random source');
    const j = Math.floor(value * (i + 1));
    [result[i], result[j]] = [result[j], result[i]];
  }
  return result;
}

export function planKnockout(entrants: readonly KnockoutEntrant[], random: () => number = Math.random, includeThirdPlace = false, seeded = false): KnockoutPlan {
  if (entrants.length < 2) throw new Error('At least two approved entrants are required');
  const ids = entrants.map(entrant => entrant.registrationId);
  if (entrants.some(entrant => !entrant.registrationId.trim() || !entrant.displayName.trim() || !entrant.platoId.trim()) || new Set(ids).size !== ids.length) {
    throw new Error('Invalid or duplicate entrant roster');
  }

  let mainRoundSize = 1;
  while (mainRoundSize * 2 <= entrants.length) mainRoundSize *= 2;
  const preliminaryCount = entrants.length - mainRoundSize;
  const preliminaryEntrantCount = preliminaryCount * 2;
  const randomized = seeded ? [...entrants] : shuffled(entrants, random);
  const byeCount = preliminaryCount === 0 ? 0 : entrants.length - preliminaryEntrantCount;
  const preliminaryEntrants = seeded ? randomized.slice(byeCount) : randomized.slice(0, preliminaryEntrantCount);
  const byeEntrants = preliminaryCount === 0 ? [] : seeded ? randomized.slice(0,byeCount) : randomized.slice(preliminaryEntrantCount);
  const matches: KnockoutMatch[] = [];
  const mainSlots: KnockoutSlot[] = [];

  if (seeded) for (const entrant of preliminaryCount === 0 ? randomized : byeEntrants) mainSlots.push({kind:'entrant',entrant});
  for (let i = 0; i < preliminaryCount; i++) {
    const id = `PRE-${i + 1}`;
    matches.push({
      id,
      round: 0,
      stage: 'preliminary',
      slotOne: { kind: 'entrant', entrant: preliminaryEntrants[seeded ? i : i * 2] },
      slotTwo: { kind: 'entrant', entrant: preliminaryEntrants[seeded ? preliminaryEntrantCount - 1 - i : i * 2 + 1] },
      scoreOne: null,
      scoreTwo: null,
      winnerRegistrationId: null,
    });
    mainSlots.push({ kind: 'winner', matchId: id });
  }
  if (!seeded) for (const entrant of preliminaryCount === 0 ? randomized : byeEntrants) mainSlots.push({ kind: 'entrant', entrant });

  let seeds = [1,2];
  while (seeds.length < mainRoundSize) {
    const nextSize=seeds.length*2;
    seeds=seeds.flatMap(seed=>[seed,nextSize+1-seed]);
  }
  let nextSlots = seeded ? seeds.map(seed=>mainSlots[seed-1]) : shuffled(mainSlots, random);
  let round = 1;
  while (nextSlots.length > 1) {
    const stage = nextSlots.length === 2 ? 'final' : `R${nextSlots.length}`;
    const winners: KnockoutSlot[] = [];
    for (let i = 0; i < nextSlots.length; i += 2) {
      const id = `${stage.toUpperCase()}-${i / 2 + 1}`;
      matches.push({
        id,
        round,
        stage,
        slotOne: nextSlots[i],
        slotTwo: nextSlots[i + 1],
        scoreOne: null,
        scoreTwo: null,
        winnerRegistrationId: null,
      });
      winners.push({ kind: 'winner', matchId: id });
    }
    nextSlots = winners;
    round += 1;
  }

  if (includeThirdPlace) {
    const semifinals = matches.filter(match => match.stage === 'R4');
    if (semifinals.length === 2) matches.push({
      id: 'THIRD-PLACE', round: Math.max(...matches.map(match => match.round)), stage: 'third_place',
      slotOne: { kind: 'loser', matchId: semifinals[0].id },
      slotTwo: { kind: 'loser', matchId: semifinals[1].id },
      scoreOne: null, scoreTwo: null, winnerRegistrationId: null,
    });
  }
  return { entrantCount: entrants.length, mainRoundSize, preliminaryCount, byeCount: byeEntrants.length, byeEntrants, matches };
}

export function resolveKnockoutSlot(slot: KnockoutSlot, matches: readonly KnockoutMatch[]): KnockoutEntrant | null {
  if (slot.kind === 'entrant') return slot.entrant;
  const source = matches.find(match => match.id === slot.matchId);
  if (!source?.winnerRegistrationId) return null;
  const entrants = [source.slotOne, source.slotTwo].map(sourceSlot => resolveKnockoutSlot(sourceSlot, matches));
  return entrants.find(entrant => slot.kind === 'winner'
    ? entrant?.registrationId === source.winnerRegistrationId
    : !!entrant && entrant.registrationId !== source.winnerRegistrationId) || null;
}

export function knockoutRankings(plan: KnockoutPlan): Array<{ placement: number; entrants: KnockoutEntrant[] }> {
  const matches = plan.matches;
  const resolved = (match: KnockoutMatch) => [resolveKnockoutSlot(match.slotOne, matches), resolveKnockoutSlot(match.slotTwo, matches)] as const;
  const final = matches.find(match => match.stage === 'final');
  if (!final?.winnerRegistrationId) return [];
  const finalists = resolved(final);
  const champion = finalists.find(entrant => entrant?.registrationId === final.winnerRegistrationId) || null;
  const runnerUp = finalists.find(entrant => entrant && entrant.registrationId !== final.winnerRegistrationId) || null;
  const rankings: Array<{ placement: number; entrants: KnockoutEntrant[] }> = [];
  if (champion) rankings.push({ placement: 1, entrants: [champion] });
  if (runnerUp) rankings.push({ placement: 2, entrants: [runnerUp] });

  const thirdPlace = matches.find(match => match.stage === 'third_place');
  let placement = 3;
  if (thirdPlace?.winnerRegistrationId) {
    const [one, two] = resolved(thirdPlace);
    const winner = [one, two].find(entrant => entrant?.registrationId === thirdPlace.winnerRegistrationId) || null;
    const loser = [one, two].find(entrant => entrant && entrant.registrationId !== thirdPlace.winnerRegistrationId) || null;
    if (winner) rankings.push({ placement: 3, entrants: [winner] });
    if (loser) rankings.push({ placement: 4, entrants: [loser] });
    placement = 5;
  }

  const eliminationStages = [...new Set(matches.filter(match => match.winnerRegistrationId).map(match => match.stage))]
    .filter(stage => stage !== 'final' && stage !== 'third_place' && !(stage === 'R4' && thirdPlace))
    .sort((a, b) => {
      const size = (stage: string) => stage === 'preliminary' ? Number.POSITIVE_INFINITY : Number(stage.slice(1));
      return size(a) - size(b);
    });
  for (const stage of eliminationStages) {
    const losers: KnockoutEntrant[] = [];
    for (const match of matches.filter(item => item.stage === stage && item.winnerRegistrationId)) {
      const [one, two] = resolved(match);
      const loser = [one, two].find(entrant => entrant && entrant.registrationId !== match.winnerRegistrationId);
      if (loser) losers.push(loser);
    }
    if (losers.length) {
      rankings.push({ placement, entrants: losers });
      placement += losers.length;
    }
  }
  return rankings;
}

export type KnockoutDecision =
  | { kind: 'score'; scores: readonly [number, number]; tiebreak?: readonly [number, number]; teamLegs?: readonly TeamLeg[] }
  | { kind: 'forfeit'; winner: 0 | 1 }
  | { kind: 'double_no_show' | 'review_pending' };

export function knockoutScoreRule(rules: TournamentRulesV1, stage: string): ScoreRule {
  const key = stage === 'preliminary' || stage === 'final' || stage === 'third_place' ? stage : 'round';
  return rules.knockout.stage_scores[key] ?? rules.knockout.score;
}

/** Applies a versioned-rules result to the same graph that drives the existing bracket display. */
export function applyKnockoutDecision(plan: KnockoutPlan, matchId: string, rules: TournamentRulesV1,
  decision: KnockoutDecision, reason?: string): KnockoutPlan {
  const match = plan.matches.find(row => row.id === matchId);
  if (!match) throw new Error('Unknown knockout match');
  const participants = [resolveKnockoutSlot(match.slotOne, plan.matches), resolveKnockoutSlot(match.slotTwo, plan.matches)];
  if (!participants[0] || !participants[1] || participants[0].registrationId === participants[1].registrationId) {
    throw new Error('Both knockout slots must be resolved');
  }
  if (match.recordedDecision && !reason?.trim()) throw new Error('Correction reason required');
  const rule = knockoutScoreRule(rules, match.stage);
  let scores: readonly [number | null, number | null] = [null, null];
  let winningSide: number | undefined;
  switch (decision.kind) {
    case 'score': {
      const [a, b] = decision.scores;
      if (decision.scores.length !== 2 || ![a,b].every(score => Number.isInteger(score) && score >= rule.min && score <= rule.max)) {
        throw new Error('Score outside configured range');
      }
      scores = [a,b];
      if (a === b) {
        const extra = decision.tiebreak;
        if (!rule.allow_draw || rule.winner_method !== 'tiebreak' || !extra || extra.length !== 2 ||
            !extra.every(score => Number.isSafeInteger(score) && score >= 0) || extra[0] === extra[1]) {
          throw new Error('A tied knockout score needs a configured and decisive tiebreak');
        }
        winningSide = extra[0] > extra[1] ? 0 : 1;
      } else {
        if (decision.tiebreak !== undefined || Math.max(a,b) < rule.winner_min || Math.min(a,b) > rule.loser_max) {
          throw new Error('Invalid winning score');
        }
        winningSide = a > b ? 0 : 1;
      }
      break;
    }
    case 'forfeit': {
      const reviewed = rule.no_show === 'manual_review' && match.recordedDecision?.kind === 'review_pending';
      if ((rule.no_show !== 'forfeit' && !reviewed) || ![0,1].includes(decision.winner)) throw new Error('Invalid forfeit');
      winningSide = decision.winner;
      const awarded = rule.forfeit_score;
      if (awarded) scores = winningSide === 0 ? [awarded[0], awarded[1]] : [awarded[1], awarded[0]];
      break;
    }
    case 'double_no_show':
      if (rule.no_show !== 'double_no_show') throw new Error('Double no-show is disabled');
      break;
    case 'review_pending':
      if (rule.no_show !== 'manual_review' || !reason?.trim()) throw new Error('Absence review requires a reason');
      break;
    default: throw new Error('Unknown knockout decision');
  }
  const winner = winningSide === undefined ? null : participants[winningSide]!.registrationId;
  if (match.recordedDecision?.kind === decision.kind &&
      match.scoreOne === scores[0] && match.scoreTwo === scores[1] &&
      match.winnerRegistrationId === winner &&
      (decision.kind !== 'score' || match.recordedDecision.kind !== 'score' ||
        decision.tiebreak?.join(',') === match.recordedDecision.tiebreak?.join(',') &&
          JSON.stringify(decision.teamLegs ?? null) === JSON.stringify(match.recordedDecision.teamLegs ?? null))) {
    throw new Error('Duplicate knockout result');
  }
  if (match.winnerRegistrationId !== winner) {
    const downstream = new Set([matchId]);
    for (const row of plan.matches) {
      if (![row.slotOne,row.slotTwo].some(slot => slot.kind !== 'entrant' && downstream.has(slot.matchId))) continue;
      if (row.recordedDecision || row.winnerRegistrationId) throw new Error('Recorded downstream result depends on this slot');
      downstream.add(row.id);
    }
  }
  return {
    ...plan,
    matches: plan.matches.map(row => row === match ? {
      ...row, scoreOne: scores[0], scoreTwo: scores[1], winnerRegistrationId: winner,
      recordedDecision: decision.kind === 'score'
        ? { kind: 'score', scores: [decision.scores[0], decision.scores[1]],
            ...(decision.teamLegs ? { teamLegs: decision.teamLegs } : {}),
            ...(decision.tiebreak ? { tiebreak: [decision.tiebreak[0], decision.tiebreak[1]] as const } : {}) }
        : decision.kind === 'forfeit' ? { kind: 'forfeit', winner: decision.winner } : { kind: decision.kind },
    } : row),
  };
}
