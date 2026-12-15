import { createPredictionServer } from '../p07/predictionServer.ts';
import { createPublicationServer } from '../p06/publicationServer.ts';
import pg from 'npm:pg@8.16.3';
import { createAdaptiveAdmin } from './adaptiveAdmin.ts';
import type { GroupPgConnection } from '../../../src/postgresTournamentGroupStore.ts';

const socket = await Deno.realPath(Deno.env.get('P05_PG_SOCKET') ?? '/dev/null');
const database = Deno.env.get('P05_PG_DATABASE') ?? 'p05_fixture';
const authUrl = new URL(Deno.env.get('P05_LOCAL_AUTH_URL') ?? 'http://127.0.0.1:54321');
if (!socket.startsWith('/tmp/') || !/^p0[567]_[a-z0-9_]+$/.test(database) ||
    !['127.0.0.1','localhost','[::1]'].includes(authUrl.hostname)) {
  throw new Error('P05 requires a local Unix socket, isolated database and loopback Auth');
}
const pool = new pg.Pool({host:socket,port:55432,database,user:'postgres'});
if ((await pool.query('show listen_addresses')).rows[0].listen_addresses) throw new Error('Disable database TCP');
const connect = async()=>await pool.connect() as unknown as GroupPgConnection;
const authenticate = (request:Request)=>({
  auth:{async getUser(){
    const authorization=request.headers.get('authorization');
    if (!authorization?.startsWith('Bearer ') || !authorization.slice(7)) return {data:{user:null},error:true};
    try {
      const result=await fetch(new URL('/auth/v1/user',authUrl),{
        headers:{authorization,apikey:Deno.env.get('P05_LOCAL_AUTH_KEY')??''},redirect:'error',
      });
      return result.ok?{data:{user:await result.json()},error:null}:{data:{user:null},error:true};
    } catch { return {data:{user:null},error:true}; }
  }},
});
const admin=createAdaptiveAdmin(connect,authenticate);
const publication=Deno.env.get('P06_ISOLATED_PUBLICATION')==='true'?createPublicationServer(connect,authenticate):null;
const prediction=Deno.env.get("P07_ISOLATED_PREDICTIONS")==="true"?createPredictionServer(connect,authenticate):null;
const root = await Deno.realPath(Deno.env.get('P05_DIST') ?? 'dist');
const mime:Record<string,string>={html:'text/html; charset=utf-8',js:'application/javascript',css:'text/css',woff2:'font/woff2',svg:'image/svg+xml',png:'image/png',ico:'image/x-icon'};
Deno.serve({hostname:'127.0.0.1',port:Number(Deno.env.get('P05_HTTP_PORT')??4185)},async request=>{
  const path=new URL(request.url).pathname;
  if(path==='/api/adaptive-tournament')return admin(request);
  if(publication&&['/api/published-tournaments','/api/tournament-announcements'].includes(path))return publication(request);
  if(prediction&&["/api/universal-prediction","/api/universal-prediction-admin"].includes(path))return prediction(request);
  if(!['GET','HEAD'].includes(request.method))return new Response(null,{status:405});
  const relative=(prediction&&['/universal-prediction','/universal-prediction-admin'].includes(path))||path==='/'||path==='/adaptive-tournament-admin'||(publication&&['/tournament-publication','/tournament-announcements'].includes(path))?'index.html':path.slice(1);
  if(!/^[A-Za-z0-9_./-]+$/.test(relative)||relative.split('/').includes('..'))return new Response(null,{status:404});
  try{
    const file=await Deno.realPath(root+'/'+relative);
    if(!file.startsWith(root+'/'))return new Response(null,{status:404});
    const bytes=await Deno.readFile(file);
    return new Response(request.method==='HEAD'?null:bytes,{headers:{'Content-Type':mime[file.split('.').at(-1)??'']??'application/octet-stream'}});
  }catch{return new Response(null,{status:404})}
});
