import type { GroupPgConnection } from '../../../src/postgresTournamentGroupStore.ts';
import { telegramTemplates, type PublicationSections, type PublishedTournament, type TelegramTemplate } from '../../../src/publishedTournament.ts';
import { createTelegramIdentities, renderTournamentTelegram, type TelegramRegistration, type TelegramMember } from '../../../src/publishedTournamentTelegram.ts';
import { projectPublication, type PublicationEvent } from './projectPublication.ts';

const fields=['roster','memberNames','groups','groupResults','knockout','knockoutResults'] as const;
const isUuid=(id:string)=>/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(id);
type Query=GroupPgConnection['query'];
type Session={auth:{getUser():Promise<{data:{user:{id:string}|null};error:unknown}>}};
export type TelegramDestination='test_group'|'main_channel';
export type Sender=(text:string,destination:TelegramDestination)=>Promise<void>;
export type DeliveryOptions={destinations:readonly TelegramDestination[];send:Sender};
class RequestError extends Error {constructor(public status:number,message:string){super(message)}}
const missing=()=>new RequestError(404,'نسخهٔ عمومی برای این مسابقه در دسترس نیست.');
const ownerOnly=()=>new RequestError(403,'این عملیات فقط برای مالک مجاز است.');
const json=(value:unknown,status=200)=>Response.json(value,{status,headers:{'Cache-Control':'no-store'}});

function sectionOptions(value:unknown):PublicationSections {
  if(!value||typeof value!=='object'||fields.some(field=>typeof (value as Record<string,unknown>)[field]!=='boolean'))
    throw new RequestError(400,'بخش‌های انتشار معتبر نیستند.');
  const supplied=value as PublicationSections;
  return {roster:supplied.roster,memberNames:supplied.roster&&supplied.memberNames,groups:supplied.groups,
    groupResults:supplied.groups&&supplied.groupResults,knockout:supplied.knockout,
    knockoutResults:supplied.knockout&&supplied.knockoutResults};
}
async function previewKey(revision:number,template:TelegramTemplate,pages:string[]) {
  const hash=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(JSON.stringify([revision,template,pages])));
  return Array.from(new Uint8Array(hash),byte=>byte.toString(16).padStart(2,'0')).join('');
}

export async function readActivePublication(query:Query,id:string,lock=false) {
  const row=(await query<{document:PublishedTournament;status:string;archived:boolean;public_bracket:boolean}>(`
    select p.document,t.status,coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed' archived,
      coalesce(t.platform_settings->>'publicBracket'='true',false) public_bracket
    from private.p06_publication p join public.tournaments t on t.id=p.tournament_id
    where p.tournament_id=$1 and p.active and private.is_tournament_public(t.id)
    ${lock?'for update of t':''}`,[id])).rows[0];
  if(!row)throw missing();
  const doc={...row.document,status:row.status,archived:row.archived};
  if(!row.public_bracket){delete doc.bracket;delete doc.knockoutMatches;delete doc.podium;}
  return doc;
}

