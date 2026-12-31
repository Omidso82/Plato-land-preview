import type { PublicKnockoutReadModel } from './publicTournamentReadAdapter';
import type { PublicEntrant, TournamentMatchResult, TournamentReadMatch, TournamentStanding } from './tournamentReadModel';

export type PublicationSections = {
  roster: boolean; memberNames: boolean; groups: boolean; groupResults: boolean; knockout: boolean; knockoutResults: boolean;
};
export type PublishedEntrant = PublicEntrant & {
  members?: { name: string; captain: boolean }[];
};
export type PublishedResult = TournamentMatchResult & {
  legs?: { first: string; second: string; scores?: readonly [number,number]; forfeitWinner?: 0|1 }[];
};
export type PublishedMatch = Omit<TournamentReadMatch,'result'> & {result?:PublishedResult};
export type PublishedSeedEntry = {rank:number; pot:number; entrant:PublicEntrant; gamesPlayed:number|null; gamesWon:number|null; winRate:number|null};
export type PublishedTournament = {
  id: string;
  title: string;
  format: 'knockout_only'|'groups_knockout';
  team: boolean;
  status: string;
  archived: boolean;
  revision: number;
  roster?: PublishedEntrant[];
  seeding?: {metric:string; entries:PublishedSeedEntry[]};
  groupFinalized?: boolean;
  gameCode?: string;
  startsAt?:string;
  groupDrawAllowed?: boolean;
  groups?: { id: string; entrants: PublicEntrant[]; standings?: TournamentStanding[]; qualifiers?: PublicEntrant[]; securedQualifiers?: PublicEntrant[] }[];
  groupMatches?: PublishedMatch[];
  bracket?: PublicKnockoutReadModel;
  knockoutMatches?: PublishedMatch[];
  podium?: { placement:number; entrants:PublicEntrant[] }[];
};
export const publicationPage = (id:string) => '/tournament-publication?id='+encodeURIComponent(id);
// The safe publication index is joined by tournament ID only, never by title.
export function publicPublicationIds(value: unknown): Set<string> {
  const ids = new Set<string>();
  if (Array.isArray(value)) for (const row of value) {
    if (row && typeof row.id === 'string' && /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(row.id)) ids.add(row.id);
  }
  return ids;
}
/** Public display only; never used by owner lifecycle or result writers. */
export function publicCompletedPublicationIds(value: unknown): Set<string> {
  const valid=publicPublicationIds(value);
  return new Set(Array.isArray(value)?value.filter(row=>row?.status==='completed'&&valid.has(row.id)).map(row=>row.id as string):[]);
}
export function publicDirectoryDisplayState<T extends string>(state:T,id:string|undefined,completed:ReadonlySet<string>):T|'archive' {
  return state==='active'&&id&&completed.has(id)?'archive':state;
}
export function publicPublicationInArchive(event:Pick<PublishedTournament,'status'|'archived'>):boolean {
  return event.archived||event.status==='completed'||event.status==='cancelled';
}
export const telegramTemplates = ['overview','schedule','results','knockout'] as const;
export type TelegramTemplate = typeof telegramTemplates[number];
export const stageLabel = (stage: string) => ({
  R16:'یک‌هشتم نهایی',R8:'یک‌چهارم نهایی',R4:'نیمه‌نهایی',group:'گروهی',group_playoff:'بازی اضافه',preliminary:'مقدماتی',final:'فینال',third_place:'رده‌بندی',
}[stage] ?? (/^R[0-9]+$/.test(stage)?'مرحلهٔ '+stage.slice(1)+' نفره':stage));
export const entrantLabel = (entrant?:PublicEntrant) => entrant?.displayName || 'در انتظار تعیین';
export function matchLabels(match:PublishedMatch):[string,string] {
  const name = (slot:PublishedMatch['slots'][number]) => slot.entrant ? entrantLabel(slot.entrant)
    : slot.kind==='group_rank'?'رتبهٔ '+slot.rank+' گروه '+slot.groupId
    : slot.kind==='bye'?'صعود مستقیم'
    : slot.kind==='winner'||slot.kind==='loser' ? (slot.kind==='winner'?'برندهٔ ':'بازندهٔ ')+slot.matchId : 'در انتظار تعیین';
  return [name(match.slots[0]),name(match.slots[1])];
}
export const EVENT_STATUS: Record<string,string> = {
  published:'منتشرشده', ongoing:'در جریان', completed:'پایان‌یافته', cancelled:'لغوشده',
};
export function matchWhen(match:PublishedMatch) {
  return match.scheduledAt ? new Date(match.scheduledAt).toLocaleString('fa-IR',{timeZone:'Asia/Tehran'})
    : match.scheduledDate || 'زمان تعیین نشده';
}


/** Keep internal group identifiers unchanged for result and draw commands. */
export function footballGroupLabel(game:string, groupId:string):string {
  return game==='football'&&/^G[1-8]$/.test(groupId)?String.fromCharCode(64+Number(groupId.slice(1))):groupId;
}

