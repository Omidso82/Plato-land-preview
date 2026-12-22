import React from 'react';
import {createRoot} from 'react-dom/client';
import Diagram from '../../src/PublicKnockoutDiagram';
import type {PublicBracket} from '../../src/PublicTournamentKnockout';
import {planKnockout,resolveKnockoutSlot,type KnockoutEntrant} from '../../src/tournamentKnockout';
import '../../src/vazirmatn-local.css';
import '../../src/tournamentPublication.css';

const params=new URLSearchParams(location.search);
const publication=params.has('publication');
const count=Number(params.get('n')||24);
const entrants=Array.from({length:count},(_,index)=>({
  registrationId:'REG-'+(index+1),
  displayName:['بازیکن نمونه با نام طولانی','Synthetic Player with a long full name','Mixed بازیکن نمونه'][index%3]+' '+(index+1),
  platoId:'TEST'+(index+1),
}));
const plan=planKnockout(entrants,()=>.75,!publication);
const publicPlayer=(player:KnockoutEntrant|null)=>player?{display_name:player.displayName,plato_id:player.platoId}:null;
const matches:PublicBracket['matches']=plan.matches.map(match=>{
  const slots=[match.slotOne,match.slotTwo];
  const [first,second]=slots.map(slot=>resolveKnockoutSlot(slot,plan.matches));
  if(!['final','third_place'].includes(match.stage)&&first&&second){
    match.scoreOne=publication?100:5;match.scoreTwo=0;match.winnerRegistrationId=first.registrationId;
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
function Fixture(){
  const [winner,setWinner]=React.useState(0);
  const polish=new URLSearchParams(location.search).has('polish');
  return <main className={publication?'p06-page':undefined} dir={publication?'rtl':undefined} style={publication?undefined:{maxWidth:'100%',padding:8,boxSizing:'border-box'}}>
    {polish&&<div>{[1,2,3].map(option=><button key={option} type="button" onClick={()=>setWinner(option)}>Fixture final {option}</button>)}</div>}
    <Diagram bracket={winner?{...bracket,matches:matches.map(match=>{
      if(match.stage!=='final')return match;
      const player=winner===1?match.player_one:match.player_two;
      return {...match,winner_plato_id:winner===3?'OUTSIDE-FINAL':player?.plato_id??null,
        score_one:winner===1?5:0,score_two:winner===1?0:5};
    })}:bracket}/>
  </main>;
}
createRoot(root).render(<Fixture/>);
