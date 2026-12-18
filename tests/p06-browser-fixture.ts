import { fixturePool, makeTournamentFixture } from './p06-fixture.ts';

const pool=fixturePool();
try{
  const {team,individual,publish}=await makeTournamentFixture(pool);
  await publish(team);await publish(individual);
}finally{await pool.end()}
Deno.serve({hostname:'127.0.0.1',port:54321},request=>{
  const headers={'access-control-allow-origin':'http://127.0.0.1:4185',
    'access-control-allow-headers':'authorization,apikey,x-client-info,content-type'};
  if(request.method==='OPTIONS')return new Response(null,{status:204,headers});
  const token=request.headers.get('authorization')?.replace(/^Bearer /,'');
  const account=token==='fixture-owner'?90:91;
  if(!token||!['fixture-owner','fixture-manager'].includes(token))return new Response(null,{status:401,headers});
  return Response.json({id:'00000000-0000-0000-0000-'+String(account).padStart(12,'0'),
    aud:'authenticated',role:'authenticated',app_metadata:{},user_metadata:{}},{headers});
});
Deno.env.set('P05_PG_DATABASE','p06_fixture');
Deno.env.set('P06_ISOLATED_PUBLICATION','true');
await import('../ops/universal-tournament/p05/isolatedServer.ts');
