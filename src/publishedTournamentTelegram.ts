import { entrantLabel, EVENT_STATUS, matchLabels, matchWhen, stageLabel, footballGroupLabel, type PublishedEntrant, type PublishedTournament, type TelegramTemplate } from './publishedTournament.ts';
import { formatSeries4TelegramScore } from './series4TelegramMatchScore.mjs';


// Telegram-only identity annotations. Never persist these or expose them through
// the public publication endpoint. Names are checked against the exact published roster.
export type TelegramRegistration = {id:string;display_name:string;team_name:string|null;plato_id:string};
export type TelegramMember = {registration_id:string;name:string|null;plato_id:string};
type Identity = {name:string;platoId?:string;members:Map<string,string>};
export type TelegramIdentities = ReadonlyMap<string,Identity>;
const visibleName=(value:string|null|undefined)=>(value??'').replace(/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/g,'').trim().slice(0,120);
const verifiedId=(value:unknown):string|undefined=>typeof value==='string'&&/^[A-Za-z0-9_.-]{1,80}$/.test(value)?value:undefined;
const withId=(name:string,id?:string,showMissing=false)=>id?name+' (\u2066'+id+'\u2069)':showMissing?name+' (آیدی تأیید نشده)':name;

export function createTelegramIdentities(doc:PublishedTournament,rows:readonly TelegramRegistration[],members:readonly TelegramMember[]=[]):TelegramIdentities {
  // The E key is assigned from registration UUID order by the publication builder.
  // Verify the whole visible entrant set, not just a matching display name.
  const visible=new Map<string,string>();
  let inconsistent=false;
  const add=(entry?:PublishedEntrant)=>{
    if(!entry?.publicId||!entry.displayName)return;
    const previous=visible.get(entry.publicId);
    if(previous!==undefined&&previous!==entry.displayName)inconsistent=true;
    visible.set(entry.publicId,entry.displayName);
  };
  doc.roster?.forEach(add);
  doc.groups?.forEach(group=>group.entrants.forEach(add));
  [...doc.groupMatches??[],...doc.knockoutMatches??[]].forEach(match=>match.slots.forEach(slot=>add(slot.entrant)));
  doc.podium?.forEach(row=>row.entrants.forEach(add));
  const names=rows.map(row=>visibleName(doc.team?row.team_name:row.display_name));
  if(inconsistent||visible.size!==rows.length||new Set(rows.map(row=>row.id)).size!==rows.length||
     names.some((name,i)=>!name||visible.get('E'+(i+1))!==name))return new Map();
  const uniqueNames=new Map<string,number>();
  for(const name of names)uniqueNames.set(name,(uniqueNames.get(name)??0)+1);
  const identities=new Map<string,Identity>();
  rows.forEach((row,i)=>{
    const publicId='E'+(i+1),name=names[i];
    // Duplicate display names cannot establish identity from a snapshot alone.
    if(uniqueNames.get(name)!==1)return;
    const memberIds=new Map<string,string>();
    if(doc.team){
      const visibleMembers=doc.roster?.find(entry=>entry.publicId===publicId)?.members??[];
      const registered=members.filter(member=>member.registration_id===row.id);
      for(const member of visibleMembers){
        const matches=registered.filter(candidate=>visibleName(candidate.name)===member.name);
        const id=matches.length===1?verifiedId(matches[0].plato_id):undefined;
        if(id&&visibleMembers.filter(candidate=>candidate.name===member.name).length===1)memberIds.set(member.name,id);
      }
    }
    identities.set(publicId,{name,platoId:doc.team?undefined:verifiedId(row.plato_id),members:memberIds});
  });
  return identities;
}

