import {
  createGroupStage, finalizeGroupStage, readGroupStage, recordGroupResult,
  type GroupFixture, type GroupResultChange, type GroupStage,
} from './tournamentGroupStage.ts';

type StandingRow = {
  tournament_id: string;
  player_id: string;
  points: number;
  wins: number;
  losses: number;
  score_for: number;
  score_against: number;
};

/** A trusted server-side store implements this with one transaction per tournament.
 * The lock covers the P02 configuration, matches, aggregate results and audit append.
 */
export interface GroupStageTransaction {
  insertSchedule(stage: GroupStage): Promise<void>;
  readStage(): Promise<GroupStage | undefined>;
  saveMatch(match: GroupFixture, previousRevision: number): Promise<void>;
  appendResultChange(change: GroupResultChange & { actorId: string }): Promise<void>;
  replaceGroupStandings(rows: readonly StandingRow[]): Promise<void>;
  setStageRevision(revision: number, finalized: boolean): Promise<void>;
}

export interface GroupStageStore {
  withTournamentLock<T>(tournamentId: string, operation: (transaction: GroupStageTransaction) => Promise<T>): Promise<T>;
}

export function prepareGroupSchedule(store: GroupStageStore, tournamentId: string, loadInput: (
  transaction: GroupStageTransaction,
) => Promise<Omit<Parameters<typeof createGroupStage>[0], 'tournamentId'>>): Promise<GroupStage> {
  return store.withTournamentLock(tournamentId, async transaction => {
    if (await transaction.readStage()) throw new Error('Group stage already scheduled');
    const stage = createGroupStage({ ...await loadInput(transaction), tournamentId });
    await transaction.insertSchedule(stage);
    return stage;
  });
}

export function saveGroupResult(store: GroupStageStore, command: Parameters<typeof recordGroupResult>[1] & { actorId: string }): Promise<GroupStage> {
  return store.withTournamentLock(command.tournamentId, async transaction => {
    const source = await transaction.readStage();
    if (!source) throw new Error('Group stage not scheduled');
    const { stage, change } = recordGroupResult(source, command);
    const match = stage.matches.find(row => row.id === change.matchId)!;
    await transaction.saveMatch(match, command.expectedRevision);
    await transaction.appendResultChange({ ...change, actorId: command.actorId });
    await transaction.replaceGroupStandings(readGroupStage(stage).flatMap(group => group.standings.map(row => ({
      tournament_id: stage.tournamentId, player_id: row.entrant.playerId, points: row.points,
      wins: row.wins, losses: row.losses, score_for: row.scoreFor, score_against: row.scoreAgainst,
    }))));
    await transaction.setStageRevision(stage.revision, false);
    return stage;
  });
}

export function confirmGroupResults(store: GroupStageStore, tournamentId: string, expectedRevision: number): Promise<GroupStage> {
  return store.withTournamentLock(tournamentId, async transaction => {
    const source = await transaction.readStage();
    if (!source || source.tournamentId !== tournamentId) throw new Error('Group stage not scheduled');
    const stage = finalizeGroupStage(source, expectedRevision);
    await transaction.setStageRevision(stage.revision, true);
    return stage;
  });
}
