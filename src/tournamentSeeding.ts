export type SeedMetric = 'win_rate' | 'wins' | 'games';
export type SeedStats = { player_id: string; games_played: number | null; games_won: number | null };
export type SeedCandidate = { player_id: string; display_name: string; plato_id: string };
export type SeedSnapshot = { revision: number; metric: SeedMetric; stats: SeedStats[]; orderedPlayerIds: string[] };

export function validSeedMetric(value: unknown): value is SeedMetric {
  return value === 'win_rate' || value === 'wins' || value === 'games';
}
export function validSeedStats(row: SeedStats): boolean {
  const { games_played: games, games_won: wins } = row;
  return games === null && wins === null ||
    typeof games === 'number' && typeof wins === 'number' &&
    Number.isSafeInteger(games) && Number.isSafeInteger(wins) &&
    games >= 0 && games <= 1_000_000_000 && wins >= 0 && wins <= games;
}
export function seedWinRate(stat: SeedStats | undefined): number | null {
  return stat && stat.games_played !== null && stat.games_played > 0 && stat.games_won !== null
    ? stat.games_won / stat.games_played : null;
}
export function rankSeedCandidates(candidates: readonly SeedCandidate[], stats: readonly SeedStats[], metric: SeedMetric): string[] {
  const byId = new Map(stats.map(row => [row.player_id, row]));
  const cmp = (a: number | null, b: number | null, descending = true) =>
    a === null ? (b === null ? 0 : 1) : b === null ? -1 : descending ? b - a : a - b;
  return [...candidates].sort((a,b) => {
    const sa = byId.get(a.player_id), sb = byId.get(b.player_id);
    const rate = cmp(seedWinRate(sa),seedWinRate(sb));
    const wins = cmp(sa?.games_won ?? null,sb?.games_won ?? null);
    const games = cmp(sa?.games_played ?? null,sb?.games_played ?? null);
    const priority = metric === 'wins' ? wins : metric === 'games' ? games : rate;
    return priority || rate || cmp(sa?.games_played ?? null,sb?.games_played ?? null,false)
      || wins || a.plato_id.localeCompare(b.plato_id,'en',{sensitivity:'base'})
      || a.player_id.localeCompare(b.player_id);
  }).map(row=>row.player_id);
}
export function validSeedOrder(ids: readonly string[], rows: readonly { player_id:string }[]): boolean {
  return ids.length === rows.length && new Set(ids).size === ids.length && new Set(rows.map(row=>row.player_id)).size===rows.length &&
    rows.every(row=>ids.includes(row.player_id));
}
export function seedPotNumber(index: number, participants: number, groupSize: number): number {
  return Math.floor(index / Math.ceil(participants / groupSize)) + 1;
}
