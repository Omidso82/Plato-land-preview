import {fixturePool,makeTournamentFixture,request,fixtureAuth} from './p06-fixture.ts';
import {createPredictionServer} from '../ops/universal-tournament/p07/predictionServer.ts';
import type {GroupPgConnection} from '../src/postgresTournamentGroupStore.ts';

const pool=fixturePool();
try{
  const {individual,publish}=await makeTournamentFixture(pool);
  await publish(individual);
  const api=createPredictionServer(async()=>await pool.connect() as unknown as GroupPgConnection,fixtureAuth);
  const path='/api/universal-prediction-admin?id='+individual;
  const draft=await api(request(path,{kind:'create',type:'custom',title:'پیش‌بینی مصنوعی',choices:['الف','ب'],
    close:new Date(Date.now()+3600_000).toISOString()}));
  if(!draft.ok)throw Error(await draft.text());
  const {id}=await draft.json();
  const response=await api(request(path,{kind:'publish',question:id}));
  if(!response.ok)throw Error(await response.text());
}finally{await pool.end();}
Deno.serve({hostname:'127.0.0.1',port:54321},async request=>{
  const headers={'access-control-allow-origin':'http://127.0.0.1:4185',
    'access-control-allow-headers':'authorization,apikey,x-client-info,content-type'};
  if(request.method==='OPTIONS')return new Response(null,{status:204,headers});
  const session=await fixtureAuth(request).auth.getUser();
  if(!session.data.user)return new Response(null,{status:401,headers});
  return Response.json({...session.data.user,aud:'authenticated',role:'authenticated',app_metadata:{},user_metadata:{}},{headers});
});
Deno.env.set('P05_PG_DATABASE','p07_fixture');
Deno.env.set('P06_ISOLATED_PUBLICATION','true');
Deno.env.set('P07_ISOLATED_PREDICTIONS','true');
await import('../ops/universal-tournament/p05/isolatedServer.ts');
