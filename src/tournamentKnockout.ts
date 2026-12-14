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

export function planKnockout(entrants: readonly KnockoutEntrant[], random: () => number = Math.random, includeThirdPlace = false): KnockoutPlan {
  if (entrants.length < 2) throw new Error('At least two approved entrants are required');
  const ids = entrants.map(entrant => entrant.registrationId);
  if (entrants.some(entrant => !entrant.registrationId.trim() || !entrant.displayName.trim() || !entrant.platoId.trim()) || new Set(ids).size !== ids.length) {
    throw new Error('Invalid or duplicate entrant roster');
  }

  let mainRoundSize = 1;
  while (mainRoundSize * 2 <= entrants.length) mainRoundSize *= 2;
  const preliminaryCount = entrants.length - mainRoundSize;
  const preliminaryEntrantCount = preliminaryCount * 2;
  const randomized = shuffled(entrants, random);
  const preliminaryEntrants = randomized.slice(0, preliminaryEntrantCount);
  const byeEntrants = preliminaryCount === 0 ? [] : randomized.slice(preliminaryEntrantCount);
  const matches: KnockoutMatch[] = [];
  const mainSlots: KnockoutSlot[] = [];

  for (let i = 0; i < preliminaryCount; i++) {
    const id = `PRE-${i + 1}`;
    matches.push({
      id,
      round: 0,
      stage: 'preliminary',
      slotOne: { kind: 'entrant', entrant: preliminaryEntrants[i * 2] },
      slotTwo: { kind: 'entrant', entrant: preliminaryEntrants[i * 2 + 1] },
      scoreOne: null,
      scoreTwo: null,
      winnerRegistrationId: null,
    });
    mainSlots.push({ kind: 'winner', matchId: id });
  }
  for (const entrant of preliminaryCount === 0 ? randomized : byeEntrants) mainSlots.push({ kind: 'entrant', entrant });

  let nextSlots = shuffled(mainSlots, random);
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
    if (semifinals.length !== 2) throw new Error('A third-place match requires two semifinals');
    matches.push({
      id: 'THIRD-PLACE', round: Math.max(...semifinals.map(match => match.round)) + 1, stage: 'third_place',
      slotOne: { kind: 'loser', matchId: semifinals[0].id }, slotTwo: { kind: 'loser', matchId: semifinals[1].id },
      scoreOne: null, scoreTwo: null, winnerRegistrationId: null,
    });
  }
  return { entrantCount: entrants.length, mainRoundSize, preliminaryCount, byeCount: byeEntrants.length, byeEntrants, matches };
}

export function resolveKnockoutSlot(slot: KnockoutSlot, matches: readonly KnockoutMatch[]): KnockoutEntrant | null {
  if (slot.kind === 'entrant') return slot.entrant;
  const source = matches.find(match => match.id === slot.matchId);
  if (!source?.winnerRegistrationId) return null;
  if (slot.kind === 'loser') {
    for (const sourceSlot of [source.slotOne, source.slotTwo]) {
      const entrant = resolveKnockoutSlot(sourceSlot, matches);
      if (entrant && entrant.registrationId !== source.winnerRegistrationId) return entrant;
    }
    return null;
  }
  for (const sourceSlot of [source.slotOne, source.slotTwo]) {
    const entrant = resolveKnockoutSlot(sourceSlot, matches);
    if (entrant?.registrationId === source.winnerRegistrationId) return entrant;
  }
  return null;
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
  if (thirdPlace?.winnerRegistrationId) {
    const [one, two] = resolved(thirdPlace);
    const bronze = [one, two].find(entrant => entrant?.registrationId === thirdPlace.winnerRegistrationId);
    const fourth = [one, two].find(entrant => entrant && entrant.registrationId !== thirdPlace.winnerRegistrationId);
    if (bronze) rankings.push({ placement: 3, entrants: [bronze] });
    if (fourth) rankings.push({ placement: 4, entrants: [fourth] });
  }

  const eliminationStages = [...new Set(matches.filter(match => match.winnerRegistrationId).map(match => match.stage))]
    .filter(stage => stage !== 'final' && stage !== 'third_place' && !(thirdPlace?.winnerRegistrationId && stage === 'R4'))
    .sort((a, b) => {
      const size = (stage: string) => stage === 'preliminary' ? Number.POSITIVE_INFINITY : Number(stage.slice(1));
      return size(a) - size(b);
    });
  let placement = thirdPlace?.winnerRegistrationId ? 5 : 3;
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
