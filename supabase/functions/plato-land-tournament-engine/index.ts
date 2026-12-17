import pg from 'npm:pg@8.16.3';
import { createAdaptiveAdmin } from '../../../ops/universal-tournament/p05/adaptiveAdmin.ts';
import { createPublicationServer } from '../../../ops/universal-tournament/p06/publicationServer.ts';
import { createPredictionServer } from '../../../ops/universal-tournament/p07/predictionServer.ts';
import type { GroupPgConnection } from '../../../src/postgresTournamentGroupStore.ts';
import { createTournamentRouter } from './router.ts';
import { limitedTournamentConnection } from './runtime.ts';

// Silent installation: no connection, Auth request, or Telegram delivery can start.
// This build-time lock may only be removed after the operational access gate.
const installationOnly = true;
function configure() {
  if(installationOnly)throw new Error('Tournament runtime installation lock');
  if(Deno.env.get('P08_RUNTIME_ENABLED')!=='true')throw new Error('Tournament runtime is disabled');
  const authOrigin = new URL(Deno.env.get('SUPABASE_URL')??'');
  const publicKey = Deno.env.get('SUPABASE_ANON_KEY')??'';
  const sql = new URL(Deno.env.get('P08_DATABASE_URL')??'');
  const login = 'p08_ir_service';
  if(authOrigin.protocol!=='https:' || authOrigin.username || authOrigin.password || authOrigin.pathname!=='/' ||
      authOrigin.search || authOrigin.hash || !publicKey || sql.protocol!=='postgresql:' ||
      sql.username!==login || !sql.password || !sql.hostname || sql.pathname!=='/postgres' || sql.search || sql.hash) {
    throw new Error('Tournament runtime configuration is incomplete');
  }
  const ca=Deno.env.get('P08_DATABASE_CA');
  const pool = new pg.Pool({host:sql.hostname,port:sql.port?Number(sql.port):5432,user:login,
    password:decodeURIComponent(sql.password),database:'postgres',application_name:'plato-tournament-engine',
    ssl:{rejectUnauthorized:true,...(ca?{ca}:{})},max:3,connectionTimeoutMillis:4000,statement_timeout:12000});
  pool.on('error',()=>{ /* An idle connection error must not log connection material. */ });
  const connect=limitedTournamentConnection(async()=>await pool.connect() as unknown as
    GroupPgConnection & {release(destroy?:boolean):void},login);
  const verify=async(token:string)=>{
    const response=await fetch(new URL('/auth/v1/user',authOrigin),{
      headers:{apikey:publicKey,Authorization:'Bearer '+token},redirect:'error',signal:AbortSignal.timeout(5000),
    });
    if(response.status===401||response.status===403)return null;
    if(!response.ok)throw new Error('Auth unavailable');
    const data=await response.json();
    return typeof data?.id==='string' && data.is_anonymous!==true ? {id:data.id}:null;
  };
  const bot=Deno.env.get('TELEGRAM_BOT_TOKEN');
  const chat=Deno.env.get('P08_TELEGRAM_CHAT_ID');
  const sender=Deno.env.get('P08_TELEGRAM_ENABLED')==='true'&&bot&&chat
    ? async(text:string)=>{
      const response=await fetch('https://api.telegram.org/bot'+bot+'/sendMessage',{
        method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({chat_id:chat,text}),
        redirect:'error',signal:AbortSignal.timeout(10000),
      });
      if(!response.ok||(await response.json())?.ok!==true)throw new Error('Delivery was not confirmed');
    }
    : undefined;
  return createTournamentRouter(verify,identity=>{
    const authenticate=()=>({auth:{getUser:()=>Promise.resolve({data:{user:identity},error:null})}});
    return {admin:createAdaptiveAdmin(connect,authenticate),
      publication:createPublicationServer(connect,authenticate,sender,true),prediction:createPredictionServer(connect,authenticate,true)};
  });
}
let handler: ReturnType<typeof configure> | undefined;
try { handler=configure(); } catch { /* The endpoint stays closed until explicitly configured. */ }
Deno.serve(request=>handler?.(request)??Response.json({error:'سرویس در دسترس نیست.'},
  {status:503,headers:{'Cache-Control':'no-store'}}));
