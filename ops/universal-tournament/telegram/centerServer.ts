import {validClubSelector} from '../../../src/telegramCenterClub.ts';
import type {GroupPgConnection} from '../../../src/postgresTournamentGroupStore.ts';
import {centerTemplates,renderCenterReport,type CenterTemplate,type CenterCatalog,type CenterSource,type PredictionReport,type ClosedBallot} from '../../../src/telegramCenterReports.ts';
import type {DeliveryOptions,TelegramDestination} from '../p06/publicationServer.ts';
type Session={auth:{getUser():Promise<{data:{user:{id:string}|null};error:unknown}>}};
type Query=GroupPgConnection['query'];
const uuid=(x:string)=>/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(x);
const jalali=(x:string)=>/^\d{4}-\d{2}-\d{2}$/.test(x);
class Rejected extends Error{constructor(readonly status:number,message:string){super(message)}}
const reject=(status:number,message:string):never=>{throw new Rejected(status,message)};
const json=(x:unknown,status=200)=>Response.json(x,{status,headers:{'Cache-Control':'no-store'}});
async function digest(template:CenterTemplate,selector:string,pages:string[]){
 const value=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(JSON.stringify([template,selector,pages])));
 return Array.from(new Uint8Array(value),b=>b.toString(16).padStart(2,'0')).join('');
}
export function createCentralTelegramServer(connect:()=>Promise<GroupPgConnection>,authenticate:(request:Request)=>Session,readPrediction:((id:string)=>Promise<PredictionReport>)|undefined,delivery?:DeliveryOptions){
 return async(request:Request):Promise<Response>=>{
  try{
   const {data,error}=await authenticate(request).auth.getUser();const actor=data.user?.id;
   if(error||!actor||!uuid(actor))return reject(401,'ابتدا وارد حساب مالک شوید.');
   async function transaction<T>(fn:(q:Query)=>Promise<T>){
    const db=await connect();
    try{await db.query('begin');await db.query("select set_config('request.jwt.claim.sub',$1,true)",[actor!]);
      if(!(await db.query<{owner:boolean}>("select private.has_role(array['owner']) owner")).rows[0]?.owner)return reject(403,'فقط مالک مجاز است.');
      const result=await fn((sql,params)=>db.query(sql,params));await db.query('commit');return result;
    }catch(e){await db.query('rollback');throw e;}finally{db.release();}
   }
   const url=new URL(request.url),template=url.searchParams.get('center') as CenterTemplate,selector=url.searchParams.get('selector')??'';
   const history=async(q:Query)=>(await q('select template,selector,digest,part,destination,state,created_at from private.telegram_center_delivery order by created_at desc limit 100')).rows;
   if(request.method==='GET'&&url.searchParams.get('center')==='catalog')return json(await transaction(async q=>({
     catalog:(await q<{source:CenterCatalog}>("select private.telegram_center_source('catalog','') source")).rows[0]?.source,
     destinations:delivery?.destinations??[],predictionEnabled:Boolean(readPrediction),history:await history(q),previousHistory:(await q<{source:unknown[]}>("select private.telegram_center_source('history','') source")).rows[0]?.source??[]
   })));
   if(!centerTemplates.includes(template)||(['registration','predictions','prediction_results','prediction_ballots','news'].includes(template)?!uuid(selector):template==='active_ids'?!jalali(selector):template==='club_report'?!validClubSelector(selector):selector!==''))return reject(400,'قالب یا انتخاب معتبر نیست.');
   const packet=async()=>{
     // Authorize before any secondary read; use only server-selected source data.
     const s=await transaction(async q=>(await q<{source:CenterSource}>(template==='club_report'?'select private.telegram_center_club_source($1) source':template==='challenge_daily'||template==='challenge_monthly'?'select private.telegram_center_challenge_source($1) source':'select private.telegram_center_source($1,$2) source',template==='club_report'?[selector]:template==='challenge_daily'||template==='challenge_monthly'?[template]:[template==='prediction_ballots'?'prediction_results':template,selector])).rows[0]?.source);
     if(!s)return reject(404,'اطلاعات قابل انتشار یافت نشد.');
     let p:PredictionReport|undefined;
     if(template==='predictions'||template==='prediction_results'||template==='prediction_ballots'){
      if(!readPrediction)return reject(409,'مسیر پیش‌بینی فعال نیست.');
      p=await readPrediction(selector);
      if(template==='prediction_ballots')p={...p,closedBallots:await transaction(async q=>(await q<{ballots:ClosedBallot[]}>("select private.p07_closed_ballot_report($1::uuid) ballots",[selector])).rows[0]?.ballots??[])};
     }
     const pages=renderCenterReport(template,selector,s,p);
     const key=await digest(template,selector,pages);
     const records=await transaction(async q=>(await q('select digest,part,destination,state,created_at from private.telegram_center_delivery where template=$1 and selector=$2 order by created_at desc limit 100',[template,selector])).rows);
     return {pages,key,history:records,destinations:delivery?.destinations??[],clubFilters:s.club?.filters??[]};
   };
   if(request.method==='GET')return json(await packet());
   if(request.method!=='POST')return reject(405,'روش درخواست معتبر نیست.');
   const body=await request.json();
   if(body?.kind!=='send'||body.confirmed!==true||!Number.isSafeInteger(body.part)||body.part<0||typeof body.key!=='string')return reject(400,'تأیید دستی لازم است.');
   const destination=body.destination as TelegramDestination;
   if(!delivery?.destinations.includes(destination))return reject(400,'مقصد مجاز نیست.');
   const current=await packet();
   if(current.key!==body.key||!current.pages[body.part])return reject(409,'پیش‌نمایش تغییر کرده است. مجدداً بررسی کنید.');
   const args=[template,selector,current.key,body.part,destination];
   await transaction(async q=>{
     const result=await q("insert into private.telegram_center_delivery(template,selector,digest,part,destination,actor_id,state) values($1,$2,$3,$4,$5,$6,'reserved') on conflict do nothing",[...args,actor!]);
     if(result.rowCount!==1)return reject(409,'این بخش قبلاً رزرو یا ارسال شده است.');
   });
   let sent=false;
   try{const latest=await packet();if(latest.key===current.key){await delivery.send(current.pages[body.part],destination);sent=true;}}catch{/* Never retry an uncertain delivery. */}
   await transaction(async q=>{
     const result=await q("update private.telegram_center_delivery set state=$6 where template=$1 and selector=$2 and digest=$3 and part=$4 and destination=$5 and state='reserved'",[...args,sent?'sent':'unconfirmed']);
     if(result.rowCount!==1)return reject(409,'وضعیت ارسال نیازمند بررسی است؛ دوباره ارسال نکنید.');
   });
   return json({sent},sent?200:502);
  }catch(e){return e instanceof Rejected?json({error:e.message},e.status):json({error:'دریافت گزارش یا انجام عملیات ممکن نبود. در صورت ارسال، تاریخچه را بررسی کنید.'},409);}
 };
}

