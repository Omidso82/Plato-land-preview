export const MENCH_SERIES_ONE_KNOCKOUT_ID = 'd0c00d7d-c544-42d7-9bc6-a49163f3d430';

export function menchMatchTarget(tournamentId: string, stage: string): number | null {
  if (tournamentId !== MENCH_SERIES_ONE_KNOCKOUT_ID) return null;
  return stage === 'final' || stage === 'third_place' ? 4 : 2;
}

export function menchPublicBracketEnabled(tournamentId: string, publicDraw: boolean, publicBracket: boolean): boolean {
  return tournamentId === MENCH_SERIES_ONE_KNOCKOUT_ID ? publicDraw && publicBracket : publicBracket;
}

export function isValidMenchMatchResult(tournamentId: string, stage: string, scoreOne: number, scoreTwo: number): boolean {
  const target = menchMatchTarget(tournamentId, stage);
  if (target === null) return true;
  return Number.isInteger(scoreOne) && Number.isInteger(scoreTwo)
    && scoreOne >= 0 && scoreTwo >= 0
    && Math.max(scoreOne, scoreTwo) === target
    && Math.min(scoreOne, scoreTwo) < target;
}
