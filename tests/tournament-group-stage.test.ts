import { assert, assertEquals, assertThrows } from 'jsr:@std/assert';
import { createGroupStage, finalizeGroupStage, projectGroupStage, readGroupStage, recordGroupResult, type GroupStage } from '../src/tournamentGroupStage.ts';
import { saveGroupResult, type GroupStageStore } from '../src/tournamentGroupOperations.ts';
import fixture from './p02-rules-cases.json' with { type: 'json' };

const base = fixture.base;
const roster = (size: number) => Array.from({ length: size }, (_, i) => ({ playerId: 'private-' + i, publicId: 'P' + i }));
function stage(size: number, rules: unknown = base, extra = {}) {
  return createGroupStage({ tournamentId: 'synthetic', rules, optedIn: true, rosterLocked: true,
    tournamentStatus: 'published', hasOfficialKnockout: false, entrants: roster(size), existingMatches: [], random: () => 0.99, ...extra });
}
function result(state: GroupStage, index: number, scores: readonly [number, number], reason?: string) {
  const match = state.matches[index];
  return recordGroupResult(state, { tournamentId: state.tournamentId, matchId: match.id,
    expectedRevision: match.revision, result: { kind: 'score', scores }, reason });
}
function scoreAll(state: GroupStage, scores: (a: number, b: number) => readonly [number, number]) {
  for (const [i, match] of state.matches.entries()) {
    state = result(state, i, scores(Number(match.player_one_id.slice(8)), Number(match.player_two_id.slice(8)))).stage;
  }
  return state;
}

Deno.test('32 backgammon players use four pots, play 48 games and confirm 16 qualifiers', () => {
  let state = stage(32);
  assertEquals(state.matches.length, 48);
  assertEquals(state.groups.length, 8);
  for (const group of state.groups) assertEquals(group.entrants.map(entry => Math.floor(Number(entry.publicId.slice(1)) / 8)), [0, 1, 2, 3]);
  state = scoreAll(state, (a, b) => a < b ? [5, 0] : [0, 5]);
  assert(readGroupStage(state).every(group => group.complete && group.officialQualifiers.length === 0));
  state = finalizeGroupStage(state, state.revision);
  assertEquals(readGroupStage(state).flatMap(group => group.officialQualifiers.map(row => row.publicId)),
    Array.from({length: 8}, (_, i) => ['P' + i, 'P' + (i + 8)]).flat());
  assert(!JSON.stringify(projectGroupStage(state)).includes('private-'));
  assertThrows(() => result(state, 0, [0, 5], 'correction'));
});

Deno.test('eight synthetic football teams use 3/1/0, keep draws and confirm four qualifiers', () => {
  const football = { ...base, game_code: 'football', capacity_unit: 'teams', seeding: 'random',
    group: { ...base.group, tie_breakers: ['score_difference', 'score_for'],
      score: { ...base.group.score, winner_min: 1, loser_max: 7, allow_draw: true } } };
  let state = stage(8, football);
  assertEquals(state.groups.length, 2);
  assertEquals(state.matches.length, 12);
  state = scoreAll(state, (a, b) => {
    const x = a % 4, y = b % 4;
    if (Math.min(x, y) === 2) return [0, 0];
    return x < y ? [2, 0] : [0, 2];
  });
  assertEquals(readGroupStage(state)[0].standings.map(row => row.points), [9, 6, 1, 1]);
  state = finalizeGroupStage(state, state.revision);
  assertEquals(readGroupStage(state).flatMap(group => group.officialQualifiers).length, 4);
  const draw = projectGroupStage(state).matches.find(match => match.result?.scores.join() === '0,0');
  assert(draw && draw.result?.winnerPublicId === undefined);
});

Deno.test('two legs reverse every pair and early qualification is distinct from official confirmation', () => {
  let state = stage(4, { ...base, group: { ...base.group, legs: 2, qualifiers: 1 } });
  assertEquals(state.matches.length, 12);
  for (const [i, match] of state.matches.slice(0, 6).entries()) {
    assertEquals([state.matches[i+6].player_two_id,state.matches[i+6].player_one_id], [match.player_one_id, match.player_two_id]);
  }
  for (const [i, match] of state.matches.entries()) {
    if (match.player_one_id === 'private-0') state = result(state, i, [5,0]).stage;
    else if (match.player_two_id === 'private-0') state = result(state, i, [0,5]).stage;
  }
  const group = readGroupStage(state)[0];
  assertEquals(group.guaranteed.map(row => row.publicId), ['P0']);
  assertEquals(group.officialQualifiers, []);
  assertThrows(() => finalizeGroupStage(state, state.revision));
});

