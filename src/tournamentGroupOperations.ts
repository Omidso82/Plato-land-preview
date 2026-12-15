import {
  resolveGroupTie, scheduleGroupPlayoff, createGroupStage, finalizeGroupStage, readGroupStage, recordGroupResult,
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
  requireOwner?(): Promise<void>;
  appendTieDecision?(decision: NonNullable<GroupStage['tieDecisions']>[number]): Promise<void>;
  insertPlayoff?(match: GroupFixture): Promise<void>;
  hasKnockoutDependency?(): Promise<boolean>;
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
    const { stage: updated, change } = recordGroupResult(source, command);
    let stage = updated;
    if (source.finalized) {
      stage = finalizeGroupStage({ ...updated, revision: source.revision }, source.revision);
      const slots = (value: GroupStage) => readGroupStage(value).map(group =>
        group.officialQualifiers.map(entrant => entrant.playerId));
      if (JSON.stringify(slots(source)) !== JSON.stringify(slots(stage)) &&
          (!transaction.hasKnockoutDependency || await transaction.hasKnockoutDependency())) {
        throw new Error('Correction would change a dependent knockout slot');
      }
    }
    const match = stage.matches.find(row => row.id === change.matchId)!;
    await transaction.saveMatch(match, command.expectedRevision);
    await transaction.appendResultChange({ ...change, actorId: command.actorId });
    await transaction.replaceGroupStandings(readGroupStage(stage).flatMap(group => group.standings.map(row => ({
      tournament_id: stage.tournamentId, player_id: row.entrant.playerId, points: row.points,
      wins: row.wins, losses: row.losses, score_for: row.scoreFor, score_against: row.scoreAgainst,
    }))));
    await transaction.setStageRevision(stage.revision, stage.finalized);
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


export function applyOwnerTieDecision(store: GroupStageStore, tournamentId: string, command: Parameters<typeof resolveGroupTie>[1]) {
  return store.withTournamentLock(tournamentId, async transaction => {
    if (!transaction.requireOwner || !transaction.appendTieDecision) throw new Error('Owner decision support required');
    await transaction.requireOwner();
    const stage = await transaction.readStage();
    if (!stage || stage.tournamentId !== tournamentId) throw new Error('Group stage not scheduled');
    const updated = resolveGroupTie(stage, command);
    await transaction.appendTieDecision(updated.tieDecisions!.at(-1)!);
    await transaction.setStageRevision(updated.revision, false);
    return updated;
  });
}

export function prepareGroupPlayoff(store: GroupStageStore, tournamentId: string, groupId: string,
  participants: readonly [string, string], expectedRevision: number) {
  return store.withTournamentLock(tournamentId, async transaction => {
    if (!transaction.insertPlayoff) throw new Error('Playoff persistence required');
    const stage = await transaction.readStage();
    if (!stage || stage.tournamentId !== tournamentId) throw new Error('Group stage not scheduled');
    const updated = scheduleGroupPlayoff(stage, groupId, participants, expectedRevision);
    await transaction.insertPlayoff(updated.matches.at(-1)!);
    await transaction.setStageRevision(updated.revision, false);
    return updated;
  });
}
