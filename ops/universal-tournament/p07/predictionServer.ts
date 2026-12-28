import type { GroupPgConnection } from '../../../src/postgresTournamentGroupStore.ts';
import { acceptsPrediction, equalPrediction, officialPredictionValue, predictionMatch, parsePredictionRewards, type PredictionRewards, type PredictionRewardState, type PredictionSpec, type PredictionValue } from '../../../src/universalPrediction.ts';
import type { PublishedTournament } from '../../../src/publishedTournament.ts';
import { predictionCoverage, championWindow, publicPredictionEntrants, readyPredictionMatch } from '../../../src/predictionCoverage.ts';
import { matchLabels } from '../../../src/publishedTournament.ts';
import { readTournamentRules } from '../../../src/tournamentRules.ts';
import { readActivePublication } from '../p06/publicationServer.ts';
import { projectPublication, type PublicationEvent } from '../p06/projectPublication.ts';
import { readLegacyMenchPrediction } from './legacyMenchProjection.ts';
import { recordRegistry, registryProfile } from './registry.ts';

type Query = GroupPgConnection['query'];
type Session = {auth:{getUser():Promise<{data:{user:{id:string}|null};error:unknown}>}};
type Question = {id:string;title:string;status:string;closes_at:string;opens_at?:string|null;spec:PredictionSpec};
type Event = PublicationEvent & {locked:boolean;starts_at?:string};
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
    const options=publicPredictionEntrants(doc).flatMap(entry=>entry.publicId&&entry.displayName?[{id:entry.publicId,label:entry.displayName,...(entry.platoId?{platoId:entry.platoId}:{})}]:[]);
    if (options.length<2) return conflict();
    return {kind:'champion',options};
  }
  if ((body.type!=='winner'&&body.type!=='score')||(body.phase!=='group'&&body.phase!=='knockout')) return reject(400,'نوع پیش‌بینی معتبر نیست.');
  const match=(body.phase==='group'?doc.groupMatches:doc.knockoutMatches)?.find(item=>item.matchId===body.matchId);
  const a=match?.slots[0].entrant?.publicId,b=match?.slots[1].entrant?.publicId;
  if (!match||!a||!b||!readyPredictionMatch(match)) return conflict();
  const names=matchLabels(match);
  const options=[{id:a,label:names[0],...(match.slots[0].entrant?.platoId?{platoId:match.slots[0].entrant.platoId}:{})},{id:b,label:names[1],...(match.slots[1].entrant?.platoId?{platoId:match.slots[1].entrant.platoId}:{})}];
  const parsed=readTournamentRules(rules);
  const scoreRule=body.phase==='group'?parsed?.group?.score:parsed?.knockout.stage_scores[match.stage==='preliminary'||match.stage==='final'||match.stage==='third_place'?match.stage:'round']??parsed?.knockout.score;
  if(body.phase==='group'&&body.type==='winner'&&match.stage==='group'&&readTournamentRules(rules)?.group?.score.allow_draw) options.push({id:'draw',label:'مساوی'});
  return {kind:body.type,phase:body.phase,matchId:match.matchId,options,...(body.type==='score'&&scoreRule&&parsed?.team?.mode!=='member_matrix'?{scoreRule}:{})};
}

function parseWindow(rawOpen:unknown,rawClose:unknown,maxClose:number){
  const close=typeof rawClose==='string'?Date.parse(rawClose):NaN;
  const open=rawOpen==null?null:typeof rawOpen==='string'?Date.parse(rawOpen):NaN;
  if(!Number.isFinite(close)||close<=Date.now()||close>maxClose||open!==null&&(!Number.isFinite(open)||open>=close))
    return reject(400,'زمان شروع باید پیش از پایان باشد؛ پایان در آینده و حداکثر تا زمان مجاز پیش‌بینی باشد.');
  return {open:open===null?null:new Date(open).toISOString(),close:new Date(close).toISOString()};
}

