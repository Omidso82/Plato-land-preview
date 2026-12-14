import assert from 'node:assert/strict';
import test from 'node:test';
import { planKnockout, resolveKnockoutSlot, knockoutRankings } from '../src/tournamentKnockout.ts';
import { isValidMenchMatchResult, menchPublicBracketEnabled, MENCH_SERIES_ONE_KNOCKOUT_ID } from '../src/menchKnockoutRules.ts';
import { getPublicRegistrationStatus } from '../src/tournamentPublicStatus.ts';

let seed = 41;
function seededRandom() {
  seed = (seed * 48271) % 2147483647;
  return (seed - 1) / 2147483646;
}

for (const count of [14, 16]) {
  test(`${count}-player bracket: automatic progression, final, and classification`, () => {
    const roster = Array.from({ length: count }, (_, index) => ({
      registrationId: `mench-${count}-${index + 1}`,
      displayName: `Mench Player ${index + 1}`,
      platoId: `Mench${index + 1}`,
    }));
    const plan = planKnockout(roster, seededRandom, true);
    assert.equal(plan.preliminaryCount, count === 14 ? 6 : 0);
    assert.equal(plan.byeCount, count === 14 ? 2 : 0);
    assert.equal(plan.matches.length, count);
    assert.equal(plan.matches.filter(match => match.stage === 'third_place').length, 1);

    for (const match of plan.matches.filter(item => item.stage !== 'final' && item.stage !== 'third_place')) {
      const one = resolveKnockoutSlot(match.slotOne, plan.matches);
      const two = resolveKnockoutSlot(match.slotTwo, plan.matches);
      assert.ok(one && two, `${match.id} receives players after earlier results`);
      match.scoreOne = 2;
      match.scoreTwo = 0;
      match.winnerRegistrationId = one.registrationId;
    }
    const final = plan.matches.find(match => match.stage === 'final');
    const third = plan.matches.find(match => match.stage === 'third_place');
    const finalist = resolveKnockoutSlot(final.slotOne, plan.matches);
    const runnerUp = resolveKnockoutSlot(final.slotTwo, plan.matches);
    const bronze = resolveKnockoutSlot(third.slotOne, plan.matches);
    const fourth = resolveKnockoutSlot(third.slotTwo, plan.matches);
    assert.ok(finalist && runnerUp && bronze && fourth);
    assert.notEqual(bronze.registrationId, finalist.registrationId);
    assert.notEqual(bronze.registrationId, runnerUp.registrationId);
    final.scoreOne = 4;
    final.scoreTwo = 1;
    final.winnerRegistrationId = finalist.registrationId;
    third.scoreOne = 4;
    third.scoreTwo = 2;
    third.winnerRegistrationId = bronze.registrationId;
    const rankings = knockoutRankings(plan);
    assert.equal(rankings[0].entrants[0].registrationId, finalist.registrationId);
    assert.equal(rankings[1].entrants[0].registrationId, runnerUp.registrationId);
    assert.equal(rankings[2].placement, 3);
    assert.equal(rankings[2].entrants[0].registrationId, bronze.registrationId);
    assert.equal(rankings[3].placement, 4);
    assert.equal(rankings[3].entrants[0].registrationId, fourth.registrationId);
  });
}

test('score targets are exactly two points normally and four in final or classification', () => {
  assert.equal(isValidMenchMatchResult(MENCH_SERIES_ONE_KNOCKOUT_ID, 'R8', 2, 0), true);
  assert.equal(isValidMenchMatchResult(MENCH_SERIES_ONE_KNOCKOUT_ID, 'preliminary', 1, 0), false);
  assert.equal(isValidMenchMatchResult(MENCH_SERIES_ONE_KNOCKOUT_ID, 'final', 4, 2), true);
  assert.equal(isValidMenchMatchResult(MENCH_SERIES_ONE_KNOCKOUT_ID, 'third_place', 4, 3), true);
  assert.equal(isValidMenchMatchResult(MENCH_SERIES_ONE_KNOCKOUT_ID, 'final', 3, 0), false);
  assert.equal(isValidMenchMatchResult(MENCH_SERIES_ONE_KNOCKOUT_ID, 'third_place', 4, 4), false);
  assert.equal(isValidMenchMatchResult('91000000-0000-4000-8000-000000000001', 'final', 6, 4), true);
  assert.equal(menchPublicBracketEnabled(MENCH_SERIES_ONE_KNOCKOUT_ID, true, true), true);
  assert.equal(menchPublicBracketEnabled(MENCH_SERIES_ONE_KNOCKOUT_ID, false, true), false);
  assert.equal(menchPublicBracketEnabled(MENCH_SERIES_ONE_KNOCKOUT_ID, true, false), false);
  assert.equal(menchPublicBracketEnabled('91000000-0000-4000-8000-000000000001', false, true), true);
});

test('public tournament status changes to ended when registration deadline passes', () => {
  const tournament = {
    published: true,
    registrationEnabled: true,
    status: 'بسته',
    registrationStartsAt: '2026-12-14T10:00:00.000Z',
    registrationEndsAt: '2026-12-14T12:00:00.000Z',
  };
  assert.equal(getPublicRegistrationStatus(tournament, Date.parse('2026-12-14T11:00:00.000Z')), 'ثبت‌نام باز');
  assert.equal(getPublicRegistrationStatus(tournament, Date.parse('2026-12-14T12:00:00.000Z')), 'ثبت‌نام پایان یافته');
  assert.equal(getPublicRegistrationStatus(tournament, Date.parse('2026-12-14T09:00:00.000Z')), 'ثبت‌نام به‌زودی');
});
