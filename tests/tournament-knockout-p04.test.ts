import { assertEquals, assertThrows } from 'jsr:@std/assert';
import { applyKnockoutDecision, planKnockout, resolveKnockoutSlot } from '../src/tournamentKnockout.ts';
import { readTournamentRules, type ScoreRule, type TournamentRulesV1 } from '../src/tournamentRules.ts';
import fixture from './p02-rules-cases.json' with { type: 'json' };

const base = readTournamentRules(fixture.base)!;
const score = base.knockout.score;
const roster = (size:number) => Array.from({length:size}, (_,i) => ({registrationId:'r'+i,displayName:'Player '+i,platoId:'p'+i}));
const menchRule = (points:number): ScoreRule => ({ ...score, min:0,max:points,winner_min:points,loser_max:points-1 });
const mench: TournamentRulesV1 = { ...base, knockout: { ...base.knockout, score:menchRule(2),
  stage_scores:{ final:menchRule(4), third_place:menchRule(4) } } };
for (const [size, preliminary, byes] of [[15,7,1],[16,0,0],[24,8,8]]) {
  Deno.test(`Mench ${size}: rounds, BYE and stage score rules`, () => {
    let plan = planKnockout(roster(size), () => 0.4, true);
    assertEquals([plan.preliminaryCount, plan.byeCount, plan.matches.length], [preliminary,byes,size]);
    const first = plan.matches[0];
    assertThrows(() => applyKnockoutDecision(plan, first.id, mench, {kind:'score',scores:[4,0]}));
    for (const match of plan.matches) {
      if (['final','third_place'].includes(match.stage)) {
        assertThrows(() => applyKnockoutDecision(plan,match.id,mench,{kind:'score',scores:[2,0]}));
        plan = applyKnockoutDecision(plan,match.id,mench,{kind:'score',scores:[4,0]});
      } else plan = applyKnockoutDecision(plan,match.id,mench,{kind:'score',scores:[2,0]});
    }
    const bronze = plan.matches.find(match=>match.stage==='third_place')!;
    const semifinal = plan.matches.find(match=>match.stage==='R4')!;
    assertEquals(bronze.slotOne.kind,'loser');
    assertEquals(resolveKnockoutSlot(bronze.slotOne,plan.matches)?.registrationId === semifinal.winnerRegistrationId,false);
  });
}

Deno.test('backgammon, forfeit and football keep distinct decision types', () => {
  const plan = planKnockout(roster(16), () => 0.4);
  const first = plan.matches[0];
  const backgammon = { ...base, knockout: { ...base.knockout, stage_scores: {} } };
  for (const scores of [[5,0],[6,4],[7,4]] as const) {
    const result = applyKnockoutDecision(plan,first.id,backgammon,{kind:'score',scores}).matches[0];
    assertEquals<readonly (number | null)[]>([result.scoreOne,result.scoreTwo],scores);
  }
  const withForfeit: TournamentRulesV1 = { ...backgammon, knockout: { ...backgammon.knockout, score: {
    ...score,no_show:'forfeit',forfeit_score:[5,0],
  } } };
  assertEquals(applyKnockoutDecision(plan,first.id,withForfeit,{kind:'forfeit',winner:1}).matches[0].scoreTwo,5);
  const football: TournamentRulesV1 = { ...backgammon, game_code:'football', knockout: { ...backgammon.knockout, score: {
    ...score,allow_draw:true,winner_method:'tiebreak',winner_min:1,loser_max:7,
  } } };
  const out = applyKnockoutDecision(plan,first.id,football,{kind:'score',scores:[1,1],tiebreak:[3,4]}).matches[0];
  assertEquals([out.scoreOne,out.scoreTwo,out.winnerRegistrationId],[1,1,resolveKnockoutSlot(first.slotTwo,plan.matches)?.registrationId]);
  assertThrows(()=>applyKnockoutDecision(plan,first.id,football,{kind:'score',scores:[1,1]}));
});

Deno.test('duplicate results and incompatible corrections fail without clearing downstream history', () => {
  const initial = planKnockout(roster(4), () => 0.4, true);
  let plan = initial;
  for (const match of plan.matches) plan = applyKnockoutDecision(plan,match.id,mench,
    {kind:'score',scores:[match.stage==='R4'?2:4,0]});
  const first = plan.matches[0];
  assertThrows(()=>applyKnockoutDecision(plan,first.id,mench,{kind:'score',scores:[2,0]},'duplicate'));
  assertThrows(()=>applyKnockoutDecision(plan,first.id,mench,{kind:'score',scores:[0,2]},'would change slots'));
  assertEquals(applyKnockoutDecision(plan,first.id,mench,{kind:'score',scores:[2,1]},'same winner').matches[0].scoreTwo,1);
  const noDownstream = applyKnockoutDecision(initial,first.id,mench,{kind:'score',scores:[2,0]});
  assertEquals(applyKnockoutDecision(noDownstream,first.id,mench,{kind:'score',scores:[0,2]},'correct side').matches[0].scoreTwo,2);
});
