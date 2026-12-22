import { applyKnockoutDecision, planKnockout, resolveKnockoutSlot, knockoutRankings, type KnockoutEntrant } from '../src/tournamentKnockout.ts';
import { tournamentRulePreset, withThirdPlacePrize } from '../src/tournamentRulePresets.ts';
import { readTournamentRules } from '../src/tournamentRules.ts';
import { publicTournamentStatus } from '../src/publicTournamentStatus.ts';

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

Deno.test('14- and 16-player Mench brackets include automatic promotion, final and third-place rankings', () => {
  for (const count of [14, 16]) {
    const plan = planKnockout(players.slice(0, count), seededRandom, true);
    assert(plan.entrantCount === count, `expected ${count} entrants`);
    assert(plan.matches.filter(match => match.stage === 'third_place').length === 1, 'two semifinal losers must have one third-place match');
    assert(plan.matches.filter(match => match.stage === 'final').length === 1, 'the bracket must have exactly one final');
    assert(plan.matches.filter(match => match.stage === 'R4').length === 2, 'the bracket must have two semifinals');
    for (const match of plan.matches.filter(item => item.stage !== 'final' && item.stage !== 'third_place')) {
      const one = resolveKnockoutSlot(match.slotOne, plan.matches);
      const two = resolveKnockoutSlot(match.slotTwo, plan.matches);
      assert(one && two, `${match.id} must receive players from its previous round`);
      match.scoreOne = 2;
      match.scoreTwo = 1;
      match.winnerRegistrationId = one.registrationId;
    }
    const final = plan.matches.find(match => match.stage === 'final')!;
    const finalists = [resolveKnockoutSlot(final.slotOne, plan.matches), resolveKnockoutSlot(final.slotTwo, plan.matches)];
    assert(finalists[0] && finalists[1], 'both semifinal winners must advance to the final');
    final.scoreOne = 4;
    final.scoreTwo = 3;
    final.winnerRegistrationId = finalists[0].registrationId;
    const bronze = plan.matches.find(match => match.stage === 'third_place')!;
    const thirdPlacePlayers = [resolveKnockoutSlot(bronze.slotOne, plan.matches), resolveKnockoutSlot(bronze.slotTwo, plan.matches)];
    assert(thirdPlacePlayers[0] && thirdPlacePlayers[1], 'both semifinal losers must advance to the third-place match');
    assert(thirdPlacePlayers[0].registrationId !== thirdPlacePlayers[1].registrationId, 'third-place players must be distinct');
    bronze.scoreOne = 4;
    bronze.scoreTwo = 2;
    bronze.winnerRegistrationId = thirdPlacePlayers[0].registrationId;
    const rankings = knockoutRankings(plan);
    assert(rankings[0]?.entrants[0]?.registrationId === finalists[0].registrationId, 'final winner must rank first');
    assert(rankings[1]?.entrants[0]?.registrationId === finalists[1].registrationId, 'final loser must rank second');
    assert(rankings[2]?.entrants[0]?.registrationId === thirdPlacePlayers[0].registrationId, 'third-place winner must rank third');
    assert(rankings[3]?.entrants[0]?.registrationId === thirdPlacePlayers[1].registrationId, 'third-place loser must rank fourth');
  }
});

Deno.test('public tournament status distinguishes open, not-started, ended and closed registration', () => {
  const now = Date.now();
  const base = { status: 'بسته', published: true, registrationEnabled: true };
  assert(publicTournamentStatus(base, now) === 'ثبت‌نام باز', 'open registration should be explicit');
  assert(publicTournamentStatus({ ...base, registrationStartsAt: new Date(now + 60000).toISOString() }, now) === 'ثبت‌نام هنوز آغاز نشده', 'future registration should be labeled not started');
  assert(publicTournamentStatus({ ...base, registrationEndsAt: new Date(now - 60000).toISOString() }, now) === 'ثبت‌نام پایان یافته', 'expired registration should be labeled ended');
  assert(publicTournamentStatus({ ...base, registrationEnabled: false }, now) === 'ثبت‌نام بسته', 'manually closed registration should be labeled closed');
});

