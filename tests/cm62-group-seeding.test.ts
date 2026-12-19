import { assertEquals } from 'jsr:@std/assert';
import { rankSeedCandidates, seedPotNumber, seedWinRate, validSeedOrder, validSeedStats, type SeedStats } from '../src/tournamentSeeding.ts';
const players=['A','B','C','D','E','F'].map(player_id=>({player_id,display_name:player_id,plato_id:player_id}));
const stats:SeedStats[]=[
 {player_id:'A',games_played:10,games_won:8},
 {player_id:'B',games_played:100,games_won:76},
 {player_id:'C',games_played:20,games_won:16},
 {player_id:'D',games_played:200,games_won:70},
 {player_id:'E',games_played:0,games_won:0},
 {player_id:'F',games_played:null,games_won:null},
];
Deno.test('all three ranking metrics, prior win-rate tiebreak and missing data',()=>{
 assertEquals(rankSeedCandidates(players,stats,'win_rate'),['A','C','B','D','E','F']);
 assertEquals(rankSeedCandidates(players,stats,'wins'),['B','D','C','A','E','F']);
 assertEquals(rankSeedCandidates(players,stats,'games'),['D','B','C','A','E','F']);
 assertEquals(seedWinRate(stats[0]),0.8);
 assertEquals(seedWinRate(stats[4]),null);
 assertEquals(seedWinRate(stats[5]),null);
});
Deno.test('reject inconsistent and noninteger stats; zero and absent allowed',()=>{
 for(const [games_played,games_won] of [[5,6],[-1,0],[1.5,1],[null,1],[5,null],[1000000001,1],[NaN,0]]){
   assertEquals(validSeedStats({player_id:'X',games_played,games_won}),false);
 }
 assertEquals(stats.every(validSeedStats),true);
 assertEquals(validSeedOrder(['A','B'],players.slice(0,2)),true);
 assertEquals(validSeedOrder(['A','A'],players.slice(0,2)),false);
 assertEquals(validSeedOrder(['A','X'],players.slice(0,2)),false);
 assertEquals(validSeedOrder(['A','B'],[players[0],players[0]]),false);
});
Deno.test('pots match actual entrant count, never configured capacity',()=>{
 assertEquals(Array.from({length:32},(_,i)=>seedPotNumber(i,32,4)),Array.from({length:32},(_,i)=>Math.floor(i/8)+1));
 assertEquals(Array.from({length:19},(_,i)=>seedPotNumber(i,19,4)),Array.from({length:19},(_,i)=>Math.floor(i/5)+1));
});
