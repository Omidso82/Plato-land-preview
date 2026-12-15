import React from 'react';
import {createRoot} from 'react-dom/client';
import Diagram from '../../src/PublicKnockoutDiagram';
const n=Number(new URLSearchParams(location.search).get('n')||24);
const matches:any[]=[]; let size=2**Math.floor(Math.log2(n)); let slots:any[]=[];
const player=(i:number)=>({display_name:i%2?'بازیکن '+i:'Player '+i,plato_id:'TEST'+i});
for(let i=0;i<2*(n-size);i+=2){let key='PRE-'+i;matches.push({key,stage:'preliminary',round:0,feeders:[],player_one:player(i),player_two:player(i+1)});slots.push({key});}
for(let i=2*(n-size);i<n;i++)slots.push({player:player(i)});
let round=1;
while(size>=2){let prev=slots;slots=[];let stage=size===2?'final':'R'+size;
for(let i=0;i<prev.length;i+=2){let a=prev[i],b=prev[i+1],key=stage+'-'+i;matches.push({key,stage,round,feeders:[a.key?{match_key:a.key,outcome:'winner'}:null,b.key?{match_key:b.key,outcome:'winner'}:null],player_one:a.player||null,player_two:b.player||null,score_one:null,score_two:null});slots.push({key});}size/=2;round++;}
createRoot(document.getElementById('root')!).render(<div style={{maxWidth:'100%',padding:8,boxSizing:'border-box'}}><Diagram bracket={{matches,bye_entrants:[],entrant_count:n,main_round_size:2**Math.floor(Math.log2(n)),preliminary_count:n-2**Math.floor(Math.log2(n)),bye_count:2**Math.floor(Math.log2(n))-(n-2**Math.floor(Math.log2(n)))}}/></div>);