Deno.test('Monster draft defaults to direct elimination and one decisive win', () => {
  const rules = readTournamentRules(tournamentRulePreset('monster'));
  assert(rules?.game_code === 'monster' && rules.format === 'knockout_only' && rules.capacity_unit === 'players', 'valid Monster rules');
  assert(rules.group === undefined && !rules.knockout.third_place, 'no extra group or third-place match');
  const roster = Array.from({length:32}, (_, i) => ({registrationId:'monster-'+i,displayName:'Player '+i,platoId:'Player'+i}));
  const plan = planKnockout(roster, seededRandom, rules.knockout.third_place);
  assert(plan.matches.length===31 && plan.byeCount===0, '32 players require 31 knockout matches');
  const first = plan.matches[0];
  const a = resolveKnockoutSlot(first.slotOne, plan.matches);
  const b = resolveKnockoutSlot(first.slotTwo, plan.matches);
  assert(a && b, 'resolved starting players');
  for (const [scores,winner] of [[[1,0],a],[[0,1],b]] as const) {
    const updated = applyKnockoutDecision(plan,first.id,rules,{kind:'score',scores});
    assert(updated.matches.find(match=>match.id===first.id)?.winnerRegistrationId===winner.registrationId,'winner must advance');
  }
  for (const scores of [[0,0],[1,1],[2,0]] as const) {
    let rejected = false;
    try { applyKnockoutDecision(plan,first.id,rules,{kind:'score',scores}); } catch { rejected=true; }
    assert(rejected,'invalid Monster score must be rejected');
  }
});

Deno.test('CM122 champion-only 20-player Domino has 19 fixtures and automatically advances every official winner',()=>{
  const preset=tournamentRulePreset('domino')!;
  const {group,...rest}=preset;
  const rules=withThirdPlacePrize({...rest,format:'knockout_only'},'none')!;
  assert(!rules.knockout.third_place,'No third prize means no third-place match');
  assert(!withThirdPlacePrize(rules,''),'Prize decision must be explicit');
  assert(withThirdPlacePrize(rules,'awarded')?.knockout.third_place===true,'Third prize can enable the playoff');
  let plan=planKnockout(players.slice(0,20),seededRandom,rules.knockout.third_place);
  assert(plan.matches.length===19&&!plan.matches.some(m=>m.stage==='third_place'),'Champion-only fixtures');
  assert(plan.preliminaryCount===4&&plan.byeCount===12,'20-player preliminary and byes');
  let results=0,links=0;
  for(const stage of ['preliminary','R16','R8','R4','final']){
    for(const match of plan.matches.filter(m=>m.stage===stage)){
      const a=resolveKnockoutSlot(match.slotOne,plan.matches),b=resolveKnockoutSlot(match.slotTwo,plan.matches);
      assert(a&&b,'Both entrants resolve automatically');
      const winner=results%2===0?a:b;
      plan=applyKnockoutDecision(plan,match.id,rules,{kind:'score',scores:results%2===0?[1,0]:[0,1]});
      assert(plan.matches.find(m=>m.id===match.id)?.winnerRegistrationId===winner.registrationId,'Stored winner');
      for(const next of plan.matches)for(const slot of [next.slotOne,next.slotTwo])if(slot.kind==='winner'&&slot.matchId===match.id){
        assert(resolveKnockoutSlot(slot,plan.matches)?.registrationId===winner.registrationId,'Automatic downstream winner');links++;
      }
      results++;
    }
  }
  assert(results===19&&links===18,'All results and winner links checked');
  assert(Boolean(plan.matches.find(m=>m.stage==='final')?.winnerRegistrationId),'Champion resolved');
});
