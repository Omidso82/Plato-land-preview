import { entrantLabel, EVENT_STATUS, matchLabels, matchWhen, stageLabel, type PublishedTournament, type TelegramTemplate } from './publishedTournament.ts';
import { formatSeries4TelegramScore } from './series4TelegramMatchScore.mjs';

export function renderTournamentTelegram(doc:PublishedTournament,template:TelegramTemplate):string[] {
  const title=doc.title+' · '+(doc.team?'تیمی':'انفرادی');
  const label={overview:'اطلاعیهٔ مسابقه',schedule:'برنامهٔ بازی‌ها',results:'نتایج رسمی',knockout:'مرحلهٔ حذفی'}[template];
  const lines:string[]=[];
  if(template==='overview'){
    lines.push(doc.archived?'بایگانی مسابقه':EVENT_STATUS[doc.status]??doc.status);
    for(const team of doc.roster??[]){
      const memberNames=team.members?.map(member=>member.name+(member.captain?' (کاپیتان)':'')).join('، ');
      lines.push(entrantLabel(team)+(memberNames?' · '+memberNames:''));
    }
    for(const group of doc.groups??[]){
      lines.push('گروه '+group.id+' · '+group.entrants.map(entrantLabel).join('، '));
      if(group.qualifiers?.length)lines.push('صعود رسمی · '+group.qualifiers.map(entrantLabel).join('، '));
    }
  }else{
    const matches=template==='knockout'?doc.knockoutMatches??[]:[...doc.groupMatches??[],...doc.knockoutMatches??[]];
    for(const match of matches){
      if(template==='results'&&!match.result)continue;
      const [a,b]=matchLabels(match);
      const prefix=stageLabel(match.stage)+(match.groupId?' '+match.groupId:'');
      if(template==='schedule'||!match.result)lines.push(prefix+' · '+matchWhen(match)+' · '+a+' — '+b);
      else{
        const {result}=match;
        const winner=match.slots.find(slot=>slot.entrant?.publicId===result.winnerPublicId)?.entrant;
        const tiebreak=result.decision?.method==='tiebreak'&&result.decision.scores
          ? ' · تساوی‌شکن '+formatSeries4TelegramScore(a,b,...result.decision.scores):'';
        lines.push(prefix+' · '+formatSeries4TelegramScore(a,b,...result.scores)+(winner?' · برنده '+entrantLabel(winner):'')+tiebreak);
        for(const leg of result.legs??[]) lines.push(leg.scores?formatSeries4TelegramScore(leg.first,leg.second,...leg.scores):
          leg.first+' — '+leg.second+' · عدم حضور '+(leg.forfeitWinner===0?leg.second:leg.first));
      }
    }
  }
  if(template==='knockout'||template==='results')for(const row of doc.podium??[])
    lines.push('رتبهٔ '+row.placement.toLocaleString('fa-IR')+' · '+row.entrants.map(entrantLabel).join('، '));
  if(!lines.length)return [];
  const heading=title+' — '+label;
  const pages:string[]=[];
  let page=heading;
  for(const line of lines){
    // Telegram counts UTF-16. Keep whole fixture lines and leave ample space.
    const safeLine=line.length>3000?line.slice(0,2999)+'…':line;
    if(page.length+safeLine.length+1>3900){pages.push(page);page=heading;}
    page+='\n'+safeLine;
  }
  pages.push(page);
  return pages;
}
