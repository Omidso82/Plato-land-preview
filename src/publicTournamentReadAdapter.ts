import type { PublicEntrant, TournamentReadMatch, TournamentReadModel, TournamentSlot } from './tournamentReadModel.ts';

type PublicPlayer = { display_name?: string; plato_id?: string; display_plato_id?: string | null };

export type PublicMatch = {
  feeders?: Array<{ match_key: string; outcome: string } | null>;
  key: string;
  round: number;
  stage: string;
  player_one: PublicPlayer | null;
  player_two: PublicPlayer | null;
  score_one: number | null;
  score_two: number | null;
  winner_plato_id: string | null;
};

export type PublicBracket = {
  entrant_count: number;
  main_round_size: number;
  preliminary_count: number;
  bye_count: number;
  bye_entrants: Array<{ display_name: string; plato_id: string }>;
  matches: PublicMatch[];
};

export type PublicKnockoutMatch = TournamentReadMatch & { round: number };

export type PublicKnockoutReadModel = Omit<TournamentReadModel, 'matches'> & {
  matches: readonly PublicKnockoutMatch[];
  entrantCount: number;
  mainRoundSize: number;
  preliminaryCount: number;
  byeCount: number;
};

export function adaptPublicKnockout(tournamentId: string, bracket: PublicBracket): PublicKnockoutReadModel {
  const byeIds = new Set(bracket.bye_entrants.map(player => player.plato_id));
  function toSlot(player: PublicPlayer | null, feeder: NonNullable<PublicMatch['feeders']>[number] | undefined): TournamentSlot {
    const entrant: PublicEntrant | undefined = player?.plato_id || player?.display_name
      ? { publicId: player.plato_id, displayName: player.display_name }
      : undefined;
    if (feeder?.outcome === 'winner' || feeder?.outcome === 'loser') {
      return { kind: feeder.outcome, matchId: feeder.match_key, entrant };
    }
    if (!entrant) return { kind: 'unknown' };
    if (entrant.publicId && byeIds.has(entrant.publicId)) return { kind: 'bye', entrant };
    return { kind: feeder === null ? 'entrant' : 'unknown', entrant };
  }

  return {
    tournamentId,
    entrantCount: bracket.entrant_count,
    mainRoundSize: bracket.main_round_size,
    preliminaryCount: bracket.preliminary_count,
    byeCount: bracket.bye_count,
    matches: bracket.matches.map(match => ({
      matchId: match.key,
      stage: match.stage,
      round: match.round,
      slots: [toSlot(match.player_one, match.feeders?.[0]), toSlot(match.player_two, match.feeders?.[1])],
      ...(match.score_one != null || match.score_two != null || match.winner_plato_id ? {
        result: {
          scores: [match.score_one, match.score_two],
          winnerPublicId: match.winner_plato_id ?? undefined,
        },
      } : {}),
    })),
  };
}

/** Render the shared public projection with the released responsive bracket. */
export function publicBracketForDiagram(model: PublicKnockoutReadModel): PublicBracket {
  const byes = new Map<string, { display_name: string; plato_id: string }>();
  const matches = model.matches.map(match => {
    const players = match.slots.map(slot => {
      const entrant = slot.entrant;
      if (!entrant) return null;
      const player = { display_name: entrant.displayName, plato_id: entrant.publicId, display_plato_id: entrant.platoId ?? null };
      if (slot.kind === 'bye' && entrant.publicId) {
        byes.set(entrant.publicId, { display_name: entrant.displayName ?? '', plato_id: entrant.publicId });
      }
      return player;
    });
    return {
      key: match.matchId, round: match.round, stage: match.stage,
      player_one: players[0], player_two: players[1],
      score_one: match.result?.scores[0] ?? null, score_two: match.result?.scores[1] ?? null,
      winner_plato_id: match.result?.winnerPublicId ?? null,
      feeders: match.slots.map(slot => slot.kind === 'winner' || slot.kind === 'loser'
        ? { match_key: slot.matchId, outcome: slot.kind } : null),
    };
  });
  return { matches, bye_entrants: [...byes.values()], entrant_count: model.entrantCount,
    main_round_size: model.mainRoundSize, preliminary_count: model.preliminaryCount, bye_count: model.byeCount };
}
