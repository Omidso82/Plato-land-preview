export type Series4GroupScoreRow = {
  group_name: string;
  player_a_plato_id: string;
  player_b_plato_id: string;
  result_status: 'pending' | 'completed' | 'double_no_show';
  score_a: number | null;
  score_b: number | null;
};

export type Series4GroupStanding = {
  plato_id: string; played: number; wins: number; losses: number; points: number;
  setsFor: number; setsAgainst: number; diff: number; rank: number;
};

export type ParsedSeries4GroupScore =
  | { valid: true; scoreA: number; scoreB: number }
  | { valid: false };

export function parseSeries4GroupScore(scoreAInput: string, scoreBInput: string): ParsedSeries4GroupScore {
  if (!/^\d+$/.test(scoreAInput) || !/^\d+$/.test(scoreBInput)) return { valid: false };
  const scoreA = Number(scoreAInput);
  const scoreB = Number(scoreBInput);
  if (!Number.isSafeInteger(scoreA) || !Number.isSafeInteger(scoreB)) return { valid: false };
  if (scoreA < 0 || scoreB < 0 || scoreA > 7 || scoreB > 7 || scoreA === scoreB) return { valid: false };
  const winner = Math.max(scoreA, scoreB);
  const loser = Math.min(scoreA, scoreB);
  if (winner < 5 || loser > 4) return { valid: false };
  return { valid: true, scoreA, scoreB };
}

function sameCoreStanding(a: Series4GroupStanding, b: Series4GroupStanding): boolean {
  return a.points === b.points && a.diff === b.diff && a.setsFor === b.setsFor;
}

export function calculateSeries4GroupStandings(rows: Series4GroupScoreRow[], group: string): Series4GroupStanding[] {
  const map = new Map<string, Series4GroupStanding>();
  const ensure = (id: string) => {
    if (!map.has(id)) map.set(id, { plato_id: id, played: 0, wins: 0, losses: 0, points: 0, setsFor: 0, setsAgainst: 0, diff: 0, rank: 0 });
    return map.get(id)!;
  };
  const groupResults = rows.filter(row => row.group_name === group);
  for (const row of groupResults) {
    const a = ensure(row.player_a_plato_id);
    const b = ensure(row.player_b_plato_id);
    if (row.result_status === 'completed' || row.result_status === 'double_no_show') { a.played++; b.played++; }
    if (row.result_status !== 'completed' || row.score_a === null || row.score_b === null) continue;
    a.setsFor += row.score_a; a.setsAgainst += row.score_b;
    b.setsFor += row.score_b; b.setsAgainst += row.score_a;
    if (row.score_a > row.score_b) { a.wins++; a.points += 3; b.losses++; }
    else { b.wins++; b.points += 3; a.losses++; }
  }
  const ranked = [...map.values()]
    .map(player => ({ ...player, diff: player.setsFor - player.setsAgainst }))
    .sort((a, b) => b.points - a.points || b.diff - a.diff || b.setsFor - a.setsFor);
  const standings: Series4GroupStanding[] = [];
  for (let start = 0; start < ranked.length;) {
    let end = start + 1;
    while (end < ranked.length && sameCoreStanding(ranked[start], ranked[end])) end++;
    const tiedPlayers = ranked.slice(start, end);
    if (tiedPlayers.length === 2) {
      const [a, b] = tiedPlayers;
      const direct = groupResults.find(row => row.result_status === 'completed' &&
        ((row.player_a_plato_id === a.plato_id && row.player_b_plato_id === b.plato_id) ||
         (row.player_b_plato_id === a.plato_id && row.player_a_plato_id === b.plato_id)));
      if (direct && direct.score_a !== null && direct.score_b !== null) {
        const winner = direct.score_a > direct.score_b ? direct.player_a_plato_id : direct.player_b_plato_id;
        if (winner === b.plato_id) tiedPlayers.reverse();
        standings.push({ ...tiedPlayers[0], rank: start + 1 }, { ...tiedPlayers[1], rank: start + 2 });
        start = end;
        continue;
      }
    }
    standings.push(...tiedPlayers.map(player => ({ ...player, rank: start + 1 })));
    start = end;
  }
  return standings;
}
