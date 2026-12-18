import {adaptSeries4Knockout} from './series4TournamentReadAdapter.ts';
import {formatSeries4TelegramScore} from './series4TelegramMatchScore.mjs';
import {type Series4PublicBracket,type Series4PublicScore} from './series4KnockoutProjection.ts';
import type {Series4GroupScoreRow} from './series4GroupScoring.ts';
export type Series4KnockoutReportStage='R16'|'R8'|'R4'|'THIRD'|'R2';
export type Series4KnockoutScore=Series4PublicScore;
export type Series4KnockoutReportBracket=Series4PublicBracket;

export function buildSeries4KnockoutReport(bracket:Series4KnockoutReportBracket|undefined,scores:Series4KnockoutScore[],dates:Record<string,string>|undefined,stage?:Series4KnockoutReportStage,resultsOnly=false,fixtures:Series4GroupScoreRow[]=[]){
 if(!bracket)return {text:'',emptyReason:'bracket_missing' as const};
 const rows=adaptSeries4Knockout(bracket,scores,fixtures,dates).matches.filter(r=>!stage||r.stage===stage).filter(r=>!resultsOnly||r.result);
 const lines=rows.map(row=>{
  const [a,b]=row.slots.map(slot=>{
   if(slot.entrant?.publicId)return slot.entrant.publicId;
   if(slot.kind==='group_rank')return 'نفر '+(slot.rank===1?'اول':slot.rank===2?'دوم':slot.rank)+' گروه '+slot.groupId;
   const source=slot.kind==='winner'||slot.kind==='loser'?slot.matchId:undefined;
   return (row.stage==='THIRD'?'بازندهٔ بازی ':'برندهٔ بازی ')+(source||'مرحلهٔ قبل');
  });
  const date=row.scheduledDate,day=date?' · '+new Date(date+'T12:00:00').toLocaleDateString('fa-IR'):'';
  return row.matchId+day+' · '+(row.result?formatSeries4TelegramScore(a,b,...row.result.scores):a+' — '+b);
 });
 if(resultsOnly&&!lines.length)return {text:'',emptyReason:'results_missing' as const};
 return {text:lines.join('\n')};
}
