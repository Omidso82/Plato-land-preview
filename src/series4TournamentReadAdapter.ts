import { projectSeries4Knockout, series4ScoredParticipant, type Series4PublicBracket, type Series4PublicScore } from './series4KnockoutProjection.ts';
import type { Series4GroupScoreRow } from './series4GroupScoring.ts';
import type { TournamentReadModel, TournamentSlot } from './tournamentReadModel.ts';

export function adaptSeries4Knockout(
  bracket: Series4PublicBracket,
  scores: Series4PublicScore[],
  fixtures: Series4GroupScoreRow[],
  dates?: Record<string, string>,
): TournamentReadModel {
  const openingMatches = new Map(bracket.firstRound.map(match => [match.id, match]));
  return {
    tournamentId: 'series4',
    matches: projectSeries4Knockout(bracket, scores, fixtures).map(row => {
      const opening = openingMatches.get(row.id);
      function toSlot(side: 'a' | 'b'): TournamentSlot {
        const publicId = row[side];
        const entrant = publicId ? { publicId } : undefined;
        if (opening) return { kind: 'group_rank', groupId: opening[side].group, rank: opening[side].rank, entrant };
        const matchId = side === 'a' ? row.sourceA : row.sourceB;
        if (!matchId) return { kind: 'unknown' };
        return { kind: row.stage === 'THIRD' ? 'loser' : 'winner', matchId, entrant };
      }
      const winner = series4ScoredParticipant([row.a, row.b], row.score);
      return {
        matchId: row.id,
        stage: row.stage,
        scheduledDate: dates?.[row.stage],
        slots: [toSlot('a'), toSlot('b')],
        ...(row.score ? {
          result: {
            scores: [row.score.score_a, row.score.score_b],
            ...(winner ? { winnerPublicId: winner, decision: { method: 'score' as const } } : {}),
          },
        } : {}),
      };
    }),
  };
}
