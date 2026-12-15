import {formatSeries4TelegramScore} from './series4TelegramMatchScore.mjs';
import type {Series4SlotBracket} from './series4Knockout';

export type Series4KnockoutReportStage='R16'|'R8'|'R4'|'THIRD'|'R2';
export type Series4KnockoutScore={match_id:string;score_a:number;score_b:number};
export type Series4KnockoutReportBracket=Series4SlotBracket & {resolvedSlots?:Record<string,string>;thirdPlace?:{id:string;fromA:string;fromB:string}};
export function buildSeries4KnockoutReport(bracket:Series4KnockoutReportBracket|undefined,scores:Series4KnockoutScore[],dates:Record<string,string>|undefined,stage?:Series4KnockoutReportStage,resultsOnly=false){
 if(!bracket)return {text:'',emptyReason:'bracket_missing' as const};
 const scoreById=new Map(scores.map(row=>[row.match_id,row])),participants=new Map<string,[string,string]>();
 for(const match of bracket.firstRound)participants.set(match.id,[bracket.resolvedSlots?.[match.a.group+match.a.rank]||match.a.label||match.a.plato_id,bracket.resolvedSlots?.[match.b.group+match.b.rank]||match.b.label||match.b.plato_id]);
 const advance=(id:string,loser=false)=>{const score=scoreById.get(id),pair=participants.get(id);if(!score||!pair||score.score_a===score.score_b)return 'برندهٔ بازی '+id;const aWins=score.score_a>score.score_b;return pair[(aWins!==loser)?0:1]};
 const rows:Array<{id:string;stage:Series4KnockoutReportStage;a:string;b:string}>=bracket.firstRound.map(x=>({id:x.id,stage:'R16',a:participants.get(x.id)![0],b:participants.get(x.id)![1]}));
 for(const round of bracket.laterRounds)for(const match of round){participants.set(match.id,[advance(match.fromA),advance(match.fromB)]);rows.push({id:match.id,stage:match.id.split('-')[0] as Series4KnockoutReportStage,a:participants.get(match.id)![0],b:participants.get(match.id)![1]})}
 if(bracket.thirdPlace)rows.push({id:bracket.thirdPlace.id,stage:'THIRD',a:advance(bracket.thirdPlace.fromA,true),b:advance(bracket.thirdPlace.fromB,true)});
 const selected=rows.filter(x=>!stage||x.stage===stage).filter(x=>!resultsOnly||scoreById.has(x.id));
 const lines=selected.map(row=>{const score=scoreById.get(row.id),date=dates?.[row.stage],day=date?' · '+new Date(date+'T12:00:00').toLocaleDateString('fa-IR'):'';return row.id+day+' · '+(score?formatSeries4TelegramScore(row.a,row.b,score.score_a,score.score_b):row.a+' — '+row.b)});
 if(resultsOnly&&!lines.length)return {text:'',emptyReason:'results_missing' as const};
 return {text:lines.join('\n')};
}
