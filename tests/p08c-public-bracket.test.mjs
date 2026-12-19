import { test } from 'node:test';
import assert from 'node:assert/strict';
import { adaptPublicKnockout, publicBracketForDiagram } from '../src/publicTournamentReadAdapter.ts';

test('shared projection preserves the released renderer inputs for BYE, feeder, and zero score', () => {
  const entrant = { display_name: 'بازیکن نمونه', plato_id: 'P1' };
  const fixture = {
    entrant_count: 3, main_round_size: 2, preliminary_count: 1, bye_count: 1,
    bye_entrants: [entrant],
    matches: [
      { key: 'PRE-1', round: 0, stage: 'preliminary', player_one: null, player_two: null,
        score_one: null, score_two: null, winner_plato_id: null, feeders: [null, null] },
      { key: 'FINAL-1', round: 1, stage: 'final', player_one: entrant, player_two: null,
        score_one: 0, score_two: null, winner_plato_id: null, feeders: [null, { match_key: 'PRE-1', outcome: 'winner' }] },
    ],
  };
  assert.deepEqual(publicBracketForDiagram(adaptPublicKnockout('test-event', fixture)), fixture);
});
