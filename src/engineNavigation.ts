// CM103: fixed, contextual parent navigation. Never accept arbitrary return URLs.
export type ParentLink={href:string;label:string};
export type DirectoryView='active'|'upcoming'|'archive';
const idPattern=/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
export const validEventId=(value:string|null|undefined)=>typeof value==='string'&&idPattern.test(value)?value:'';
const query=(path:string,values:Record<string,string>)=>{
  const params=new URLSearchParams(Object.entries(values).filter(([,v])=>v!==''));
  return path+(params.size?'?'+params.toString():'');
};
const card=(section:'telegram'|'tournaments'|'predictions'|'players'|'requests',tool?:string)=>query('/account/',{page:'admin',section,tool:tool??''});
const directoryOrigin=(view:DirectoryView)=>'directory-'+view;
const directoryView=(from:string|null|undefined):DirectoryView|undefined=>from==='directory-active'?'active':from==='directory-upcoming'?'upcoming':from==='directory-archive'?'archive':undefined;
export function publicDirectoryBack(from:string|null|undefined,fallback:DirectoryView='active'):ParentLink {
  const view=directoryView(from)??fallback;
  return {href:'/#temporary-'+view,label:({active:'بازگشت به مسابقات فعال',upcoming:'بازگشت به مسابقات آینده',archive:'بازگشت به آرشیو مسابقات'})[view]};
}
export const engineExperienceLink=(href:string,view:DirectoryView)=>{
  const match=href.match(/^\/\?tournament=([0-9a-f-]+)$/i);
  return match&&validEventId(match[1])?query('/',{tournament:match[1],from:directoryOrigin(view)}):href;
};
const allowedPublicationOrigin=(from:string|null|undefined)=>directoryView(from)?from:from==='telegram'||from==='telegram-adaptive'||from==='publication-active'||from==='publication-archive'?from:'';
export function enginePublicationLink(id:string,from?:string){
  const origin=allowedPublicationOrigin(from);
  return query('/tournament-publication',{id:validEventId(id),from:origin??''});
}
export function publicationRegistrationLink(id:string,from:string|null){
  return query('/',{tournament:validEventId(id),from:'publication-detail',publicationFrom:allowedPublicationOrigin(from)??''});
}
export function tournamentExperienceBack(id:string,from:string|null,publicationFrom:string|null,fallback:DirectoryView='active'):ParentLink {
  if(from==='publication-detail'&&validEventId(id))return {href:enginePublicationLink(id,allowedPublicationOrigin(publicationFrom)??undefined),label:'بازگشت به صفحه همین مسابقه'};
  return publicDirectoryBack(from,fallback);
}
export const directoryPublicationLink=(id:string,view:DirectoryView)=>enginePublicationLink(id,directoryOrigin(view));
// One public destination: registration stays in the registration experience;
// once closed, a published snapshot is the authoritative program/results page.
export function directoryTournamentLink(href:string,id:string|undefined,state:string,view:DirectoryView,publicationIds:ReadonlySet<string>){
  const eventId=validEventId(id);
  const closed=state==='published'||state==='active'||state==='archive'||state==='cancelled';
  return closed&&eventId&&publicationIds.has(eventId)?directoryPublicationLink(eventId,view):engineExperienceLink(href,view);
}
export function experiencePublicationLink(id:string,from:string|null,publicationFrom:string|null,publicationIds:ReadonlySet<string>){
  const eventId=validEventId(id);
  return eventId&&publicationIds.has(eventId)?enginePublicationLink(eventId,(from==='publication-detail'?publicationFrom:from)??undefined):'';
}
export function tournamentLifecycleState(status:string,registrationOpen:boolean,starts:number|null,ends:number|null,eventStart:number|null,now:number) {
  if(status==='ongoing')return 'active' as const;
  if(status==='completed')return 'archive' as const;
  if(status==='cancelled')return 'cancelled' as const;
  if(registrationOpen&&(starts===null||starts<=now)&&(ends===null||ends>now)&&(eventStart===null||eventStart>now))return 'registration' as const;
  if(starts!==null&&starts>now&&(ends===null||ends>now)&&(eventStart===null||eventStart>now))return 'upcoming' as const;
  return 'published' as const;
}
export function publicationBack(id:string,from:string|null,archived=false):ParentLink {
  if((from==='telegram'||from==='telegram-adaptive')&&validEventId(id))return {href:query('/tournament-announcements',{id,from:from==='telegram-adaptive'?'adaptive-predictions':'telegram'}),label:'بازگشت به مرکز اطلاع‌رسانی مسابقات'};
  if(from==='publication-active'||from==='publication-archive')return {href:query('/tournament-publication',{view:from==='publication-archive'?'archive':'active'}),label:'بازگشت به فهرست مسابقات منتشرشده'};
  return publicDirectoryBack(from,archived?'archive':'active');
}
export const publicPredictionLink=(id:string,from:string|null)=>query('/universal-prediction',{id:validEventId(id),from:directoryView(from)||from==='telegram'||from==='telegram-adaptive'||from==='publication-active'||from==='publication-archive'?from??'':''});
export function predictionBack(owner:boolean,id:string,player:string,from:string|null):ParentLink {
  if(!owner)return validEventId(id)?{href:enginePublicationLink(id,from??undefined),label:'بازگشت به صفحه همین مسابقه'}:publicDirectoryBack(null);
  if(player)return {href:card('players','players'),label:'بازگشت به بانک دائمی بازیکنان'};
  return validEventId(id)?{href:query('/tournament-announcements',{id,from:from==='adaptive-predictions'?'adaptive-predictions':'telegram'}),label:'بازگشت به مرکز اطلاع‌رسانی مسابقات'}:{href:card('predictions'),label:'بازگشت به مدیریت پیش‌بینی‌ها'};
}
export function adaptiveParent(from:string|null):ParentLink {
  if(from==='predictions')return {href:card('predictions'),label:'بازگشت به مدیریت پیش‌بینی‌ها'};
  if(from==='requests')return {href:card('requests'),label:'بازگشت به درخواست‌های ثبت‌نام'};
  return {href:card('tournaments'),label:'بازگشت به مدیریت مسابقات'};
}
export function announcementBack(id:string,from:string|null):ParentLink {
  if(from==='adaptive-predictions')return {href:query('/adaptive-tournament-admin',{id:validEventId(id),from:'predictions',view:'predictions'}),label:'بازگشت به مدیریت پیش‌بینی همین مسابقه'};
  return {href:card('telegram'),label:'بازگشت به مرکز تلگرام'};
}
export const adaptiveAnnouncementLink=(id:string)=>query('/tournament-announcements',{id:validEventId(id),from:'adaptive-predictions'});
export const eventFromList=(requested:string,events:readonly {id:string}[])=>events.some(event=>event.id===requested)?requested:events[0]?.id??'';
export const ownerPredictionLink=(id:string,from:string|null)=>query('/universal-prediction-admin',{id:validEventId(id),from:from==='adaptive-predictions'?'adaptive-predictions':'telegram'});
