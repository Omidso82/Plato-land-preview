import {fixedSeries4TopTwo,type Series4GroupScoreRow} from './series4GroupScoring.ts';
import type {Series4SlotBracket} from './series4Knockout.ts';

export type Series4PublicBracket=Series4SlotBracket & {thirdPlace?:{id:string;fromA:string;fromB:string}};
export type Series4PublicScore={match_id:string;score_a:number;score_b:number};
export type Series4ProjectedMatch={id:string;stage:string;a:string|null;b:string|null;sourceA?:string;sourceB?:string;score?:Series4PublicScore};

export function series4ScoredParticipant(pair: readonly [string|null,string|null] | undefined,score:Series4PublicScore|undefined,loser=false):string|null {
 if(!pair||!score||!pair[0]||!pair[1]||score.score_a===score.score_b)return null;
 return pair[(score.score_a>score.score_b)!==loser?0:1];
}

export function projectSeries4Knockout(bracket:Series4PublicBracket,scores:Series4PublicScore[],fixtures:Series4GroupScoreRow[]):Series4ProjectedMatch[]{
 const slots=new Map<string,string>();
 for(const group of 'ABCDEFGH')for(const [rank,id] of fixedSeries4TopTwo(fixtures,group))slots.set(group+rank,id);
 const participants=new Map<string,[string|null,string|null]>();
 const scoreById=new Map(scores.map(score=>[score.match_id,score]));
 const advance=(id:string,loser=false)=>series4ScoredParticipant(participants.get(id),scoreById.get(id),loser);
 const rows:Series4ProjectedMatch[]=[];
 for(const m of bracket.firstRound){
  const a=slots.get(m.a.group+m.a.rank)??null,b=slots.get(m.b.group+m.b.rank)??null;
  participants.set(m.id,[a,b]);rows.push({id:m.id,stage:'R16',a,b,score:scoreById.get(m.id)});
 }
 for(const round of bracket.laterRounds)for(const m of round){
  const a=advance(m.fromA),b=advance(m.fromB);
  participants.set(m.id,[a,b]);rows.push({id:m.id,stage:m.id.split('-')[0],a,b,sourceA:m.fromA,sourceB:m.fromB,score:scoreById.get(m.id)});
 }
 if(bracket.thirdPlace){const m=bracket.thirdPlace;rows.push({id:m.id,stage:'THIRD',a:advance(m.fromA,true),b:advance(m.fromB,true),sourceA:m.fromA,sourceB:m.fromB,score:scoreById.get(m.id)});}
 return rows;
}
