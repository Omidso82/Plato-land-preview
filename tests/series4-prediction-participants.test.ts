import test from 'node:test';
import assert from 'node:assert/strict';
import {actualOption,scoreOptions} from '../src/exactScore.ts';
import {resolveSeries4PredictionParticipants,series4ExactScoringParticipants,series4PredictionParticipantId} from '../src/series4PredictionParticipants.ts';

const bracket={
 firstRound:[
  {id:'R16-1',a:{plato_id:'E1'},b:{plato_id:'D2'}},
  {id:'R16-2',a:{plato_id:'F1'},b:{plato_id:'G1'}},
  {id:'R16-3',a:{plato_id:'H1'},b:{plato_id:'A2'}},
  {id:'R16-4',a:{plato_id:'B2'},b:{plato_id:'C2'}},
  {id:'R16-5',a:{plato_id:'A1'},b:{plato_id:'B1'}},
  {id:'R16-6',a:{plato_id:'C1'},b:{plato_id:'D1'}},
  {id:'R16-7',a:{plato_id:'E2'},b:{plato_id:'F2'}},
  {id:'R16-8',a:{plato_id:'G2'},b:{plato_id:'H2'}},
 ],
 laterRounds:[
  [{id:'R8-1',fromA:'R16-1',fromB:'R16-2'},{id:'R8-2',fromA:'R16-3',fromB:'R16-4'},{id:'R8-3',fromA:'R16-5',fromB:'R16-6'},{id:'R8-4',fromA:'R16-7',fromB:'R16-8'}],
  [{id:'R4-1',fromA:'R8-1',fromB:'R8-2'},{id:'R4-2',fromA:'R8-3',fromB:'R8-4'}],
  [{id:'R2-1',fromA:'R4-1',fromB:'R4-2'}],
 ],
 thirdPlace:{id:'THIRD-1',fromA:'R4-1',fromB:'R4-2'},
 resolvedSlots:{E1:'_Rz_',D2:'ghashang',F1:'F_player',G1:'G_player',H1:'H_player',A2:'A_player',B2:'B_player',C2:'C_player',A1:'A1_player',B1:'B1_player',C1:'C1_player',D1:'D1_player',E2:'E2_player',F2:'F2_player',G2:'G2_player',H2:'H2_player'},
};
const scores=[
 {match_id:'R16-1',score_a:5,score_b:0},{match_id:'R16-2',score_a:5,score_b:1},
 {match_id:'R16-3',score_a:5,score_b:2},{match_id:'R16-4',score_a:5,score_b:3},
 {match_id:'R16-5',score_a:5,score_b:0},{match_id:'R16-6',score_a:5,score_b:1},
 {match_id:'R16-7',score_a:5,score_b:2},{match_id:'R16-8',score_a:5,score_b:3},
 {match_id:'R8-1',score_a:5,score_b:0},{match_id:'R8-2',score_a:0,score_b:5},
 {match_id:'R8-3',score_a:5,score_b:0},{match_id:'R8-4',score_a:0,score_b:5},
 {match_id:'R4-1',score_a:5,score_b:0},{match_id:'R4-2',score_a:5,score_b:1},
];

test('resolves every available knockout round, final and third-place participants from official resolvedSlots',()=>{
 const matches=resolveSeries4PredictionParticipants(bracket,scores);
 assert.deepEqual(matches.get('R16-1'),['_Rz_','ghashang']);
 assert.deepEqual(matches.get('R8-1'),['_Rz_','F_player']);
 assert.deepEqual(matches.get('R4-1'),['_Rz_','B_player']);
 assert.deepEqual(matches.get('R2-1'),['_Rz_','A1_player']);
 assert.deepEqual(matches.get('THIRD-1'),['B_player','G2_player']);
});

test('does not expose unresolved slot tokens as selectable participants',()=>{
 const unresolved={...bracket,resolvedSlots:{E1:'_Rz_'}};
 const matches=resolveSeries4PredictionParticipants(unresolved,[]);
 assert.deepEqual(matches.get('R16-1'),['_Rz_',null]);
 assert.deepEqual(matches.get('R2-1'),[null,null]);
});

test('new exact-score options use actual IDs and calculate against the same final participants',()=>{
 const players=['_Rz_','F_player'] as [string,string];
 const config={players,target:5};
 assert.ok(scoreOptions(config).includes('_Rz_ | 5-0'));
 assert.equal(actualOption(config,players,5,0),'_Rz_ | 5-0');
});

test('legacy exact-score campaigns keep scoring when their saved players are slot tokens',()=>{
 const aliases=new Map([['e1','_Rz_'],['d2','ghashang']]);
 const configured=['E1','D2'] as [string,string];
 const actual=['_Rz_','ghashang'] as [string,string];
 const participants=series4ExactScoringParticipants(actual,configured,aliases);
 assert.deepEqual(participants,['e1','d2']);
 assert.equal(actualOption({players:configured,target:5},participants,5,0),'E1 | 5-0');
});

test('legacy winner selections translate from saved slot tokens without changing responses',()=>{
 const aliases=new Map([['e1','_Rz_']]);
 assert.equal(series4PredictionParticipantId('E1',aliases),'_Rz_');
});
