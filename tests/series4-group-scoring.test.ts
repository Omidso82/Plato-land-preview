import { calculateSeries4GroupStandings, parseSeries4GroupScore, type Series4GroupScoreRow } from '../src/series4GroupScoring.ts';

Deno.test('all 30 valid Series 4 group scores are accepted in either player order', () => {
  const valid: Array<[string, string]> = [];
  for (const winner of [5, 6, 7]) for (let loser = 0; loser <= 4; loser++) {
    valid.push([String(winner), String(loser)], [String(loser), String(winner)]);
  }
  if (valid.length !== 30) throw new Error(`expected 30 cases, received ${valid.length}`);
  for (const [a, b] of valid) {
    const result = parseSeries4GroupScore(a, b);
    if (!result.valid || result.scoreA !== Number(a) || result.scoreB !== Number(b)) throw new Error(`rejected valid result ${a}-${b}`);
  }
});

Deno.test('invalid boundaries, ties, malformed and unsafe integer inputs are rejected', () => {
  const invalid: Array<[string, string]> = [
    ['0','0'],['4','4'],['5','5'],['6','6'],['7','7'],['8','0'],['0','8'],['8','4'],['4','8'],
    ['4','3'],['3','4'],['4','5'],['5','4'],['6','5'],['5','6'],['7','4.5'],['-1','5'],['5','-1'],
    ['','5'],['5',''],['abc','5'],['5','abc'],['9007199254740992','0'],
  ];
  for (const [a, b] of invalid) if (parseSeries4GroupScore(a, b).valid) throw new Error(`accepted invalid result ${a}-${b}`);
});

Deno.test('standings preserve points, set differential, order and no-show accounting', () => {
  const rows: Series4GroupScoreRow[] = [
    {group_name:'A',player_a_plato_id:'Alpha',player_b_plato_id:'Beta',result_status:'completed',score_a:7,score_b:3},
    {group_name:'A',player_a_plato_id:'Gamma',player_b_plato_id:'Alpha',result_status:'completed',score_a:2,score_b:5},
    {group_name:'A',player_a_plato_id:'Gamma',player_b_plato_id:'Beta',result_status:'completed',score_a:6,score_b:4},
    {group_name:'A',player_a_plato_id:'Alpha',player_b_plato_id:'Delta',result_status:'double_no_show',score_a:null,score_b:null},
    {group_name:'A',player_a_plato_id:'Beta',player_b_plato_id:'Delta',result_status:'pending',score_a:null,score_b:null},
  ];
  const standings = calculateSeries4GroupStandings(rows, 'A');
  const expected = [
    ['Alpha',2,1,1,6,12,5,7,1],
    ['Gamma',2,1,1,3,8,9,-1,2],
    ['Beta',2,0,2,0,7,13,-6,3],
    ['Delta',1,0,0,0,0,0,0,4],
  ];
  if (JSON.stringify(standings.map(p=>[p.plato_id,p.played,p.wins,p.losses,p.points,p.setsFor,p.setsAgainst,p.diff,p.rank])) !== JSON.stringify(expected)) {
    throw new Error(`unexpected standings: ${JSON.stringify(standings)}`);
  }
});