function ensureOpen(doc:PublishedTournament,spec:PredictionSpec,close:number,legacy=false,validateWindow=true) {
  if (doc.status==='completed'||doc.status==='cancelled') return conflict();
  if(spec.kind==='champion'){const final=championWindow(Date.now(),doc);if(final.blocked||validateWindow&&final.latestClose&&close>Date.parse(final.latestClose)||!spec.options.every(o=>publicPredictionEntrants(doc).some(e=>e.publicId===o.id&&e.displayName===o.label)))return conflict();}
  if (legacy && (spec.kind!=='winner'||spec.phase!=='knockout')) return conflict();
  if ('matchId' in spec) {
    const match=predictionMatch(doc,spec);
    if (!match||!readyPredictionMatch(match)||(legacy&&!match.scheduledAt)||(match.scheduledAt&&close>Date.parse(match.scheduledAt))) return conflict();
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
        const event=(await query<Event>(restricted?'select id,status from private.p08_prediction_event($1::uuid)':`select t.id,t.title,t.status,t.starts_at,c.rules,c.roster_locked_at is not null locked,
          coalesce(t.platform_settings->>'publicBracket'='true',false) public_bracket,false archived
          from public.tournaments t join private.p02_registration_config c on c.tournament_id=t.id
          where t.id=$1 and c.roster_locked_at is not null for update of t`,[id])).rows[0];
        const legacyDoc=event?undefined:await readLegacyMenchPrediction(query,id!,restrictedPublicRead);
        if (!event&&!legacyDoc) return reject(404,'مسابقه در دسترس نیست.');
        const eventId=event?.id??legacyDoc!.id;
        const status=event?.status??legacyDoc!.status;
        const legacy=Boolean(legacyDoc);
        const rewardRow=(await query<{settings:PredictionRewards;revision:number}>('select settings,revision from private.p07_prediction_rewards where tournament_id=$1',[eventId])).rows[0];
        const readDoc=async()=>legacyDoc??{...await active(query,eventId,restrictedPublicRead),status};
        const liveDoc=(published:PublishedTournament)=>event&&!restricted?projectPublication(query,{...event,public_bracket:true},specSections,published.revision):Promise.resolve(published);
        async function plan(questions:Question[],published:PublishedTournament,rawOverrides?:unknown){
          const current=await liveDoc(published);
          const rules=readTournamentRules(event?.rules);
          const coverage=predictionCoverage(published,questions.map(q=>q.spec),Date.now(),event?.starts_at?new Date(event.starts_at).toISOString():undefined,legacy,Boolean(rules)&&rules?.team?.mode!=='member_matrix',current);
          const baseItems=coverage.items.flatMap(item=>{
            try {if(item.type==='champion'&&restrictedPublicRead&&!event?.public_bracket)return [];const spec=makeSpec(published,item,event?.rules);ensureOpen(current,spec,Date.parse(item.close),legacy);return [{...item,spec}];}catch{return [];}
          });
          // Scope both proposed and persisted drafts by stable question identity.
          const cutoffKey=(spec:PredictionSpec)=>spec.kind==='champion'?'champion':spec.kind==='custom'?'custom':spec.phase+'|'+spec.matchId;
          const all=predictionCoverage(published,[],Date.now(),event?.starts_at?new Date(event.starts_at).toISOString():undefined,legacy,Boolean(rules)&&rules?.team?.mode!=='member_matrix',current);
          const saved=questions.flatMap(q=>{
            if(q.status!=='draft'||q.spec.kind==='custom')return [];
            const official=all.items.find(i=>i.type===q.spec.kind&&cutoffKey(q.spec)===(i.type==='champion'?'champion':i.phase+'|'+i.matchId));
            if(!official)return [];
            try{
              const canonical=makeSpec(published,official,event?.rules);
              if(canonical.options.length!==q.spec.options.length||canonical.options.some((o,i)=>o.id!==q.spec.options[i]?.id||o.label!==q.spec.options[i]?.label||o.platoId!==q.spec.options[i]?.platoId))return [];
              if(q.spec.kind==='champion'&&restrictedPublicRead&&!event?.public_bracket)return [];
              ensureOpen(published,q.spec,Date.parse(official.close),legacy);ensureOpen(current,q.spec,Date.parse(official.close),legacy);
              return [{...official,title:q.title,spec:q.spec,close:new Date(q.closes_at).toISOString(),open:q.opens_at?new Date(q.opens_at).toISOString():null,latestClose:official.latestClose===undefined?official.close:official.latestClose,draftId:q.id}];
            }catch{return [];}
          });
          const editable=[...baseItems.map(i=>({...i,open:null as string|null,latestClose:i.latestClose===undefined?i.close:i.latestClose,draftId:undefined as string|undefined})),...saved];
          const overrides=new Map<string,{open:string|null;close:string}>();
          if(rawOverrides!==undefined){
            if(!Array.isArray(rawOverrides)||rawOverrides.length>editable.length)return reject(400,'زمان‌بندی انتخاب‌شده معتبر نیست.');
            for(const override of rawOverrides){
              if(!override||typeof override.key!=='string'||overrides.has(override.key))return reject(400,'زمان‌بندی انتخاب‌شده معتبر نیست.');
              const matches=editable.filter(item=>cutoffKey(item.spec)===override.key);
              if(!matches.length)return reject(409,'فهرست تغییر کرده است؛ تازه‌سازی کنید.');
              overrides.set(override.key,parseWindow(override.open,override.close,Math.min(...matches.map(i=>i.latestClose?Date.parse(i.latestClose):Infinity))));
            }
          }
          const configured=editable.map(i=>({...i,...overrides.get(cutoffKey(i.spec))}));
          const validDraft=(i:typeof configured[number])=>Date.parse(i.close)>Date.now()&&(!i.latestClose||Date.parse(i.close)<=Date.parse(i.latestClose))&&(!i.open||Date.parse(i.open)<Date.parse(i.close));
          const items=configured.filter(i=>!i.draftId&&validDraft(i));
          const drafts=configured.filter(i=>i.draftId&&validDraft(i)).map(i=>i.draftId!);
          const bytes=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(JSON.stringify([eventId,published.revision,rewardRow?.revision??0,configured,questions.map(q=>[q.id,q.status,q.opens_at??null,q.closes_at,q.spec])])));
          const key=Array.from(new Uint8Array(bytes),b=>b.toString(16).padStart(2,'0')).join('');
          return {...coverage,items,drafts,key,editable:configured,overrides:[...overrides].map(([key,window])=>({key,...window}))};

        }
        if (request.method==='GET') {
          let doc:PublishedTournament|undefined;
          try{doc=await readDoc();}catch(e){if(!ownerRoute||!(e instanceof Rejected)||e.status!==404)throw e;}
          const questions=(await query<Question & {is_open:boolean;is_scheduled?:boolean}>(`select q.*,a.answer as own_answer,
            q.status='published' and (q.opens_at is null or q.opens_at<=clock_timestamp()) and q.closes_at>clock_timestamp() and $4 not in ('completed','cancelled') is_open,
            q.status='published' and q.opens_at>clock_timestamp() and q.closes_at>clock_timestamp() and $4 not in ('completed','cancelled') is_scheduled
            from private.p07_question q left join private.p07_answer a on a.question_id=q.id and a.user_id=$3
            where q.tournament_id=$1 and ($2 or q.status<>'draft') order by q.closes_at,q.id`,
            [eventId,ownerRoute,actor??null,status])).rows;
          if(!doc)return {questions:questions.map(q=>({...q,is_open:false}))};
          const currentDoc=doc;
          const visible=questions.map(q=>{
            try { if(q.is_open||q.is_scheduled)ensureOpen(currentDoc,q.spec,Date.parse(q.closes_at),legacy,false); return q; }
            catch { return {...q,is_open:false,is_scheduled:false}; }
          }).map(q=>({...q,...(!ownerRoute&&!q.is_open&&!q.is_scheduled&&q.spec.kind!=='custom'?{official_answer:officialPredictionValue(currentDoc,q.spec)}:{})}));
          const reward:PredictionRewardState={settings:rewardRow?.settings??null,revision:rewardRow?.revision??0,locked:questions.some(q=>q.status!=='draft')};
          if(reward.settings&&reward.locked){
            const official=Object.fromEntries(questions.flatMap(q=>{
              if(q.spec.kind==='custom'||q.status==='draft'||q.status!=='closed'&&Date.parse(q.closes_at)>Date.now())return [];
              const value=officialPredictionValue(doc!,q.spec);
              return value===undefined?[]:[[q.id,value]];
            }));
            const ranking=(await query<{ranking:Omit<NonNullable<PredictionRewardState['standings']>,'final'>|null}>('select private.p07_prediction_standings($1::uuid,$2::jsonb) ranking',[eventId,JSON.stringify(official)])).rows[0]?.ranking;
            if(ranking)reward.standings={...ranking,final:status==='completed'&&ranking.total>0&&ranking.total===ranking.resolved};
          }
          return {questions:visible,reward,...(ownerRoute?{plan:await plan(questions,doc)}:{}),...(legacyDoc&&ownerRoute?{legacyDoc}: {})};
        }
        let body:Record<string,unknown>;
        try { body=await request.json(); } catch { return reject(400,'درخواست معتبر نیست.'); }
        if (!body||typeof body!=='object') return reject(400,'درخواست معتبر نیست.');
        if (ownerRoute&&body.kind==='registry') {
          if(!event||event.status!=='completed'||!await recordRegistry(query,eventId,actor!,event.rules)) return conflict();
          return {recorded:true};
        }
        const published=await readDoc();
        const live=()=>liveDoc(published);
        if(ownerRoute&&body.kind==='final-publication'){
          if(typeof body.enabled!=='boolean'||body.confirmed!==true||body.enabled&&(typeof body.digest!=='string'||!/^([0-9a-f]{64})$/.test(body.digest)))return reject(400,'تأیید انتشار و نسخهٔ معتبر نتیجه لازم است.');
          if(!event||body.enabled&&status!=='completed')return conflict();
          const questions=(await query<Question>('select * from private.p07_question where tournament_id=$1',[eventId])).rows;
          const official=Object.fromEntries(questions.flatMap(q=>{
            if(q.spec.kind==='custom'||q.status==='draft'||q.status!=='closed'&&Date.parse(q.closes_at)>Date.now())return [];
            const value=officialPredictionValue(published,q.spec);
            return value===undefined?[]:[[q.id,value]];
          }));
          const ok=(await query<{ok:boolean}>('select private.p07_set_final_publication($1::uuid,$2::jsonb,$3,$4) ok',[eventId,JSON.stringify(official),body.enabled?body.digest:null,body.enabled])).rows[0]?.ok;
          if(!ok)return reject(409,'نتیجهٔ نهایی یا نسخهٔ پیش‌نمایش تغییر کرده است؛ صفحه را تازه‌سازی کنید.');
          return {published:body.enabled};
        }
        if(ownerRoute&&body.kind==='exclude-test'){
          if(typeof body.platoId!=='string'||!body.platoId.trim()||body.platoId.length>80||typeof body.reason!=='string'||!body.reason.trim()||body.reason.length>500||body.confirmed!==true)return reject(400,'شناسه، دلیل و تأیید مالک لازم است.');
          await query('select private.p07_exclude_test($1::uuid,$2,$3)',[eventId,body.platoId.trim(),body.reason.trim()]);
          return {excluded:true};
        }
        if(ownerRoute&&body.kind==='save-reward-settings'){
          if(status==='completed'||status==='cancelled')return conflict();
          const keys=new Set([...(published.groupMatches??[]).map(m=>'group|'+m.matchId),...(published.knockoutMatches??[]).map(m=>'knockout|'+m.matchId)]);
          const settings=parsePredictionRewards(body.settings,keys);
          if(!settings)return reject(400,'امتیازها، رتبه‌ها و شرایط جایزه را بررسی کنید.');
          if(body.revision!==(rewardRow?.revision??0))return reject(409,'تنظیمات تغییر کرده است؛ صفحه را تازه‌سازی کنید.');
          if((await query<{locked:boolean}>("select exists(select from private.p07_question where tournament_id=$1 and status<>'draft') locked",[eventId])).rows[0]?.locked)return reject(409,'پس از انتشار پیش‌بینی، قوانین جوایز قابل تغییر نیست.');
          const updated=rewardRow?await query('update private.p07_prediction_rewards set settings=$2::jsonb,revision=revision+1,updated_by=$3 where tournament_id=$1 and revision=$4 returning revision',[eventId,JSON.stringify(settings),actor,body.revision]):
            await query('insert into private.p07_prediction_rewards(tournament_id,settings,revision,updated_by) values($1,$2::jsonb,1,$3) on conflict do nothing returning revision',[eventId,JSON.stringify(settings),actor]);
          if(!updated.rows.length)return conflict();
          return {saved:true,revision:updated.rows[0]};
        }
        if(ownerRoute&&(body.kind==='preview-plan'||body.kind==='save-plan'||body.kind==='save-window'||body.kind==='publish-plan')){
          const questions=(await query<Question>('select * from private.p07_question where tournament_id=$1 order by closes_at,id for update',[id])).rows;
          const candidate=await plan(questions,published,body.overrides);
          if(body.kind==='preview-plan')return {plan:candidate};
          if(body.key!==candidate.key)return reject(409,'برنامهٔ پیش‌بینی تغییر کرده است؛ فهرست را تازه‌سازی کنید.');
          const publish=body.kind==='publish-plan';
          const targets=body.kind==='save-window'?new Set(candidate.overrides.map(o=>o.key)):undefined;
          if(targets&&!targets.size)return reject(400,'زمان‌بندی معتبر انتخاب کنید.');
          const selected=candidate.editable.filter(i=>(targets||candidate.items.some(x=>x===i)||candidate.drafts.includes(i.draftId??''))&&(!targets||targets.has(i.spec.kind==='champion'?'champion':i.spec.kind==='custom'?'custom':i.spec.phase+'|'+i.spec.matchId)));
          let created=0,updated=0,publishedCount=0;
          for(const item of selected){
            const key=item.spec.kind==='champion'?'champion':item.spec.kind==='custom'?'custom':item.spec.phase+'|'+item.spec.matchId;
            const changing=candidate.overrides.some(o=>o.key===key);
            if(item.draftId){
              if(changing){
                const result=await query("update private.p07_question set opens_at=$2::timestamptz,closes_at=$3::timestamptz where id=$1 and status='draft' returning id",[item.draftId,item.open,item.close]);
                if(!result.rows.length)return conflict();
                updated++;
              }
              if(publish&&candidate.drafts.includes(item.draftId)){
                if(!(await query("update private.p07_question set status='published' where id=$1 and status='draft' and closes_at>clock_timestamp() returning id",[item.draftId])).rows.length)return conflict();
                publishedCount++;
              }
              continue;
            }
            const inserted=await query<{id:string}>(`insert into private.p07_question(tournament_id,title,closes_at,spec,opens_at)
              select $1,$2,$3::timestamptz,$4::jsonb,$5::timestamptz where $3::timestamptz>clock_timestamp() returning id`,
              [id,item.title,item.close,JSON.stringify(item.spec),item.open]);
            if(!inserted.rows[0]?.id)return conflict();
            created++;
            if(publish){
              if(!(await query("update private.p07_question set status='published' where id=$1 and status='draft' and closes_at>clock_timestamp() returning id",[inserted.rows[0].id])).rows.length)return conflict();
              publishedCount++;
            }
          }
          return {created,updated,published:publishedCount};
        }
        if(ownerRoute&&body.kind==='create') {
          const close=typeof body.close==='string'?Date.parse(body.close):NaN;
          if(typeof body.title!=='string'||!body.title.trim()||body.title.length>160||!Number.isFinite(close))
            return reject(400,'عنوان و مهلت معتبر لازم است.');
          const spec=makeSpec(published,body,event?.rules);
          if(restrictedPublicRead&&spec.kind==='champion'&&!event?.public_bracket)return conflict();
          const current=await live();
          const final=championWindow(Date.now(),published,current);
          const deadline=spec.kind==='champion'&&final.latestClose?Date.parse(final.latestClose):Infinity;
          const window=parseWindow(body.open,body.close,deadline);
          ensureOpen(published,spec,close,legacy);ensureOpen(current,spec,close,legacy);
          const created=(await query(`insert into private.p07_question(tournament_id,title,closes_at,spec,opens_at)
            select $1,$2,$3::timestamptz,$4::jsonb,$5::timestamptz where $3::timestamptz>clock_timestamp() returning id`,
            [id,body.title.trim(),window.close,JSON.stringify(spec),window.open])).rows[0];
          return created??conflict();
        }
        if(!uuid(body.question)) return reject(400,'شناسهٔ سؤال معتبر نیست.');
        const q=(await query<Question>('select * from private.p07_question where id=$1 and tournament_id=$2'+(restricted?'':' for update'),[body.question,id])).rows[0];
        if(!q||(!ownerRoute&&q.status==='draft')) return reject(404,'سؤال در دسترس نیست.');
        const close=new Date(q.closes_at).getTime();
        if(!ownerRoute&&body.kind==='answer') {
          if(q.status!=='published'||q.opens_at&&Date.parse(q.opens_at)>Date.now()||!acceptsPrediction(q.spec,body.answer)) return conflict();
          ensureOpen(published,q.spec,close,legacy,false);
          if(restricted) {
            if(!(await query<{allowed:boolean}>('select private.p08_prediction_open($1::uuid) allowed',[q.id])).rows[0]?.allowed) return conflict();
          } else ensureOpen(await live(),q.spec,close,legacy,false);
          const rows=await query(`insert into private.p07_answer(question_id,user_id,answer)
            select $1,$2,$3 where $4::timestamptz>clock_timestamp() and ($5::timestamptz is null or $5::timestamptz<=clock_timestamp())
            on conflict do nothing returning question_id`,[q.id,actor,JSON.stringify(body.answer),q.closes_at,q.opens_at??null]);
          if(!rows.rows.length) return conflict();
          return {submitted:true};
        }
        if(!ownerRoute) return reject(403,'دسترسی مالک لازم است.');
        if(body.kind==='update-window'){
          if(q.status!=='draft')return conflict();
          const final=championWindow(Date.now(),published,await live());
          const max=q.spec.kind==='champion'&&final.latestClose?Date.parse(final.latestClose):Infinity;
          const window=parseWindow(body.open,body.close,max);
          ensureOpen(published,q.spec,Date.parse(window.close),legacy);
          ensureOpen(await live(),q.spec,Date.parse(window.close),legacy);
          if(!(await query("update private.p07_question set opens_at=$2::timestamptz,closes_at=$3::timestamptz where id=$1 and status='draft' returning id",[q.id,window.open,window.close])).rows.length)return conflict();
          return {updated:true};
        }
        if(body.kind==='publish') {
          if(q.status!=='draft'||(restrictedPublicRead&&q.spec.kind==='champion'&&!event?.public_bracket)) return conflict();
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
        const evaluationDoc=legacyDoc??await active(query,eventId,false);
        const answer=q.spec.kind==='custom'?custom?.answer:officialPredictionValue(evaluationDoc,q.spec);
        if(answer===undefined) return conflict();
        const key=custom?'custom:'+custom.revision:'publication:'+evaluationDoc.revision;
        const submitted=(await query<{answer:PredictionValue}>('select answer from private.p07_answer a where question_id=$1 and not exists(select from private.p07_test_exclusion x where x.tournament_id=$2 and x.user_id=a.user_id)',[q.id,eventId])).rows;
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
