import {footballGroupLabel,stageLabel,type PublishedTournament,type PublishedMatch} from './publishedTournament';
import type {PredictionOption,PredictionSpec} from './universalPrediction';

export type LayoutEntry<T>={key:string;kind:PredictionSpec['kind'];title:string;close:string;phase?:'group'|'knockout';matchId?:string;options?:PredictionOption[];value:T};
export type Fixture<T>={key:string;title:string;players?:{label:string;platoId?:string}[];entries:LayoutEntry<T>[]};
export type PredictionSection<T>={key:string;label:string;fixtures:Fixture<T>[]};
const order=['preliminary','R128','R64','R32','R16','R8','R4','final','third_place'];
export const countQuestions=<T,>(section:PredictionSection<T>)=>section.fixtures.reduce((sum,f)=>sum+f.entries.length,0);
export const faNumber=(n:number)=>new Intl.NumberFormat('fa-IR').format(n);
export function formatDeadline(date:string){
  const time=new Date(date);
  if(!Number.isFinite(time.getTime()))return 'زمان نامشخص';
  return new Intl.DateTimeFormat('fa-IR',{timeZone:'Asia/Tehran',year:'numeric',month:'long',day:'numeric',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).format(time);
}
export const kindLabel=(kind:PredictionSpec['kind'])=>({champion:'قهرمان مسابقه',winner:'برندهٔ بازی',score:'نتیجهٔ دقیق',custom:'پیش‌بینی ویژه'}[kind]);

// Presentation only: keep each question identity, answer order and deadline intact.
export function predictionSections<T>(entries:LayoutEntry<T>[],doc?:PublishedTournament):PredictionSection<T>[]{
  const sections=new Map<string,PredictionSection<T>>();
  const matchByKey=new Map<string,PublishedMatch>();
  for(const [phase,matches] of [['group',doc?.groupMatches],['knockout',doc?.knockoutMatches]] as const)
    for(const match of matches??[])matchByKey.set(phase+'|'+match.matchId,match);
  const ranks=new Map<string,number>();
  for(const entry of entries){
    const fixtureKey=entry.phase&&entry.matchId?entry.phase+'|'+entry.matchId:entry.key;
    // A published question may be stale relative to a changed public draw. Never
    // relabel an existing answer against a different player or slot.
    const candidate=matchByKey.get(fixtureKey);
    const match=candidate&&(!entry.options||entry.options.slice(0,2).every((o,i)=>o.id===candidate.slots[i]?.entrant?.publicId&&o.label===candidate.slots[i]?.entrant?.displayName))?candidate:undefined;
    const group=match?.groupId?footballGroupLabel(doc?.gameCode??'',match.groupId):undefined;
    let key=entry.kind==='champion'?'champion':entry.kind==='custom'?'custom':entry.phase==='group'?(group?'group:'+group:'group'):entry.phase==='knockout'?'ko:'+(match?.stage??'unknown'):'matches';
    let label=key==='champion'?'قهرمان':key==='custom'?'ویژه':entry.phase==='group'?(group?'گروه '+group:'گروهی'):entry.phase==='knockout'?(match?stageLabel(match.stage):'حذفی'):'بازی‌ها';
    const rank=key==='champion'?0:key.startsWith('group')?10:key.startsWith('ko:')?30+(order.indexOf(match?.stage??'')<0?order.length:order.indexOf(match!.stage)):90;
    ranks.set(key,rank);
    if(!sections.has(key))sections.set(key,{key,label,fixtures:[]});
    const section=sections.get(key)!;
    const players=match?.slots.map(slot=>({label:slot.entrant?.displayName??'در انتظار تعیین',platoId:slot.entrant?.platoId}))??(entry.phase&&entry.options?.length?entry.options.slice(0,2).map(o=>({label:o.label,platoId:o.platoId})):undefined);
    // Stale identities get a separate card instead of being silently merged.
    const identity=players?.map(p=>p.label+'|'+(p.platoId??'')).join('|')??'';
    const cardKey=fixtureKey+(entry.matchId?'|'+identity:'');
    let fixture=section.fixtures.find(f=>f.key===cardKey);
    if(!fixture){fixture={key:cardKey,title:entry.title,players,entries:[]};section.fixtures.push(fixture);}
    fixture.entries.push(entry);
  }
  return [...sections.values()].sort((a,b)=>(ranks.get(a.key)!-ranks.get(b.key)!)||a.key.localeCompare(b.key,'en',{numeric:true}));
}
