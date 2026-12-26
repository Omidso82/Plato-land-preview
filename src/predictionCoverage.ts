import {matchLabels,stageLabel,footballGroupLabel,type PublishedTournament,type PublishedMatch,type PublishedEntrant} from './publishedTournament.ts';
import type {PredictionSpec} from './universalPrediction.ts';
export type PredictionPlanItem={type:'winner'|'score'|'champion';title:string;close:string;latestClose?:string|null;phase?:'group'|'knockout';matchId?:string};
export type PredictionCoverage={items:PredictionPlanItem[];waiting:number;unscheduled:number;expired:number};
export const matchKey=(spec:Pick<PredictionSpec,'kind'> & {phase?:string;matchId?:string})=>spec.kind==='champion'?'champion':spec.kind+'|'+spec.phase+'|'+spec.matchId;
export function publicPredictionEntrants(doc:PublishedTournament):PublishedEntrant[]{
  const entrants=new Map<string,PublishedEntrant>();const conflicted=new Set<string>();
  function add(e?:PublishedEntrant){if(e?.publicId&&e.displayName){const prior=entrants.get(e.publicId);if(prior&&prior.displayName!==e.displayName){conflicted.add(e.publicId);entrants.delete(e.publicId)}else if(!conflicted.has(e.publicId))entrants.set(e.publicId,{...prior,...e})}}
  doc.roster?.forEach(add);
  doc.groups?.forEach(g=>g.entrants.forEach(add));
  [...doc.groupMatches??[],...doc.knockoutMatches??[]].forEach(m=>m.slots.forEach(s=>add(s.entrant)));
  return [...entrants.values()];
}
export function readyPredictionMatch(m:PublishedMatch):boolean{
  return !m.result&&!['ongoing','completed','cancelled'].includes(m.status??'')&&m.slots.every(s=>s.kind!=='bye'&&s.entrant?.displayName&&s.entrant?.publicId)&&m.slots[0].entrant?.publicId!==m.slots[1].entrant?.publicId;
}
// Champion predictions are independent from kickoff but never accept entries once the final begins.
export function championWindow(now:number,...docs:PublishedTournament[]):{blocked:boolean;latestClose:string|null}{
  const finals=docs.flatMap(d=>(d.knockoutMatches??[]).filter(m=>m.stage==='final'));
  const times=finals.flatMap(m=>m.scheduledAt&&Number.isFinite(Date.parse(m.scheduledAt))?[Date.parse(m.scheduledAt)]:[]);
  const limit=times.length?Math.min(...times):Infinity;
  return {blocked:docs.some(d=>d.archived||['completed','cancelled'].includes(d.status)||d.podium?.some(p=>p.placement===1))||finals.some(m=>m.result||['ongoing','completed','cancelled'].includes(m.status??''))||limit<=now,latestClose:Number.isFinite(limit)?new Date(limit).toISOString():null};
}
export function predictionCoverage(doc:PublishedTournament,existing:readonly PredictionSpec[],now:number,eventStart?:string,legacy=false,exact=true,liveDoc?:PublishedTournament):PredictionCoverage{
  const result:PredictionCoverage={items:[],waiting:0,unscheduled:0,expired:0};
  if(doc.archived||['completed','cancelled'].includes(doc.status))return result;
  const keys=new Set(existing.map(matchKey));
  for(const [phase,matches] of [['group',doc.groupMatches],['knockout',doc.knockoutMatches]] as const){
    if(legacy&&phase==='group')continue;
    for(const m of matches??[]){
      if(m.result||['ongoing','completed','cancelled'].includes(m.status??''))continue;
      if(!readyPredictionMatch(m)){result.waiting++;continue}
      const start=Date.parse(m.scheduledAt??(!legacy?eventStart:undefined)??'');
      if(!Number.isFinite(start)){result.unscheduled++;continue}
      if(start<=now){result.expired++;continue}
      const name=stageLabel(m.stage)+(m.groupId?' '+footballGroupLabel(doc.gameCode??'',m.groupId):'')+' · '+matchLabels(m).join(' — ');
      for(const type of legacy||!exact?['winner'] as const:['winner','score'] as const){
        if(keys.has(matchKey({kind:type,phase,matchId:m.matchId})))continue;
        result.items.push({type,phase,matchId:m.matchId,close:new Date(start).toISOString(),title:((type==='winner'?'برندهٔ ':'نتیجهٔ دقیق ')+name).slice(0,160)});
      }
    }
  }
  const final=championWindow(now,doc,...(liveDoc?[liveDoc]:[]));
  if(!legacy&&!keys.has('champion')&&publicPredictionEntrants(doc).length>=2&&!final.blocked){
    const kickoff=Date.parse(eventStart??'');
    // Keep an existing safe default before kickoff; after kickoff an unscheduled final requires an explicit deadline.
    const cap=final.latestClose?Date.parse(final.latestClose):Infinity;
    const defaultClose=kickoff>now?Math.min(kickoff,cap):cap;
    result.items.unshift({type:'champion',title:'قهرمان مسابقه',close:Number.isFinite(defaultClose)?new Date(defaultClose).toISOString():'',latestClose:final.latestClose});
  }
  return result;
}
