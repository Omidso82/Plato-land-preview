import type {PublicData} from './Series4PublicDashboard';

const groups = 'ABCDEFGH'.split('');
const player = (group: string, rank: number) => `TEST-${group}${rank}`;

const groupFixtures = groups.flatMap((group, groupIndex) => {
  const pairs: [number, number][] = [[1, 2], [3, 4], [1, 3], [2, 4], [1, 4], [2, 3]];
  return pairs.map(([left, right], matchIndex) => {
    const winnerIsLeft = (groupIndex + matchIndex) % 2 === 0;
    const winnerScore = 5 + ((groupIndex + matchIndex) % 3);
    const loserScore = (groupIndex + matchIndex) % 5;
    return {
      match_id: `TEST-${group}-${matchIndex + 1}`,
      match_date: `2026-12-0${1 + Math.floor(matchIndex / 2)}`,
      round_no: Math.floor(matchIndex / 2) + 1,
      group_name: group,
      match_no: matchIndex + 1,
      player_a_plato_id: player(group, left),
      player_b_plato_id: player(group, right),
      result_status: 'completed' as const,
      score_a: winnerIsLeft ? winnerScore : loserScore,
      score_b: winnerIsLeft ? loserScore : winnerScore,
    };
  });
});

const groupsData = groups.map(name => ({name, players: [1, 2, 3, 4].map(rank => ({plato_id: player(name, rank)}))}));
const slots = Object.fromEntries(groups.flatMap(group => [1, 2].map(rank => [`${group}${rank}`, player(group, rank)])));
const slot = (group: string, rank: number) => ({plato_id: player(group, rank), group, rank, label: `${group}${rank}`});
const firstRound = Array.from({length: 8}, (_, index) => {
  const groupA = groups[(index * 2) % 8];
  const groupB = groups[(index * 2 + 1) % 8];
  return {id: `R16-${index + 1}`, a: slot(groupA, 1), b: slot(groupB, 2)};
});
const laterRounds = [
  Array.from({length: 4}, (_, index) => ({id: `R8-${index + 1}`, fromA: `R16-${index * 2 + 1}`, fromB: `R16-${index * 2 + 2}`})),
  [{id: 'R4-1', fromA: 'R8-1', fromB: 'R8-2'}, {id: 'R4-2', fromA: 'R8-3', fromB: 'R8-4'}],
  [{id: 'R2-1', fromA: 'R4-1', fromB: 'R4-2'}],
];
const scores = [
  ...firstRound.map((match, index) => ({match_id: match.id, score_a: 5 + index % 3, score_b: index % 5})),
  ...laterRounds.flatMap((round, roundIndex) => round.map((match, index) => ({match_id: match.id, score_a: 5 + (roundIndex + index) % 3, score_b: (roundIndex + index) % 5}))),
  {match_id: 'THIRD-1', score_a: 6, score_b: 3},
];

export const work10Series4Fixture: PublicData = {
  active: true,
  groups: groupsData,
  fixtures: groupFixtures,
  bracket: {mode: 'saved', resolvedSlots: slots, firstRound, laterRounds, thirdPlace: {id: 'THIRD-1', fromA: 'R4-1', fromB: 'R4-2'}},
  scores,
  schedule: {dates: {R16: '2026-12-04', R8: '2026-12-05', R4: '2026-12-06', THIRD: '2026-12-07', R2: '2026-12-07'}},
};
