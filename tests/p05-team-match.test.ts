import { assertEquals,assertThrows } from 'jsr:@std/assert';
import { aggregateTeamMatch } from '../src/teamMatch.ts';

const first=['A1','A2'], second=['B1','B2'];
const legs=first.flatMap(a=>second.map(b=>({first:a,second:b,scores:[2,1] as const})));
const matrix={size:2,mode:'member_matrix',aggregation:'total_score',member_score_max:3,roster_changes:'locked'} as const;
Deno.test('two-person teams aggregate four member matches under the approved rule',()=>{
  assertEquals(aggregateTeamMatch(matrix,first,second,legs),[8,4]);
  assertEquals(aggregateTeamMatch({...matrix,aggregation:'wins'},first,second,legs),[4,0]);
  assertThrows(()=>aggregateTeamMatch(matrix,first,second,[...legs.slice(1),legs[1]]));
  assertThrows(()=>aggregateTeamMatch(matrix,first,['A2','B2'],legs));
  assertThrows(()=>aggregateTeamMatch(matrix,first,second,legs.slice(1)));
});

Deno.test('member absence follows the explicit awarded score',()=>{
  const withAbsence=[{first:'A1',second:'B1',forfeitWinner:1 as const},...legs.slice(1)];
  assertThrows(()=>aggregateTeamMatch(matrix,first,second,withAbsence));
  assertEquals(aggregateTeamMatch({...matrix,member_forfeit_score:[3,0]},first,second,withAbsence),[6,6]);
});