Deno.test('validates scores, correction revisions, history, no-shows and unresolved ties', () => {
  let state = stage(4);
  assertThrows(() => result(state, 0, [4,0]));
  const first = result(state, 0, [5,0]);
  state = first.stage;
  assertThrows(() => result(state, 0, [0,5]));
  assertThrows(() => result(state, 0, [5,0], 'duplicate'));
  assertThrows(() => recordGroupResult(state, { tournamentId: 'another', matchId: state.matches[0].id, expectedRevision: 1, result: { kind: 'score', scores: [0,5] } }));
  assertThrows(() => recordGroupResult(state, { tournamentId: 'synthetic', matchId: state.matches[0].id, expectedRevision: 0, result: { kind: 'score', scores: [0,5] } }));
  const correction = result(state, 0, [0,5], 'verified correction');
  assertEquals([correction.change.revision, correction.change.previous.player_two_score, correction.change.reason], [2,0,'verified correction']);
  let absent = stage(4);
  for (const match of absent.matches) {
    absent = recordGroupResult(absent, { tournamentId: absent.tournamentId, matchId: match.id,
      expectedRevision: 0, result: { kind: 'double_no_show' } }).stage;
  }
  assertEquals(readGroupStage(absent)[0].standings.map(row => [row.points,row.played,row.rank]), Array(4).fill([0,3,1]));
  assertEquals(readGroupStage(absent)[0].unresolvedTie, 'hold');
  assertThrows(() => finalizeGroupStage(absent, absent.revision));
});

Deno.test('legacy, unlocked and already populated events cannot create group fixtures', () => {
  assertThrows(() => stage(4, base, { optedIn: false }));
  assertThrows(() => stage(4, base, { rosterLocked: false }));
  assertThrows(() => stage(4, base, { tournamentStatus: 'ongoing' }));
  assertThrows(() => stage(4, base, { hasOfficialKnockout: true }));
  assertThrows(() => stage(4, base, { existingMatches: [{ tournament_id: 'synthetic' }] }));
  assertEquals(stage(4, base, { existingMatches: [{ tournament_id: 'other' }] }).matches.length, 6);
});

Deno.test('manual absence remains unresolved and a later decision keeps its correction reason', () => {
  const state = stage(4, { ...base, group: { ...base.group, score: { ...base.group.score, no_show: 'manual_review' } } });
  const matchId = state.matches[0].id;
  const pending = recordGroupResult(state, { tournamentId: state.tournamentId, matchId, expectedRevision: 0,
    result: { kind: 'review_pending' }, reason: 'absence needs review' });
  assertEquals(pending.stage.matches[0].status, 'scheduled');
  assertEquals(readGroupStage(pending.stage)[0].complete, false);
  const resolved = result(pending.stage, 0, [5,0], 'verified result');
  assertEquals(resolved.change.previous.outcome, 'review_pending');
});

Deno.test('result command writes the existing match, audit and aggregate projection in one transaction', async () => {
  const state = stage(4);
  const writes: string[] = [];
  const store: GroupStageStore = {
    async withTournamentLock(tournamentId, operation) {
      assertEquals(tournamentId, state.tournamentId);
      return await operation({
        readStage: () => Promise.resolve(state),
        insertSchedule: () => Promise.reject(new Error('unexpected schedule write')),
        saveMatch: (match, expected) => {
          assertEquals([match.id, match.player_two_score, expected], [state.matches[0].id, 0, 0]);
          writes.push('match');
          return Promise.resolve();
        },
        appendResultChange: history => {
          assertEquals([history.previous.status, history.revision, history.actorId], ['scheduled', 1, 'fixture-manager']);
          writes.push('history');
          return Promise.resolve();
        },
        replaceGroupStandings: rows => {
          assertEquals(rows.reduce((sum, row) => sum + row.points, 0), 3);
          writes.push('standings');
          return Promise.resolve();
        },
        setStageRevision: (revision, finalized) => {
          assertEquals([revision, finalized], [1, false]);
          writes.push('revision');
          return Promise.resolve();
        },
      });
    },
  };
  await saveGroupResult(store, { actorId: 'fixture-manager', tournamentId: state.tournamentId, matchId: state.matches[0].id,
    expectedRevision: 0, result: { kind: 'score', scores: [5,0] } });
  assertEquals(writes, ['match','history','standings','revision']);
});

Deno.test('head-to-head decides tied positions using their completed direct fixtures', () => {
  const wins = new Set(['0-1', '0-3', '1-2', '1-3', '2-0', '3-2']);
  const state = scoreAll(stage(4), (a, b) => wins.has(a + '-' + b) ? [5,0] : [0,5]);
  assertEquals(readGroupStage(state)[0].standings.map(row => [row.entrant.publicId,row.rank,row.points]),
    [['P0',1,6],['P1',2,6],['P3',3,3],['P2',4,3]]);
});
