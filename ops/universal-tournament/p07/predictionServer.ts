import type { GroupPgConnection } from '../../../src/postgresTournamentGroupStore.ts';
import { acceptsPrediction, equalPrediction, officialPredictionValue, predictionMatch, type PredictionSpec, type PredictionValue } from '../../../src/universalPrediction.ts';
import type { PublishedTournament } from '../../../src/publishedTournament.ts';
import { matchLabels } from '../../../src/publishedTournament.ts';
import { readTournamentRules } from '../../../src/tournamentRules.ts';
import { readActivePublication } from '../p06/publicationServer.ts';
import { projectPublication, type PublicationEvent } from '../p06/projectPublication.ts';
import { readLegacyMenchPrediction } from './legacyMenchProjection.ts';
import { recordRegistry, registryProfile } from './registry.ts';

type Query = GroupPgConnection['query'];
type Session = {auth:{getUser():Promise<{data:{user:{id:string}|null};error:unknown}>}};
type Question = {id:string;title:string;status:string;closes_at:string;spec:PredictionSpec};
type Event = PublicationEvent & {locked:boolean};
class Rejected extends Error { constructor(readonly status:number, message:string) { super(message); } }
const uuid = (value:unknown):value is string => typeof value==='string' && /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(value);
const reject = (status:number,message:string):never => { throw new Rejected(status,message); };
const json = (data:unknown,status=200) => Response.json(data,{status,headers:{'Cache-Control':'no-store'}});
const conflict = () => reject(409,'وضعیت فعلی مسابقه یا پیش‌بینی اجازهٔ این عملیات را نمی‌دهد.');
const specSections = {roster:true,memberNames:false,groups:true,groupResults:true,knockout:true,knockoutResults:true};

async function active(query:Query,id:string,restricted=false) {
  if(restricted) {
    const row=(await query<{document:PublishedTournament}>('select document from private.p08_read_publication($1::uuid)',[id])).rows[0];
    return row?.document??reject(404,'نسخهٔ عمومی در دسترس نیست.');
  }
  try {return await readActivePublication(query,id);}
  catch (error) {
    if ((error as {status?:number}).status===404) return reject(404,'نسخهٔ عمومی در دسترس نیست.');
    throw error;
  }
}
function makeSpec(doc:PublishedTournament, body:Record<string,unknown>, rules:unknown): PredictionSpec {
  if (body.type==='custom') {
    const choices=body.choices;
    if (!Array.isArray(choices)||choices.length<2||choices.length>20||
        choices.some(choice=>typeof choice!=='string'||!choice.trim()||choice.length>120)||
        new Set(choices.map(choice=>choice.trim())).size!==choices.length) return reject(400,'گزینه‌ها معتبر نیستند.');
    return {kind:'custom',options:choices.map((label,index)=>({id:String(index+1),label:label.trim()}))};
  }
  if (body.type==='champion') {
    const options=(doc.roster??[]).flatMap(entry=>entry.publicId&&entry.displayName?[{id:entry.publicId,label:entry.displayName}]:[]);
    if (options.length<2) return conflict();
    return {kind:'champion',options};
  }
  if ((body.type!=='winner'&&body.type!=='score')||(body.phase!=='group'&&body.phase!=='knockout')) return reject(400,'نوع پیش‌بینی معتبر نیست.');
  const match=(body.phase==='group'?doc.groupMatches:doc.knockoutMatches)?.find(item=>item.matchId===body.matchId);
  const a=match?.slots[0].entrant?.publicId,b=match?.slots[1].entrant?.publicId;
  if (!match||!a||!b) return conflict();
  const names=matchLabels(match);
  const options=[{id:a,label:names[0]},{id:b,label:names[1]}];
  if(body.phase==='group'&&body.type==='winner'&&match.stage==='group'&&readTournamentRules(rules)?.group?.score.allow_draw) options.push({id:'draw',label:'مساوی'});
  return {kind:body.type,phase:body.phase,matchId:match.matchId,options};
}

function ensureOpen(doc:PublishedTournament,spec:PredictionSpec,close:number,legacy=false) {
  if (doc.status==='completed'||doc.status==='cancelled') return conflict();
  if (spec.kind==='champion'&&doc.podium?.some(rank=>rank.placement===1)) return conflict();
  if (legacy && (spec.kind!=='winner'||spec.phase!=='knockout')) return conflict();
  if ('matchId' in spec) {
    const match=predictionMatch(doc,spec);
    if (!match||match.result||(legacy&&!match.scheduledAt)||(match.scheduledAt&&close>Date.parse(match.scheduledAt))) return conflict();
  }
}