export function createPublicationServer(connect:()=>Promise<GroupPgConnection>,authenticate:(request:Request)=>Session,delivery?:DeliveryOptions,restrictedPublicRead=false) {
  async function transaction<T>(actor:string|undefined,run:(query:Query)=>Promise<T>):Promise<T> {
    const db=await connect();
    try {
      await db.query('begin');
      if(actor){
        await db.query("select set_config('request.jwt.claim.sub',$1,true)",[actor]);
        const role=await db.query<{owner:boolean}>("select private.has_role(array['owner']) as owner");
        if(!role.rows[0]?.owner)throw ownerOnly();
      }
      const result=await run((sql,values)=>db.query(sql,values));
      await db.query('commit');
      return result;
    } catch(error) {
      await db.query('rollback');
      throw error;
    } finally { db.release(); }
  }

  return async (request:Request):Promise<Response>=>{
    try {
      const url=new URL(request.url);
      const id=url.searchParams.get('id');
      if(id!==null&&!isUuid(id))throw missing();
      if(url.pathname==='/api/published-tournaments'&&request.method==='GET'){
        if(restrictedPublicRead)return json(await transaction(undefined,async query=>{
          if(id){
            const row=(await query<{document:PublishedTournament}>(
              'select document from private.p08_read_publication($1::uuid)',[id])).rows[0];
            if(!row)throw missing();
            return row.document;
          }
          return (await query(`select id,title,status,archived,team
            from private.p08_read_publication(null::uuid) order by published_at desc,id`)).rows;
        }));
        if(id)return json(await transaction(undefined,query=>readActivePublication(query,id)));
        return json(await transaction(undefined,async query=>(await query(`
          select t.id,p.document->>'title' title,t.status,
            coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed' archived,
            coalesce((p.document->>'team')::boolean,false) team
          from private.p06_publication p join public.tournaments t on t.id=p.tournament_id
          where p.active and private.is_tournament_public(t.id) order by p.published_at desc,t.id`)).rows));
      }
      if(url.pathname!=='/api/tournament-announcements')throw missing();
      const session=await authenticate(request).auth.getUser();
      const actor=session.data.user?.id;
      if(session.error||!actor||!isUuid(actor))throw new RequestError(401,'ابتدا وارد حساب مالک شوید.');
      if(request.method==='GET'&&!id)return json(await transaction(actor,async query=>({
        events:(await query(`select t.id,t.title,t.status,coalesce(p.active,false) active
          from private.p02_registration_config c join public.tournaments t on t.id=c.tournament_id
          left join private.p06_publication p on p.tournament_id=t.id
          where private.is_tournament_public(t.id) order by t.title`)).rows, deliveryEnabled:Boolean(delivery?.destinations.length),destinations:delivery?.destinations??[],
      })));
      if(!id)throw missing();
      const template=url.searchParams.get('template') as TelegramTemplate;
      const preview=async(query:Query,lock=false)=>{
        if(!telegramTemplates.includes(template))throw new RequestError(400,'قالب اطلاعیه معتبر نیست.');
        const snapshot=await readActivePublication(query,id,lock);
        // Use the same safe public projection as the IR website for the current
        // roster and progressed bracket. Keep the existing revision/send lock.
        let doc=snapshot;
        if(restrictedPublicRead){
          const visible=(await query<{document:PublishedTournament}>(
            'select document from private.p08_read_publication($1::uuid)',[id])).rows[0]?.document;
          if(!visible||visible.id!==snapshot.id||visible.revision!==snapshot.revision)throw missing();
          doc=visible;
        }
        // Telegram is an owner-only preview, independent from public section toggles.
        // Preserve the actual public revision and send lock while gathering complete
        // official data. Never make these additional sections public here.
        const event=(await query<PublicationEvent & {starts_at?:string}>(`select t.id,t.title,t.status,t.starts_at,c.rules,
           coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed' archived,
           coalesce(t.platform_settings->>'publicBracket'='true',false) public_bracket
           from public.tournaments t join private.p02_registration_config c on c.tournament_id=t.id
           where t.id=$1 and private.is_tournament_public(t.id)`,[id])).rows[0];
        if(!event)throw missing();
        const full=await projectPublication(query,event,{roster:true,memberNames:true,groups:true,groupResults:true,knockout:true,knockoutResults:true},snapshot.revision);
        // Use the canonical current public projection when it contains a newer
        // officially published read model (including pre-drawn rank slots).
        doc={...full,...doc, roster:full.roster, gameCode:doc.gameCode??full.gameCode,
          groupDrawAllowed:doc.groupDrawAllowed??full.groupDrawAllowed,
          ...(event.starts_at?{startsAt:new Date(event.starts_at).toISOString()}:{}),
          groups:full.groups??doc.groups,groupMatches:full.groupMatches??doc.groupMatches,
          knockoutMatches:doc.knockoutMatches?.length?doc.knockoutMatches:full.knockoutMatches,
          podium:doc.podium?.length?doc.podium:full.podium};
        // Owner-only lookup; no public projection or database records are modified.
        const registrations=(await query<TelegramRegistration>(`
          select r.id::text id,r.display_name,r.plato_id,to_jsonb(r)->>'team_name' team_name
          from public.registrations r where r.tournament_id=$1
            and r.status in ('approved','registered') and not r.is_reserve order by r.id`,[id])).rows;
        const members=doc.team&&doc.roster?.some(entry=>entry.members?.length)?(await query<TelegramMember>(`
          select m.registration_id::text registration_id,m.plato_id,to_jsonb(m)->>'display_name' name
          from public.registration_members m join public.registrations r
            on r.id=m.registration_id and r.tournament_id=m.tournament_id
          where r.tournament_id=$1 and r.status in ('approved','registered') and not r.is_reserve`,[id])).rows:[];
        const pages=renderTournamentTelegram(doc,template,createTelegramIdentities(doc,registrations,members));
        const history=delivery? (await query<{destination:TelegramDestination|null;state:string;part:number;revision:number;template:string;created_at:string}>(
          'select destination,state,part,revision,template,created_at from private.p06_delivery where tournament_id=$1 order by created_at desc limit 30',[id])).rows : [];
        return {revision:doc.revision,pages,key:await previewKey(doc.revision,template,pages),deliveryEnabled:Boolean(delivery?.destinations.length),destinations:delivery?.destinations??[],history};
      };
      if(request.method==='GET')return json(await transaction(actor,query=>preview(query)));
      if(request.method!=='POST')throw new RequestError(405,'روش درخواست پشتیبانی نمی‌شود.');
      const body=await request.json();
      if(body?.kind==='publish'){
        const sections=sectionOptions(body.sections);
        return json(await transaction(actor,async query=>{
          const event=(await query<PublicationEvent>(`select t.id,t.title,t.status,c.rules,
              coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed' archived,
              coalesce(t.platform_settings->>'publicBracket'='true',false) public_bracket
            from public.tournaments t join private.p02_registration_config c on c.tournament_id=t.id
            where t.id=$1 and private.is_tournament_public(t.id) for update of t`,[id])).rows[0];
          if(!event)throw missing();
          const previous=(await query<{revision:number}>('select revision from private.p06_publication where tournament_id=$1',[id])).rows[0];
          const revision=(previous?.revision??0)+1;
          const doc=await projectPublication(query,event,sections,revision);
          await query(`insert into private.p06_publication(tournament_id,revision,document,published_by) values($1,$2,$3,$4)
              on conflict(tournament_id) do update set document=excluded.document,revision=excluded.revision,
                published_by=excluded.published_by,active=true,published_at=clock_timestamp()`,
            [id,revision,JSON.stringify(doc),actor]);
          return {revision};
        }));
      }
      if(body?.kind==='revoke')return json(await transaction(actor,async query=>{
        await query('select id from public.tournaments where id=$1 for update',[id]);
        await query('update private.p06_publication set active=false where tournament_id=$1',[id]);
        return {active:false};
      }));
      if(body?.kind!=='send'||body.confirmed!==true||!Number.isInteger(body.part)||body.part<0)
        throw new RequestError(400,'تأیید دستی و شمارهٔ بخش پیام لازم است.');
      const destination=body.destination as TelegramDestination;
      const reservation=await transaction(actor,async query=>{
        if(!delivery)throw new RequestError(409,'مسیر ارسال در این محیط غیرفعال است.');
        if(!delivery.destinations.includes(destination))throw new RequestError(400,'مقصد ارسال معتبر و مجاز نیست.');
        const packet=await preview(query,true);
        const text=packet.pages[body.part];
        if(packet.key!==body.key||!text)throw new RequestError(409,'پیش‌نمایش تغییر کرده است. دوباره بررسی کنید.');
        const historical=await query(`select 1 from private.p06_delivery where tournament_id=$1 and revision=$2 and template=$3 and part=$4 and destination is null`,[id,packet.revision,template,body.part]);
        if(historical.rows.length)throw new RequestError(409,'سابقهٔ ارسال با مقصد نامشخص وجود دارد؛ ابتدا بررسی کنید.');
        const inserted=await query(`insert into private.p06_delivery(tournament_id,revision,template,part,actor_id,state,destination)
          values($1,$2,$3,$4,$5,'reserved',$6) on conflict do nothing`,[id,packet.revision,template,body.part,actor,destination]);
        if(inserted.rowCount!==1)throw new RequestError(409,'برای این بخش قبلاً درخواست ارسال ثبت شده است.');
        return {text,revision:packet.revision,part:body.part};
      });
      // Call the configured transport once. An ambiguous failure is never retried automatically.
      const delivered=await transaction(actor,async query=>{
        let confirmed=false;
        try {
          const live=await preview(query,true);
          if(live.key===body.key && live.revision===reservation.revision) {
            await delivery!.send(reservation.text,destination);
            confirmed=true;
          }
        } catch { /* do not retry an ambiguous attempt */ }
        const updated=await query(`update private.p06_delivery set state=$5 where tournament_id=$1 and revision=$2 and template=$3 and part=$4 and destination=$6 and state='reserved'`,
          [id,reservation.revision,template,reservation.part,confirmed?'sent':'unconfirmed',destination]);
        if(updated.rowCount!==1)throw new RequestError(409,'سابقهٔ ارسال نیازمند بررسی است؛ دوباره ارسال نکنید.');
        return confirmed;
      });
      return json({sent:delivered,destination,state:delivered?'sent':'unconfirmed'},delivered?200:502);
    } catch(error){
      if(error instanceof RequestError)return json({error:error.message},error.status);
      if(error instanceof SyntaxError)return json({error:'درخواست معتبر نیست.'},400);
      return json({error:'انجام عملیات انتشار ممکن نبود.'},409);
    }
  };
}

