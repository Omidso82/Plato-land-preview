export const FOOTBALL_S1_ID = 'a20caa80-e075-47e1-8441-a06778f49f70';

export type FootballSeed = { wins: number; played: number };
export type FootballResult = { home: number; away: number };
export type FootballResults = Record<string, FootballResult>;

export function winRate(seed: FootballSeed) {
  return seed.played > 0 ? seed.wins / seed.played : null;
}

export function validSeed(seed: FootballSeed) {
  return Number.isSafeInteger(seed.played) && Number.isSafeInteger(seed.wins)
    && seed.wins >= 0 && seed.played >= seed.wins;
}

export function footballFixtures<T extends { id: string }>(players: T[]) {
  return players.flatMap((home, index) => players.slice(index + 1).map(away => ({
    home, away, key: JSON.stringify([home.id, away.id]),
  })));
}

export function parseFootballResult(home: string, away: string): FootballResult | null {
  if (![home, away].every(value => /^\d+$/.test(value))) return null;
  const result = { home: Number(home), away: Number(away) };
  return Object.values(result).every(Number.isSafeInteger) ? result : null;
}

export function footballDrawAllowed(closed: boolean, entrantCount: number, hasResults: boolean) {
  return closed && entrantCount >= 2 && !hasResults;
}

export function drawFootballGroups<T>(ordered: T[], shuffle: (players: T[]) => T[]) {
  const count = Math.ceil(ordered.length / 4);
  const groups = Array.from({ length: count }, (_, index) => ({
    name: String.fromCharCode(65 + index), players: [] as T[],
  }));
  for (let offset = 0; offset < ordered.length; offset += count) {
    shuffle(ordered.slice(offset, offset + count)).forEach((player, index) => groups[index].players.push(player));
  }
  return groups;
}

const points = (goals: number, conceded: number) => goals > conceded ? 3 : goals === conceded ? 1 : 0;

export function rankFootballGroup<T extends { id: string }>(players: T[], results: FootballResults) {
  const rows = players.map(player => ({ player, played: 0, won: 0, drawn: 0, lost: 0, goals: 0, conceded: 0, points: 0 }));
  const byId = new Map(rows.map(row => [row.player.id, row]));
  const fixtures = footballFixtures(players);
  const played = fixtures.flatMap(match => results[match.key] ? [{ ...match, result: results[match.key] }] : []);
  for (const { home, away, result } of played) {
    for (const [id, goals, conceded] of [[home.id, result.home, result.away], [away.id, result.away, result.home]] as const) {
      const row = byId.get(id)!;
      row.played++;
      row.won += Number(goals > conceded);
      row.drawn += Number(goals === conceded);
      row.lost += Number(goals < conceded);
      row.goals += goals;
      row.conceded += conceded;
      row.points += points(goals, conceded);
    }
  }

  const compare = (a: typeof rows[number], b: typeof rows[number]) =>
    b.points - a.points || (b.goals - b.conceded) - (a.goals - a.conceded) || b.goals - a.goals;
  rows.sort(compare);
  const ranked: Array<typeof rows[number] & { rank: number }> = [];
  for (let start = 0; start < rows.length;) {
    let end = start + 1;
    while (end < rows.length && compare(rows[start], rows[end]) === 0) end++;
    const tied = rows.slice(start, end);
    const headToHead = new Map(tied.map(row => [row.player.id, 0]));
    for (const { home, away, result } of played) {
      const a = headToHead.get(home.id), b = headToHead.get(away.id);
      if (a === undefined || b === undefined) continue;
      headToHead.set(home.id, a + points(result.home, result.away));
      headToHead.set(away.id, b + points(result.away, result.home));
    }
    const headPoints = (row: typeof rows[number]) => headToHead.get(row.player.id)!;
    tied.sort((a, b) => headPoints(b) - headPoints(a));
    let rank = start + 1;
    tied.forEach((row, index) => {
      if (index && headPoints(row) !== headPoints(tied[index - 1])) rank = start + index + 1;
      ranked.push({ ...row, rank });
    });
    start = end;
  }

  const complete = fixtures.length > 0 && played.length === fixtures.length;
  const cutoffTie = ranked.length > 2 && ranked[1].rank === ranked[2].rank;
  const qualifiers = complete && !cutoffTie ? ranked.slice(0, 2).map(row => row.player) : [];
  return { rows: ranked, complete, cutoffTie, qualifiers };
}
