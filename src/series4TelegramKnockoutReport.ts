import {formatSeries4TelegramScore} from './series4TelegramMatchScore.mjs';
import {projectSeries4Knockout,type Series4PublicBracket,type Series4PublicScore} from './series4KnockoutProjection.ts';
import type {Series4GroupScoreRow} from './series4GroupScoring.ts';
export type Series4KnockoutReportStage='R16'|'R8'|'R4'|'THIRD'|'R2';
export type Series4KnockoutScore=Series4PublicScore;
export type Series4KnockoutReportBracket=Series4PublicBracket;

export function buildSeries4KnockoutReport(bracket:Series4KnockoutReportBracket|undefined,scores:Series4KnockoutScore[],dates:Record<string,string>|undefined,stage?:Series4KnockoutReportStage,resultsOnly=false,fixtures:Series4GroupScoreRow[]=[]){
 if(!bracket)return {text:'',emptyReason:'bracket_missing' as const};
 const first=new Map(bracket.firstRound.map(m=>[m.id,m]));
 const rows=projectSeries4Knockout(bracket,scores,fixtures).filter(r=>!stage||r.stage===stage).filter(r=>!resultsOnly||r.score);
 const lines=rows.map(row=>{
  const label=(side:'a'|'b')=>{
   if(row[side])return row[side]!;
   const slot=first.get(row.id)?.[side];
   if(slot)return 'نفر '+(slot.rank===1?'اول':slot.rank===2?'دوم':slot.rank)+' گروه '+slot.group;
   const source=side==='a'?row.sourceA:row.sourceB;
   return (row.stage==='THIRD'?'بازندهٔ بازی ':'برندهٔ بازی ')+(source||'مرحلهٔ قبل');
  };
  const date=dates?.[row.stage],day=date?' · '+new Date(date+'T12:00:00').toLocaleDateString('fa-IR'):'';
  return row.id+day+' · '+(row.score?formatSeries4TelegramScore(label('a'),label('b'),row.score.score_a,row.score.score_b):label('a')+' — '+label('b'));
 });
 if(resultsOnly&&!lines.length)return {text:'',emptyReason:'results_missing' as const};
 return {text:lines.join('\n')};
}