export function renderTournamentTelegram(doc:PublishedTournament,template:TelegramTemplate,identities:TelegramIdentities=new Map()):string[] {
  const identity=(entrant?:PublishedEntrant)=>{
    const candidate=entrant?.publicId?identities.get(entrant.publicId):undefined;
    return candidate?.name===entrant?.displayName?candidate:undefined;
  };
  const labelEntrant=(entrant?:PublishedEntrant)=>withId(entrantLabel(entrant),doc.team?undefined:verifiedId(entrant?.platoId)??identity(entrant)?.platoId,!doc.team&&Boolean(entrant?.publicId&&entrant?.displayName));
  const labelMember=(name:string,entrant?:PublishedEntrant)=>withId(name,identity(entrant)?.members.get(name),true);

  const title=doc.title+' · '+(doc.team?'تیمی':'انفرادی');
  const label={overview:'اطلاعیهٔ مسابقه',schedule:'برنامهٔ بازی‌ها',results:'نتایج رسمی',knockout:'مرحلهٔ حذفی'}[template];
  const lines:string[]=[];
  const appendList=(heading:string,labels:readonly string[])=>{
    let line=heading;
    for(const entry of labels){
      const separator=line===heading?' · ':'، ';
      if(line.length+separator.length+entry.length>2800&&line!==heading){lines.push(line);line=heading+' · '+entry;}
      else line+=separator+entry;
    }
    lines.push(line);
  };
  const groupName=(id:string)=>footballGroupLabel(doc.gameCode??'',id);
  const number=(n:number|undefined)=>n===undefined?'—':n.toLocaleString('fa-IR');
  const games:Record<string,string>={football:'فوتبال',backgammon:'تخته‌نرد',mench:'منچ',monster:'مانستر',domino:'دومینو',carrom:'کاروم',basketball:'بسکتبال',gin:'جین'};
  lines.push(doc.archived?'بایگانی مسابقه':EVENT_STATUS[doc.status]??doc.status);
  if(doc.gameCode)lines.push('بازی: '+(games[doc.gameCode]??doc.gameCode));
  lines.push('فرمت: '+(doc.format==='groups_knockout'?'گروهی و حذفی':'حذفی'));
  if(doc.startsAt)lines.push('شروع مسابقه: '+new Date(doc.startsAt).toLocaleString('fa-IR',{timeZone:'Asia/Tehran'}));
  const roster=doc.roster??[];
  if(template==='overview'){
    if(roster.length)lines.push('شرکت‌کنندگان ('+number(roster.length)+')');
    for(const entry of roster){
      const memberNames=entry.members?.map(member=>labelMember(member.name,entry)+(member.captain?' (کاپیتان)':''))??[];
      appendList(labelEntrant(entry),memberNames);
    }
    if(!roster.length&&!doc.groups?.length)lines.push('فهرست شرکت‌کنندگان هنوز آماده نیست.');
    if(doc.seeding?.entries.length){
      lines.push('سیدبندی');
      for(const seed of doc.seeding.entries)lines.push('سید '+number(seed.rank)+' · سبد '+number(seed.pot)+' · '+labelEntrant(seed.entrant)+(seed.winRate!=null?' · درصد برد '+seed.winRate.toLocaleString('fa-IR')+'٪':''));
    }
  }
  if(template==='overview'||template==='results'){
    for(const group of doc.groups??[]){
      appendList('گروه '+groupName(group.id),group.entrants.map(labelEntrant));
      if(group.standings?.length){
        lines.push('جدول گروه '+groupName(group.id));
        for(const row of group.standings)lines.push(number(row.rank)+'. '+labelEntrant(row.entrant)+' · بازی '+number(row.played)+' · برد '+number(row.wins)+' · باخت '+number(row.losses)+(doc.groupDrawAllowed?' · مساوی '+number(row.draws):'')+' · امتیاز '+number(row.points)+(row.scoreDifference!==undefined?' · تفاضل '+number(row.scoreDifference):''));
      }
      if(group.qualifiers?.length)appendList('صعود رسمی',group.qualifiers.map(labelEntrant));
    }
  }
  if(template!=='overview'){
    const matches=template==='knockout'?doc.knockoutMatches??[]:[...doc.groupMatches??[],...doc.knockoutMatches??[]];
    let shownCount=0;
    for(const match of matches){
      if(template==='results'&&!match.result)continue;
      shownCount++;
      const shown=matchLabels(match);
      const [a,b]=match.slots.map((slot,i)=>slot.entrant?.publicId?labelEntrant(slot.entrant):shown[i]);
      const prefix=stageLabel(match.stage)+(match.groupId?' '+groupName(match.groupId):'')+(match.round&&match.stage==='group'?' · دور '+number(match.round):'');
      if(template==='schedule'||!match.result)lines.push(prefix+' · '+matchWhen(match)+' · '+a+' — '+b);
      else{
        const {result}=match;
        const winner=match.slots.find(slot=>slot.entrant?.publicId&&slot.entrant.publicId===result.winnerPublicId)?.entrant;
        const tiebreak=result.decision?.method==='tiebreak'&&result.decision.scores
          ? ' · تساوی‌شکن '+formatSeries4TelegramScore(a,b,...result.decision.scores):'';
        const decision=result.decision?.method==='forfeit'?' · عدم حضور/انصراف':result.decision?.method==='bye'?' · صعود مستقیم':'';
        const score=result.scores?.[0]!=null&&result.scores?.[1]!=null?formatSeries4TelegramScore(a,b,result.scores[0],result.scores[1]):a+' — '+b;
        lines.push(prefix+' · '+score+(winner?' · برنده '+labelEntrant(winner):'')+decision+tiebreak);
        for(const leg of result.legs??[]){
          const first=labelMember(leg.first,match.slots[0].entrant),second=labelMember(leg.second,match.slots[1].entrant);
          lines.push(leg.scores?formatSeries4TelegramScore(first,second,...leg.scores):
            first+' — '+second+' · عدم حضور '+(leg.forfeitWinner===0?second:first));
        }
      }
    }
    if(!shownCount)lines.push(template==='results'?'هنوز نتیجهٔ رسمی ثبت نشده است.':template==='knockout'?'جدول حذفی هنوز آماده نیست.':'برنامهٔ بازی‌ها هنوز آماده نیست.');
  }
  if(template==='knockout'||template==='results')for(const row of doc.podium??[])
    appendList('رتبهٔ '+row.placement.toLocaleString('fa-IR'),row.entrants.map(labelEntrant));
  if(!lines.length)return [];
  const heading=title.slice(0,200)+' — '+label;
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
