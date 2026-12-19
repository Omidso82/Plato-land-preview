import assert from 'node:assert/strict';
import test from 'node:test';
import {
  drawFootballGroups, footballDrawAllowed, footballFixtures, parseFootballResult,
  rankFootballGroup, validSeed, winRate,
} from '../src/footballS1.ts';

const players = ['A', 'B', 'C', 'D'].map(id => ({ id }));
const fixtures = footballFixtures(players);
const resultsFor = scores => Object.fromEntries(fixtures.flatMap(({ key }, index) =>
  scores[index] ? [[key, parseFootballResult(...scores[index])]] : []));

test('draw requires closed registration, two entrants and no existing results', () => {
  assert.equal(footballDrawAllowed(false, 8, false), false);
  assert.equal(footballDrawAllowed(true, 1, false), false);
  assert.equal(footballDrawAllowed(true, 8, true), false);
  assert.equal(footballDrawAllowed(true, 8, false), true);
  const roster = Array.from({ length: 10 }, (_, index) => ({ id: String(index) }));
  const groups = drawFootballGroups(roster, pot => pot.reverse());
  assert.deepEqual(groups.map(group => group.players.length), [4, 3, 3]);
  assert.deepEqual(groups.flatMap(group => group.players).map(player => player.id).sort(), roster.map(player => player.id));
});

test('win percentage uses games played and leaves missing history unranked', () => {
  assert.ok(winRate({ wins: 3, played: 4 }) > winRate({ wins: 5, played: 10 }));
  assert.equal(winRate({ wins: 0, played: 0 }), null);
  assert.equal(winRate({ wins: 0, played: 3 }), 0);
  assert.equal(validSeed({ wins: 4, played: 3 }), false);
  assert.equal(validSeed({ wins: 1.5, played: 3 }), false);
});

test('0–0 counts as a draw and incomplete groups do not qualify anyone', () => {
  assert.deepEqual(parseFootballResult('0', '0'), { home: 0, away: 0 });
  for (const invalid of ['', '-1', '1.5', '9007199254740992']) assert.equal(parseFootballResult(invalid, '0'), null);
  const table = rankFootballGroup(players, resultsFor([['0', '0']]));
  assert.equal(table.complete, false);
  assert.deepEqual(table.qualifiers, []);
  assert.deepEqual(table.rows.slice(0, 2).map(row => [row.points, row.drawn]), [[1, 1], [1, 1]]);
});

test('rank by goal difference and goals scored before head-to-head', () => {
  const betterDifference = rankFootballGroup(players, resultsFor([
    ['1', '0'], ['0', '2'], ['1', '1'], ['2', '1'], ['0', '0'], ['2', '0'],
  ]));
  assert.deepEqual(betterDifference.qualifiers.map(player => player.id), ['C', 'B']);
  const betterGoals = rankFootballGroup(players, resultsFor([
    ['1', '0'], ['0', '1'], ['1', '1'], ['3', '2'], ['0', '0'], ['2', '0'],
  ]));
  assert.deepEqual(betterGoals.qualifiers.map(player => player.id), ['C', 'B']);
});

test('head-to-head resolves matching points, difference and goals', () => {
  const table = rankFootballGroup(players, resultsFor([
    ['1', '0'], ['0', '1'], ['1', '1'], ['2', '1'], ['0', '0'], ['2', '0'],
  ]));
  assert.deepEqual(table.qualifiers.map(player => player.id), ['C', 'A']);
  assert.deepEqual(table.rows.slice(1, 3).map(row => [row.points, row.goals, row.goals - row.conceded]), [[4, 2, 0], [4, 2, 0]]);
});

test('complete but unresolved cutoff does not advance by input order', () => {
  const table = rankFootballGroup(players, resultsFor(fixtures.map(() => ['0', '0'])));
  assert.equal(table.complete, true);
  assert.equal(table.cutoffTie, true);
  assert.deepEqual(table.qualifiers, []);
  assert.deepEqual(table.rows.map(row => row.rank), [1, 1, 1, 1]);
});
