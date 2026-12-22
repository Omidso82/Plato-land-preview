import { assert, assertEquals } from 'jsr:@std/assert';
import { adaptPublicKnockout, publicBracketForDiagram, type PublicBracket } from '../src/publicTournamentReadAdapter.ts';
import { planKnockout, type KnockoutSlot } from '../src/tournamentKnockout.ts';
import type { TournamentReadModel } from '../src/tournamentReadModel.ts';

function bracketFixture(count: number, prefix: string): PublicBracket {
  const entrants = Array.from({ length: count }, (_, i) => ({
    registrationId: 'private-registration-' + i,
    platoId: prefix + i,
    displayName: 'Synthetic ' + i,
  }));
  const plan = planKnockout(entrants, () => 0.25, true);
  function player(slot: KnockoutSlot) {
    return slot.kind === 'entrant'
      ? { display_name: slot.entrant.displayName, plato_id: slot.entrant.platoId, registration_id: slot.entrant.registrationId }
      : null;
  }
  function feeder(slot: KnockoutSlot) {
    return slot.kind === 'entrant' ? null : { match_key: slot.matchId, outcome: slot.kind };
  }
  return {
    entrant_count: plan.entrantCount,
    main_round_size: plan.mainRoundSize,
    preliminary_count: plan.preliminaryCount,
    bye_count: plan.byeCount,
    bye_entrants: plan.byeEntrants.map(entrant => ({ display_name: entrant.displayName, plato_id: entrant.platoId })),
    matches: plan.matches.map((match, index) => ({
      key: match.id, round: match.round, stage: match.stage,
      player_one: player(match.slotOne), player_two: player(match.slotTwo),
      feeders: [feeder(match.slotOne), feeder(match.slotTwo)],
      score_one: index === 0 ? 2 : null,
      score_two: index === 0 ? 0 : null,
      winner_plato_id: index === 0 ? player(match.slotOne)?.plato_id ?? null : null,
    })),
  };
}

Deno.test('15/16-player public draws preserve BYE, unresolved edges, results and tournament scope', () => {
  const small = adaptPublicKnockout('mench-15', bracketFixture(15, 'A'));
  const large = adaptPublicKnockout('mench-16', bracketFixture(16, 'B'));
  for (const [model, count, preliminaries, byes] of [[small, 15, 7, 1], [large, 16, 0, 0]] as const) {
    assertEquals([model.entrantCount, model.matches.length, model.preliminaryCount, model.byeCount], [count, count, preliminaries, byes]);
    assertEquals(model.matches.flatMap(match => match.slots).filter(slot => slot.kind === 'bye').length, byes);
    assertEquals(model.matches[0].result?.scores, [2, 0]);
    assertEquals(model.matches.find(match => match.stage === 'final')?.slots.map(slot => slot.kind), ['winner', 'winner']);
    const third = model.matches.find(match => match.stage === 'third_place');
    assertEquals(third?.slots.map(slot => slot.kind), ['loser', 'loser']);
    assert(third?.slots.every(slot => slot.kind === 'loser' && !slot.entrant));
    assert(!JSON.stringify(model).includes('private-registration'));
    assertEquals(model.rulesRevision, undefined);
    assertEquals(model.sourceRevision, undefined);
  }
  const commonId = small.matches.find(match => match.stage === 'final')?.matchId;
  assertEquals(commonId, large.matches.find(match => match.stage === 'final')?.matchId);
  assert(small.tournamentId !== large.tournamentId);
  assertEquals(JSON.stringify(small).includes('"publicId":"B'), false);
  assertEquals(JSON.stringify(large).includes('"publicId":"A'), false);
});

Deno.test('legacy public payloads without feeder data leave unresolved slots unknown', () => {
  const source = bracketFixture(15, 'A');
  const final = source.matches.find(match => match.stage === 'final')!;
  delete final.feeders;
  final.player_two = { display_name: 'Known name', plato_id: 'Known' };
  const model = adaptPublicKnockout('legacy', source);
  assertEquals(model.matches.find(match => match.stage === 'final')?.slots, [
    { kind: 'unknown' }, { kind: 'unknown', entrant: { displayName: 'Known name', publicId: 'Known' } },
  ]);
});

Deno.test('the read contract can represent a drawn score and independent tiebreak winner', () => {
  const a = { publicId: 'team-a' }, b = { publicId: 'team-b' };
  const model: TournamentReadModel = {
    tournamentId: 'synthetic-football',
    matches: [{
      matchId: 'final', stage: 'final', status: 'completed',
      slots: [{ kind: 'entrant', entrant: a }, { kind: 'entrant', entrant: b }],
      result: { scores: [1, 1], winnerPublicId: b.publicId, decision: { method: 'tiebreak', scores: [3, 4] } },
    }],
    standings: [{ entrant: b, rank: 1 }, { entrant: a, rank: 2 }],
  };
  const result = model.matches[0].result;
  assertEquals(result?.scores, [1, 1]);
  assertEquals(result?.winnerPublicId, model.standings?.[0].entrant.publicId);
  assertEquals(result?.decision, { method: 'tiebreak', scores: [3, 4] });
});

Deno.test('public game handle is separate from the opaque winner and bye references', () => {
  const model=adaptPublicKnockout('cm124',bracketFixture(15,'E'));
  const first=model.matches[0];
  const entrant=first.slots[0].entrant!;
  entrant.platoId='Synthetic_Handle';
  const output=publicBracketForDiagram(model);
  assertEquals(output.matches[0].player_one?.plato_id,entrant.publicId);
  assertEquals(output.matches[0].player_one?.display_plato_id,'Synthetic_Handle');
  assertEquals(output.matches[0].winner_plato_id,entrant.publicId);
  assertEquals(output.matches[0].player_two?.display_plato_id,null);
});
