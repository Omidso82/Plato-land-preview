/** Public read contract. Match IDs are stable within their tournament. */
export type PublicEntrant = {
  publicId?: string;
  /** Public game handle; distinct from the stable opaque match reference. */
  platoId?: string;
  displayName?: string;
};

export type TournamentSlot =
  | { kind: 'entrant'; entrant: PublicEntrant }
  | { kind: 'group_rank'; groupId: string; rank: number; entrant?: PublicEntrant }
  | { kind: 'winner' | 'loser'; matchId: string; entrant?: PublicEntrant }
  | { kind: 'bye'; entrant?: PublicEntrant }
  | { kind: 'unknown'; entrant?: PublicEntrant };

export type TournamentMatchResult = {
  scores: readonly [number | null, number | null];
  winnerPublicId?: string;
  decision?: { method: 'score' | 'tiebreak' | 'forfeit' | 'bye'; scores?: readonly [number, number] };
};

export type TournamentReadMatch = {
  matchId: string;
  stage: string;
  round?: number;
  groupId?: string;
  status?: 'pending' | 'scheduled' | 'ongoing' | 'completed' | 'cancelled';
  scheduledAt?: string;
  scheduledDate?: string;
  slots: readonly [TournamentSlot, TournamentSlot];
  result?: TournamentMatchResult;
};

export type TournamentStanding = {
  entrant: PublicEntrant;
  groupId?: string;
  rank: number;
  played?: number;
  points?: number;
  wins?: number;
  draws?: number;
  losses?: number;
  scoreDifference?: number;
  scoreFor?: number;
  scoreAgainst?: number;
};

export type TournamentReadModel = {
  tournamentId: string;
  rulesRevision?: string | number;
  sourceRevision?: string | number;
  matches: readonly TournamentReadMatch[];
  standings?: readonly TournamentStanding[];
};

