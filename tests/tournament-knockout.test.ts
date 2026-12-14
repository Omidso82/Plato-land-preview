import { planKnockout, resolveKnockoutSlot, knockoutRankings, type KnockoutEntrant } from '../src/tournamentKnockout.ts';
import { isValidMenchMatchResult, menchPublicBracketEnabled, MENCH_SERIES_ONE_KNOCKOUT_ID } from '../src/menchKnockoutRules.ts';

function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}
const players: KnockoutEntrant[] = Array.from({ length: 23 }, (_, index) => ({
  registrationId: `registration-${index + 1}`,
  displayName: `Player ${index + 1}`,
  platoId: `Player${index + 1}`,
}));
let seed = 41;
function seededRandom() {
  seed = (seed * 48271) % 2147483647;
  return (seed - 1) / 2147483646;
}

Deno.test('23 approved players produce 7 preliminary matches and 9 byes into a 16-player round', () => {
  const plan = planKnockout(players, seededRandom);
  assert(plan.preliminaryCount === 7, `expected 7 preliminary matches; got ${plan.preliminaryCount}`);
  assert(plan.byeCount === 9, `expected 9 byes; got ${plan.byeCount}`);
  assert(plan.mainRoundSize === 16, `expected a 16-player main round; got ${plan.mainRoundSize}`);
  assert(new Set(plan.byeEntrants.map(player => player.registrationId)).size === 9, 'bye entrants must be unique');
  const preliminary = plan.matches.filter(match => match.stage === 'preliminary');
  assert(preliminary.length === 7, 'preliminary bracket must contain exactly 7 matches');
  assert(new Set(preliminary.flatMap(match => [
    match.slotOne.kind === 'entrant' ? match.slotOne.entrant.registrationId : '',
    match.slotTwo.kind === 'entrant' ? match.slotTwo.entrant.registrationId : '',
  ])).size === 14, '14 distinct players must play the preliminary round');
  for (const player of [...plan.byeEntrants, ...preliminary.flatMap(match => [
    match.slotOne.kind === 'entrant' ? match.slotOne.entrant : null,
    match.slotTwo.kind === 'entrant' ? match.slotTwo.entrant : null,
  ]).filter((player): player is KnockoutEntrant => player !== null)]) {
    assert(players.some(original => original.registrationId === player.registrationId), 'every drawn player must be in the approved roster');
  }
  assert(plan.matches.filter(match => match.stage === 'R16').length === 8, 'main round must have 8 matches');
  assert(plan.matches.filter(match => match.stage === 'R8').length === 4, 'quarterfinals must have 4 matches');
  assert(plan.matches.filter(match => match.stage === 'R4').length === 2, 'semifinals must have 2 matches');
  assert(plan.matches.filter(match => match.stage === 'final').length === 1, 'final must have 1 match');
  assert(plan.matches.length === 22, '23-player knockout requires 22 total matches');
});

Deno.test('winners advance through source links and rankings follow completed rounds', () => {
  const plan = planKnockout(players.slice(0, 8), seededRandom);
  for (const match of plan.matches.filter(item => item.stage !== 'final')) {
    const one = resolveKnockoutSlot(match.slotOne, plan.matches);
    const two = resolveKnockoutSlot(match.slotTwo, plan.matches);
    assert(one && two, `${match.id} must resolve two entrants before scoring`);
    match.scoreOne = 5;
    match.scoreTwo = 3;
    match.winnerRegistrationId = one.registrationId;
  }
  const final = plan.matches.find(match => match.stage === 'final');
  assert(final, 'final must exist');
  const finalOne = resolveKnockoutSlot(final.slotOne, plan.matches);
  const finalTwo = resolveKnockoutSlot(final.slotTwo, plan.matches);
  assert(finalOne && finalTwo, 'finalists must advance automatically');
  final.scoreOne = 6;
  final.scoreTwo = 4;
  final.winnerRegistrationId = finalOne.registrationId;
  const rankings = knockoutRankings(plan);
  assert(rankings[0]?.entrants[0]?.registrationId === finalOne.registrationId, 'champion must rank first');
  assert(rankings[1]?.entrants[0]?.registrationId === finalTwo.registrationId, 'final loser must rank second');
  assert(rankings[2]?.placement === 3 && rankings[2]?.entrants.length === 2, 'semifinal losers must share third place');
  assert(rankings[3]?.placement === 5 && rankings[3]?.entrants.length === 4, 'quarterfinal losers must share fifth place');
});

Deno.test('invalid roster and unsafe random values are rejected', () => {
  let failed = false;
  try { planKnockout(players.slice(0, 1)); } catch { failed = true; }
  assert(failed, 'a one-player roster must be rejected');
  failed = false;
  try { planKnockout([players[0], players[0]]); } catch { failed = true; }
  assert(failed, 'duplicate registration IDs must be rejected');
  failed = false;
  try { planKnockout(players.slice(0, 2), () => 1); } catch { failed = true; }
  assert(failed, 'out-of-range random values must be rejected');
});

Deno.test('power-of-two rosters enter the bracket without artificial byes', () => {
  const four = planKnockout(players.slice(0, 4), seededRandom);
  assert(four.preliminaryCount === 0 && four.byeCount === 0 && four.byeEntrants.length === 0, 'four players should start directly in the four-player round');
  assert(four.matches.filter(match => match.stage === 'R4').length === 2, 'four players should have two semifinals');
  const two = planKnockout(players.slice(0, 2), seededRandom);
  assert(two.preliminaryCount === 0 && two.byeCount === 0, 'two finalists should not be reported as byes');
  assert(two.matches.filter(match => match.stage === 'final').length === 1, 'two players should proceed directly to the final');
});

