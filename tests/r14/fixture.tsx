import React from 'react';
import {createRoot} from 'react-dom/client';
import Diagram from '../../src/PublicKnockoutDiagram';
import type {PublicBracket} from '../../src/PublicTournamentKnockout';
import {planKnockout,resolveKnockoutSlot,type KnockoutEntrant} from '../../src/tournamentKnockout';
import '../../src/vazirmatn-local.css';

const count=Number(new URLSearchParams(location.search).get('n')||24);
const entrants=Array.from({length:count},(_,index)=>({
  registrationId:'REG-'+(index+1),
  displayName:index%2?'بازیکن نمونه '+(index+1):'Synthetic Player '+(index+1),
  platoId:'TEST'+(index+1),
}));
const plan=planKnockout(entrants,()=>.75,true);
const publicPlayer=(player:KnockoutEntrant|null)=>player?{display_name:player.displayName,plato_id:player.platoId}:null;
const matches:PublicBracket['matches']=plan.matches.map(match=>{
  const slots=[match.slotOne,match.slotTwo];
  const [first,second]=slots.map(slot=>resolveKnockoutSlot(slot,plan.matches));
  if(!['final','third_place'].includes(match.stage)&&first&&second){
    match.scoreOne=5;match.scoreTwo=0;match.winnerRegistrationId=first.registrationId;
  }
  return {
    key:match.id,round:match.round,stage:match.stage,
    feeders:slots.map(slot=>slot.kind==='entrant'?null:{match_key:slot.matchId,outcome:slot.kind}),
    player_one:publicPlayer(first),player_two:publicPlayer(second),
    score_one:match.scoreOne,score_two:match.scoreTwo,winner_plato_id:match.winnerRegistrationId?first?.platoId??null:null,
  };
});
const bracket:PublicBracket={
  matches,bye_entrants:plan.byeEntrants.map(player=>publicPlayer(player)!),
  entrant_count:count,main_round_size:plan.mainRoundSize,preliminary_count:plan.preliminaryCount,bye_count:plan.byeCount,
};
const root=document.getElementById('root')!;
root.dataset.roster=entrants.map(entrant=>entrant.platoId).join(',');
root.dataset.byes=plan.byeEntrants.map(entrant=>entrant.platoId).join(',');
createRoot(root).render(<main style={{maxWidth:'100%',padding:8,boxSizing:'border-box'}}><Diagram bracket={bracket}/></main>);
