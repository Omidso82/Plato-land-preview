export function parseSeries4KnockoutScore(value: string): [number, number] | null {
  const match = /^(\d+)-(\d+)$/.exec(value.trim());
  if (!match) return null;
  const scoreA = Number(match[1]);
  const scoreB = Number(match[2]);
  if (!Number.isSafeInteger(scoreA) || !Number.isSafeInteger(scoreB)) return null;
  if ((scoreA >= 5 && scoreA <= 7 && scoreB >= 0 && scoreB <= 4)
    || (scoreB >= 5 && scoreB <= 7 && scoreA >= 0 && scoreA <= 4)) {
    return [scoreA, scoreB];
  }
  return null;
}