export function createPredictionServer(connect:()=>Promise<GroupPgConnection>, authenticate:(request:Request)=>Session, restrictedPublicRead=false) {
  return async (request:Request):Promise<Response>=>{
    const url=new URL(request.url);
    const id=url.searchParams.get('id'), player=url.searchParams.get('player');
    const ownerRoute=url.pathname==='/api/universal-prediction-admin';
    if (!['GET','POST'].includes(request.method)) return json({error:'روش درخواست معتبر نیست.'},405);
    if (!(ownerRoute&&request.method==='GET'&&uuid(player))&&!uuid(id)) return json({error:'مسابقه معتبر نیست.'},404);
    const session=await authenticate(request).auth.getUser();
    const actor=session.error?undefined:session.data.user?.id;
    if ((ownerRoute||request.method==='POST')&&!uuid(actor)) return json({error:'ابتدا وارد حساب شوید.'},401);
    const db=await connect();
    try {
      await db.query('begin');
      const query:Query=(sql,values)=>db.query(sql,values);
      if (actor) await query("select set_config('request.jwt.claim.sub',$1,true)",[actor]);
      if (ownerRoute && !(await query<{owner:boolean}>("select private.has_role(array['owner']) owner")).rows[0]?.owner)
        return reject(403,'دسترسی مالک لازم است.');
      const run=async()=>{
        if (ownerRoute&&request.method==='GET'&&uuid(player)) return registryProfile(query,player);
        const restricted=restrictedPublicRead&&!ownerRoute;
        const event=(await query<Event>(restricted?'select id,status from private.p08_prediction_event($1::uuid)':`select t.id,t.title,t.status,c.rules,c.roster_locked_at is not null locked,
          coalesce(t.platform_settings->>'publicBracket'='true',false) public_bracket,false archived
          from public.tournaments t join private.p02_registration_config c on c.tournament_id=t.id
          where t.id=$1 and c.roster_locked_at is not null for update of t`,[id])).rows[0];
        const legacyDoc=event?undefined:await readLegacyMenchPrediction(query,id!,restrictedPublicRead);
        if (!event&&!legacyDoc) return reject(404,'مسابقه در دسترس نیست.');
        const eventId=event?.id??legacyDoc!.id;
        const status=event?.status??legacyDoc!.status;
        const legacy=Boolean(legacyDoc);
        if (request.method==='GET') {
          if (!ownerRoute&&!legacy) await active(query,eventId,restricted);
          const questions=(await query<Question & {is_open:boolean}>(`select q.*,a.answer as own_answer,
            q.status='published' and q.closes_at>clock_timestamp() and $4 not in ('completed','cancelled') is_open
            from private.p07_question q left join private.p07_answer a on a.question_id=q.id and a.user_id=$3
            where q.tournament_id=$1 and ($2 or q.status<>'draft') order by q.closes_at,q.id`,
            [eventId,ownerRoute,actor??null,status])).rows;
          if (!legacyDoc) return {questions};
          return {questions:questions.map(q=>{
            try { ensureOpen(legacyDoc,q.spec,Date.parse(q.closes_at),true); return q; }
            catch { return {...q,is_open:false}; }
          }),...(ownerRoute?{legacyDoc}: {})};
        }
        let body:Record<string,unknown>;
        try { body=await request.json(); } catch { return reject(400,'درخواست معتبر نیست.'); }
        if (!body||typeof body!=='object') return reject(400,'درخواست معتبر نیست.');
        if (ownerRoute&&body.kind==='registry') {
          if(!event||event.status!=='completed'||!await recordRegistry(query,eventId,actor!,event.rules)) return conflict();
          return {recorded:true};
        }
        const published=legacyDoc??await active(query,eventId,restricted);
        const live=()=>event?projectPublication(query,{...event,public_bracket:true},specSections,published.revision):published;
        if(ownerRoute&&body.kind==='create') {
          const close=typeof body.close==='string'?Date.parse(body.close):NaN;
          if(typeof body.title!=='string'||!body.title.trim()||body.title.length>160||!Number.isFinite(close))
            return reject(400,'عنوان و مهلت معتبر لازم است.');
          const spec=makeSpec(published,body,event?.rules);
          ensureOpen(await live(),spec,close,legacy);
          const created=(await query(`insert into private.p07_question(tournament_id,title,closes_at,spec)
            select $1,$2,$3,$4 where $3::timestamptz>clock_timestamp() returning id`,
            [id,body.title.trim(),new Date(close).toISOString(),JSON.stringify(spec)])).rows[0];
          return created??conflict();
        }
        if(!uuid(body.question)) return reject(400,'شناسهٔ سؤال معتبر نیست.');
        const q=(await query<Question>('select * from private.p07_question where id=$1 and tournament_id=$2'+(restricted?'':' for update'),[body.question,id])).rows[0];
        if(!q||(!ownerRoute&&q.status==='draft')) return reject(404,'سؤال در دسترس نیست.');
        const close=new Date(q.closes_at).getTime();
        if(!ownerRoute&&body.kind==='answer') {
          if(q.status!=='published'||!acceptsPrediction(q.spec,body.answer)) return conflict();
          ensureOpen(published,q.spec,close,legacy);
          if(restricted) {
            if(!(await query<{allowed:boolean}>('select private.p08_prediction_open($1::uuid) allowed',[q.id])).rows[0]?.allowed) return conflict();
          } else ensureOpen(await live(),q.spec,close,legacy);
          const rows=await query(`insert into private.p07_answer(question_id,user_id,answer)
            select $1,$2,$3 where $4::timestamptz>clock_timestamp()
            on conflict do nothing returning question_id`,[q.id,actor,JSON.stringify(body.answer),q.closes_at]);
          if(!rows.rows.length) return conflict();
          return {submitted:true};
        }
        if(!ownerRoute) return reject(403,'دسترسی مالک لازم است.');
        if(body.kind==='publish') {
          if(q.status!=='draft') return conflict();
          ensureOpen(published,q.spec,close,legacy);
          ensureOpen(await live(),q.spec,close,legacy);
          if(!(await query("update private.p07_question set status='published' where id=$1 and closes_at>clock_timestamp() returning id",[q.id])).rows.length)
            return conflict();
          return {published:true};
        }
        if(body.kind==='close'&&q.status==='published') {
          await query("update private.p07_question set status='closed' where id=$1",[q.id]);
          return {closed:true};
        }
        if(q.status==='draft'||(q.status!=='closed'&&status!=='completed'&&status!=='cancelled'&&
          !(await query<{expired:boolean}>('select $1::timestamptz<=clock_timestamp() expired',[q.closes_at])).rows[0]?.expired)) return conflict();
        if(body.kind==='custom-key'&&q.spec.kind==='custom') {
          if(!acceptsPrediction(q.spec,body.answer)||typeof body.reason!=='string'||!body.reason.trim()||body.reason.length>500)
            return reject(400,'گزینه و دلیل معتبر لازم است.');
          await query(`insert into private.p07_custom_key(question_id,revision,answer,reason,actor)
            select $1,coalesce(max(revision),0)+1,$2,$3,$4 from private.p07_custom_key where question_id=$1`,
            [q.id,body.answer,body.reason.trim(),actor]);
          return {recorded:true};
        }
        if(body.kind!=='preview'&&body.kind!=='record') return reject(400,'عملیات معتبر نیست.');
        const custom=q.spec.kind==='custom'?(await query<{revision:number;answer:string}>(
          'select revision,answer from private.p07_custom_key where question_id=$1 order by revision desc limit 1',[q.id])).rows[0]:undefined;
        const answer=q.spec.kind==='custom'?custom?.answer:officialPredictionValue(published,q.spec);
        if(answer===undefined) return conflict();
        const key=custom?'custom:'+custom.revision:'publication:'+published.revision;
        const submitted=(await query<{answer:PredictionValue}>('select answer from private.p07_answer where question_id=$1',[q.id])).rows;
        const result={key,answer,total:submitted.length,correct:submitted.filter(row=>equalPrediction(row.answer,answer)).length};
        if(body.kind==='record') {
          if(body.key!==key) return conflict();
          await query(`insert into private.p07_evaluation(question_id,source_key,evaluation,actor)
            values($1,$2,$3,$4) on conflict do nothing`,[q.id,key,JSON.stringify(result),actor]);
        }
        return result;
      };
      const result=await run();
      await db.query('commit');
      return json(result);
    } catch (error) {
      await db.query('rollback');
      return error instanceof Rejected?json({error:error.message},error.status):json({error:'عملیات انجام نشد.'},500);
    } finally {db.release();}
  };
}