Deno.test('14- and 16-player Mench draws advance winners and semifinal losers to final and third place', () => {
  for (const count of [14, 16]) {
    const roster = Array.from({ length: count }, (_, index) => ({
      registrationId: `mench-${count}-${index + 1}`,
      displayName: `Mench Player ${index + 1}`,
      platoId: `Mench${index + 1}`,
    }));
    const plan = planKnockout(roster, seededRandom, true);
    const preliminary = count === 14 ? 6 : 0;
    const byes = count === 14 ? 2 : 0;
    assert(plan.preliminaryCount === preliminary, `${count}: preliminary count must be ${preliminary}`);
    assert(plan.byeCount === byes, `${count}: bye count must be ${byes}`);
    assert(plan.matches.length === count, `${count}: single elimination plus placement must have ${count} matches`);
    assert(plan.matches.filter(match => match.stage === 'third_place').length === 1, `${count}: one classification match is required`);

    for (const match of plan.matches.filter(item => item.stage !== 'final' && item.stage !== 'third_place')) {
      const one = resolveKnockoutSlot(match.slotOne, plan.matches);
      const two = resolveKnockoutSlot(match.slotTwo, plan.matches);
      assert(one && two, `${count}: ${match.id} must receive both players after earlier results`);
      match.scoreOne = 2;
      match.scoreTwo = 0;
      match.winnerRegistrationId = one.registrationId;
    }
    const final = plan.matches.find(match => match.stage === 'final');
    const third = plan.matches.find(match => match.stage === 'third_place');
    assert(final && third, `${count}: final and classification must exist`);
    const finalist = resolveKnockoutSlot(final.slotOne, plan.matches);
    const runnerUp = resolveKnockoutSlot(final.slotTwo, plan.matches);
    const bronzeOne = resolveKnockoutSlot(third.slotOne, plan.matches);
    const bronzeTwo = resolveKnockoutSlot(third.slotTwo, plan.matches);
    assert(finalist && runnerUp && bronzeOne && bronzeTwo, `${count}: winners and semifinal losers must advance automatically`);
    assert(bronzeOne.registrationId !== finalist.registrationId && bronzeOne.registrationId !== runnerUp.registrationId, `${count}: a semifinal loser must not advance to the final`);
    final.scoreOne = 4;
    final.scoreTwo = 1;
    final.winnerRegistrationId = finalist.registrationId;
    third.scoreOne = 4;
    third.scoreTwo = 2;
    third.winnerRegistrationId = bronzeOne.registrationId;
    const rankings = knockoutRankings(plan);
    assert(rankings[0]?.entrants[0]?.registrationId === finalist.registrationId, `${count}: final winner must rank first`);
    assert(rankings[1]?.entrants[0]?.registrationId === runnerUp.registrationId, `${count}: final loser must rank second`);
    assert(rankings[2]?.placement === 3 && rankings[2].entrants[0]?.registrationId === bronzeOne.registrationId, `${count}: classification winner must rank third`);
    assert(rankings[3]?.placement === 4 && rankings[3].entrants[0]?.registrationId === bronzeTwo.registrationId, `${count}: classification loser must rank fourth`);
  }
});

Deno.test('Mench match score target is 2 except final and classification at 4', () => {
  assert(isValidMenchMatchResult(MENCH_SERIES_ONE_KNOCKOUT_ID, 'R8', 2, 0), 'ordinary 2-0 result should pass');
  assert(isValidMenchMatchResult(MENCH_SERIES_ONE_KNOCKOUT_ID, 'preliminary', 1, 0) === false, 'ordinary match must reach exactly 2');
  assert(isValidMenchMatchResult(MENCH_SERIES_ONE_KNOCKOUT_ID, 'final', 4, 2), '4-point final result should pass');
  assert(isValidMenchMatchResult(MENCH_SERIES_ONE_KNOCKOUT_ID, 'third_place', 4, 3), '4-point classification result should pass');
  assert(isValidMenchMatchResult(MENCH_SERIES_ONE_KNOCKOUT_ID, 'final', 3, 0) === false, 'final must reach 4');
  assert(isValidMenchMatchResult(MENCH_SERIES_ONE_KNOCKOUT_ID, 'third_place', 4, 4) === false, 'a tied classification result should fail');
  assert(isValidMenchMatchResult('91000000-0000-4000-8000-000000000001', 'final', 6, 4), 'other tournaments keep the general score policy');
  assert(menchPublicBracketEnabled(MENCH_SERIES_ONE_KNOCKOUT_ID, true, true), 'the public draw and chart settings together expose the Mench bracket');
  assert(!menchPublicBracketEnabled(MENCH_SERIES_ONE_KNOCKOUT_ID, false, true), 'hiding the public draw must hide its bracket too');
  assert(!menchPublicBracketEnabled(MENCH_SERIES_ONE_KNOCKOUT_ID, true, false), 'hiding the public chart must hide the bracket');
  assert(menchPublicBracketEnabled('91000000-0000-4000-8000-000000000001', false, true), 'other tournaments keep their independent chart setting');
});
