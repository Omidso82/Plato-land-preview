import pg from 'npm:pg@8.16.3';
import { createAdaptiveAdmin } from '../../../ops/universal-tournament/p05/adaptiveAdmin.ts';
import { createPublicationServer } from '../../../ops/universal-tournament/p06/publicationServer.ts';
import { createCentralTelegramServer } from '../../../ops/universal-tournament/telegram/centerServer.ts';
import type {PredictionReport} from '../../../src/telegramCenterReports.ts';
import { createPredictionServer } from '../../../ops/universal-tournament/p07/predictionServer.ts';
import { tournamentRuntimeRouteAllowed } from './featureGate.ts';
import type { GroupPgConnection } from '../../../src/postgresTournamentGroupStore.ts';
import { createTournamentRouter } from './router.ts';
import { limitedTournamentConnection } from './runtime.ts';
import { createTelegramDelivery } from './telegramDelivery.ts';

// Default remains admin-only. Separate P06/P07 gates require explicit release acceptance.
// Delivery stays disabled unless the dedicated enable flag and explicit destination allowlist are configured.
function configure() {
  const enabled=Deno.env.get('P08_RUNTIME_ENABLED');
  if(enabled==='false')throw new Error('Tournament runtime is disabled');
  const acceptanceReadOnly=enabled!=='true';
  const publicationEnabled=!acceptanceReadOnly&&Deno.env.get('P08_PUBLICATION_ENABLED')==='true';
  const predictionsEnabled=publicationEnabled&&Deno.env.get('P08_PREDICTIONS_ENABLED')==='true';
  const delivery=publicationEnabled?createTelegramDelivery(key=>Deno.env.get(key)):undefined;
  const authOrigin = new URL(Deno.env.get('SUPABASE_URL')??'');
  const publicKey = Deno.env.get('SUPABASE_ANON_KEY')??'';
  const password = Deno.env.get('P08_DATABASE_PASSWORD')??'';
  const login = 'p08_ir_service';
  if(authOrigin.protocol!=='https:' || authOrigin.username || authOrigin.password || authOrigin.pathname!=='/' ||
      authOrigin.search || authOrigin.hash || authOrigin.hostname!=='dfrppbapaaydbjeflozw.supabase.co' || !publicKey || !password) {
    throw new Error('Tournament runtime configuration is incomplete');
  }
  const ca=Deno.env.get('P08_DATABASE_CA');
  const pool = new pg.Pool({host:'db.dfrppbapaaydbjeflozw.supabase.co',port:5432,user:login,
    password,database:'postgres',application_name:'plato-tournament-engine',
    ssl:{rejectUnauthorized:true,...(ca?{ca}:{})},max:3,connectionTimeoutMillis:4000,statement_timeout:12000});
  pool.on('error',()=>{ /* An idle connection error must not log connection material. */ });
  const acquire=limitedTournamentConnection(async()=>await pool.connect() as unknown as
    GroupPgConnection & {release(destroy?:boolean):void},login);
  const connect=async():Promise<GroupPgConnection>=>{
    const db=await acquire();
    if(!acceptanceReadOnly)return db;
    return {query:(sql,values)=>db.query(sql.trim().toLowerCase()==='begin'?'begin read only':sql,values),release:()=>db.release()};
  };
  const verify=async(token:string)=>{
    const response=await fetch(new URL('/auth/v1/user',authOrigin),{
      headers:{apikey:publicKey,Authorization:'Bearer '+token},redirect:'error',signal:AbortSignal.timeout(5000),
    });
    if(response.status===401||response.status===403)return null;
    if(!response.ok)throw new Error('Auth unavailable');
    const data=await response.json();
    return typeof data?.id==='string' && data.is_anonymous!==true ? {id:data.id}:null;
  };
  const route=createTournamentRouter(verify,identity=>{
    const authenticate=()=>({auth:{getUser:()=>Promise.resolve({data:{user:identity},error:null})}});
    const unavailable=async()=>Response.json({error:'این مسیر فعال نیست.'},{status:403});
    const publication=publicationEnabled?createPublicationServer(connect,authenticate,delivery,true):unavailable;
    const prediction=predictionsEnabled?createPredictionServer(connect,authenticate,true):unavailable;
    const central=createCentralTelegramServer(connect,authenticate,predictionsEnabled?async id=>{
      // Reuse the existing public projection with no viewer identity or personal answers.
      const read=createPredictionServer(connect,()=>({auth:{getUser:()=>Promise.resolve({data:{user:null},error:null})}}),true);
      const response=await read(new Request('https://platoland.ir/api/universal-prediction?id='+id));
      if(!response.ok)throw new Error('Prediction report unavailable');
      return await response.json() as PredictionReport;
    }:undefined,delivery);
    return {admin:createAdaptiveAdmin(connect,authenticate),
      publication:(request:Request)=>publicationEnabled&&new URL(request.url).pathname==='/api/tournament-announcements'&&new URL(request.url).searchParams.has('center')?central(request):publication(request),
      prediction};
  });
  return async(request:Request)=>{
    if(!acceptanceReadOnly){
      const url=new URL(request.url);
      const pathname=url.pathname.replace(/^\/functions\/v1(?=\/)/,'');
      if(!tournamentRuntimeRouteAllowed(pathname,publicationEnabled,predictionsEnabled))return Response.json({error:'این مسیر فعال نیست.'},{status:403,headers:{'Cache-Control':'no-store'}});
      const result=await route(request);
      if(pathname==='/plato-land-tournament-engine/adaptive-tournament'&&request.method==='GET'&&!url.search&&result.ok)
        return Response.json({...await result.json(),readOnly:false},{headers:result.headers});
      return result;
    }
    const url=new URL(request.url);
    const pathname=url.pathname.replace(/^\/functions\/v1(?=\/)/,'');
    const headers=new Headers({'Cache-Control':'no-store',Vary:'Origin'});
    if(request.headers.get('Origin')==='https://platoland.ir')headers.set('Access-Control-Allow-Origin','https://platoland.ir');
    const reject=()=>Response.json({error:'مرحلهٔ پذیرش فقط برای خواندن فهرست مدیریت است.'},{status:403,headers});
    if(pathname!=='/plato-land-tournament-engine/adaptive-tournament'||url.search||
       !['GET','OPTIONS'].includes(request.method)||
       (request.method==='OPTIONS'&&request.headers.get('Access-Control-Request-Method')!=='GET'))return reject();
    const result=await route(request);
    if(request.method==='OPTIONS'&&result.status===204){
      const responseHeaders=new Headers(result.headers);
      responseHeaders.set('Access-Control-Allow-Methods','GET');
      return new Response(null,{status:204,headers:responseHeaders});
    }
    if(!result.ok)return result;
    const data=await result.json();
    if(data?.owner!==true)return reject();
    return Response.json({...data,readOnly:true},{headers:result.headers});
  };
}
let handler: ReturnType<typeof configure> | undefined;
try { handler=configure(); } catch { /* The endpoint stays closed until explicitly configured. */ }
Deno.serve(request=>handler?.(request)??Response.json({error:'سرویس در دسترس نیست.'},
  {status:503,headers:{'Cache-Control':'no-store'}}));


