import type { PublishedMatch, PublishedTournament } from './publishedTournament';
import type { PublicEntrant } from './tournamentReadModel';

export const isManagedTournament = (settings: {p05_managed?: unknown} | null | undefined) =>
  settings?.p05_managed === true || settings?.p05_managed === 'true';
export const eligibleForDetails = (status: string, reserve: boolean) =>
  !reserve && (status === 'approved' || status === 'registered');
export type PublicationState = {kind:'ready';event:PublishedTournament} | {kind:'unpublished'} | {kind:'unavailable'};

export async function readPlayerPublication(id:string, fetcher:(path:string,init:RequestInit)=>Promise<Response>):Promise<PublicationState> {
  const controller = new AbortController();
  const timer = setTimeout(()=>controller.abort(), 12000);
  try {
    const response = await fetcher('/api/published-tournaments?id='+encodeURIComponent(id),{signal:controller.signal});
    if(response.status===404)return {kind:'unpublished'};
    if(!response.ok)return {kind:'unavailable'};
    const event=await response.json() as PublishedTournament;
    if(!event || event.id!==id || !['knockout_only','groups_knockout'].includes(event.format) ||
       [event.roster,event.groups,event.groupMatches,event.knockoutMatches,event.seeding?.entries,event.bracket?.matches,event.podium].some(x=>x!=null&&!Array.isArray(x)))return {kind:'unavailable'};
    return {kind:'ready',event};
  } catch {return {kind:'unavailable'};}
  finally {clearTimeout(timer);}
}

const normalized = (id?:string|null) => typeof id==='string'?id.trim().toLowerCase():'';
function mergeKnockout(event:PublishedTournament):PublishedMatch[] {
  const matches = new Map<string,PublishedMatch>();
  for (const match of [...(event.bracket?.matches||[]), ...(event.knockoutMatches||[])]) {
    const old=matches.get(match.matchId);
    matches.set(match.matchId, old?{...old,...match,
      scheduledAt:match.scheduledAt??old.scheduledAt, scheduledDate:match.scheduledDate??old.scheduledDate,
      result:match.result??old.result}:match);
  }
  return [...matches.values()];
}
export function projectPlayerTournament(event:PublishedTournament, platoId:string|null) {
  const handle=normalized(platoId);
  const knockout=mergeKnockout(event);
  const groupMatches=event.groupMatches||[];
  const all=[...(event.roster||[]),...(event.seeding?.entries||[]).map(x=>x.entrant),
    ...(event.groups||[]).flatMap(g=>[...g.entrants,...(g.standings||[]).map(s=>s.entrant),...(g.qualifiers||[])]),
    ...[...groupMatches,...knockout].flatMap(m=>m.slots.map(s=>s.entrant)),
    ...(event.podium||[]).flatMap(p=>p.entrants)].filter((e):e is PublicEntrant=>!!e);
  const exact=all.filter(e=>!!handle&&normalized(e.platoId)===handle);
  const ids=new Set(exact.flatMap(e=>e.publicId?[e.publicId]:[]));
  const publicId=ids.size===1?[...ids][0]:undefined;
  const ambiguous=ids.size>1||!!publicId&&all.some(e=>e.publicId===publicId&&!!normalized(e.platoId)&&normalized(e.platoId)!==handle);
  const mine=(entrant?:PublicEntrant)=>!!entrant&&!!handle&&!ambiguous&&(
    normalized(entrant.platoId)===handle||!!publicId&&entrant.publicId===publicId&&!normalized(entrant.platoId));
  const myGroups=(event.groups||[]).filter(g=>g.entrants.some(mine)||g.standings?.some(s=>mine(s.entrant)));
  const group=myGroups.length===1?myGroups[0]:undefined;
  const personal=(matches:PublishedMatch[])=>matches.flatMap(match=>{
    const a=mine(match.slots[0].entrant),b=mine(match.slots[1].entrant);
    return a===b?[]:[{match,side:(a?0:1) as 0|1}];
  });
  const myKnockout=personal(knockout);
  const groupQualified=group?.qualifiers?.some(mine)===true;
  return {matched:exact.length>0&&!ambiguous&&myGroups.length<=1,mine,
    seed:event.seeding?.entries.find(s=>mine(s.entrant)),group,
    standing:group?.standings?.find(s=>mine(s.entrant)),
    groupMatches:personal(groupMatches),knockout:myKnockout,
    groupQualified, placement:event.podium?.find(p=>p.entrants.some(mine))?.placement};
}
export function personalMatchState(match:PublishedMatch, side:0|1, publicId?:string):string {
  if(match.status==='cancelled')return 'لغوشده';
  const opponent=match.slots[side===0?1:0];
  const winner=match.result?.winnerPublicId;
  const own=match.slots[side].entrant?.publicId||publicId;
  if(match.result?.decision?.method==='bye'||(opponent.kind==='bye'&&!opponent.entrant))return 'صعود مستقیم';
  if(winner&&own)return winner===own?'برد':'باخت';
  if(match.result&&match.result.scores.every(n=>n!==null))return 'نتیجه ثبت‌شده';
  if(match.status==='completed')return 'پایان‌یافته';
  if(match.status==='ongoing')return 'در جریان';
  return opponent.entrant?'در انتظار بازی':'در انتظار تعیین حریف';
}
