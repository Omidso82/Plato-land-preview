import { assert, assertEquals, assertRejects } from 'jsr:@std/assert@1';
import { createTournamentRouter } from '../supabase/functions/plato-land-tournament-engine/router.ts';
import { limitedTournamentConnection } from '../supabase/functions/plato-land-tournament-engine/runtime.ts';

const id='00000000-0000-4000-8000-000000000001';
const origin='https://platoland.ir';
const root='https://example.test/functions/v1/plato-land-tournament-engine/';
const router=createTournamentRouter(async token=>token==='valid'?{id}:null,identity=>{
  const handler=(lane:string)=>async (req:Request)=>Response.json({
    lane,path:new URL(req.url).pathname, query:new URL(req.url).searchParams.get('id'),
    actor:identity?.id??null, authorization:req.headers.get('authorization'),
    spoofed:req.headers.get('x-user-id'),
  });
  return {admin:handler('admin'),publication:handler('publication'),prediction:handler('prediction')};
});

Deno.test('Edge routes enforce IR origin, verified identity, and anonymous reads only',async()=>{
  const send=(path:string,method='GET',headers:Record<string,string>={})=>
    router(new Request(root+path,{method,headers:{Origin:origin,...headers}}));
  const open=await send('published-tournaments?id='+id);
  assertEquals(await open.json(),{lane:'publication',path:'/api/published-tournaments',query:id,
    actor:null,authorization:null,spoofed:null});
  assertEquals(open.headers.get('access-control-allow-origin'),origin);
  assertEquals(open.headers.get('cache-control'),'no-store');
  assertEquals((await send('adaptive-tournament','GET',{'x-user-id':id})).status,401);
  assertEquals((await send('universal-prediction','POST')).status,401);
  assertEquals((await send('published-tournaments','POST',{Authorization:'Bearer valid'})).status,405);
  assertEquals((await send('universal-prediction','GET',{Authorization:'Bearer invalid'})).status,401);
  assertEquals((await send('universal-prediction-admin','GET',{Origin:'https://platoland.org',Authorization:'Bearer valid'})).status,403);
  const allow=await send('adaptive-tournament','OPTIONS',{'Access-Control-Request-Method':'POST'});
  assertEquals(allow.status,204);
  assertEquals(allow.headers.get('access-control-allow-methods'),'GET, POST');
  const authenticated=await send('universal-prediction-admin?id='+id,'POST',{Authorization:'Bearer valid','x-user-id':'spoof'});
  assertEquals(await authenticated.json(),{lane:'prediction',path:'/api/universal-prediction-admin',query:id,
    actor:id,authorization:null,spoofed:null});
  assertEquals((await send('constructor')).status,404);
});

Deno.test('connection gate rejects a failed role probe and destroys released sessions',async()=>{
  const destroyed:(boolean|undefined)[]=[];
  let allowed=false;
  const acquire=async()=>({
    query:<Row>(sql:string,params?:unknown[])=>{
      assert(sql.includes("current_user=$1 and session_user=$1"));
      assertEquals(params,['p08_ir_service']);
      return Promise.resolve({rows:[{allowed}] as Row[], rowCount:1});
    },
    release:(destroy?:boolean)=>{destroyed.push(destroy);},
  });
  const connect=limitedTournamentConnection(acquire,'p08_ir_service');
  await assertRejects(connect,Error,'Tournament runtime role unavailable');
  allowed=true;
  const session=await connect();
  session.release();
  assertEquals(destroyed,[true,true]);
});

Deno.test('verified Edge identity reaches the real admin transaction and rolls back a database error',async()=>{
  const {createAdaptiveAdmin}=await import('../ops/universal-tournament/p05/adaptiveAdmin.ts');
  for(const fail of [false,true]){
    const statements:string[]=[];
    const handler=createTournamentRouter(async()=>({id}),identity=>({
      admin:createAdaptiveAdmin(async()=>({
        query:<Row>(sql:string,params?:unknown[])=>{
          statements.push(sql.trim().split(/\s+/)[0]);
          if(sql.includes('set_config'))assertEquals(params,[id]);
          if(fail&&sql.includes('select t.id,t.title,t.status'))throw new Error('test database failure');
          return Promise.resolve({rows:(sql.includes(' as owner')?[{owner:false}]:[]) as Row[], rowCount:0});
        },
        release:()=>{statements.push('release');},
      }),()=>({auth:{getUser:()=>Promise.resolve({data:{user:identity},error:null})}})),
      publication:async()=>new Response(null,{status:500}),prediction:async()=>new Response(null,{status:500}),
    }));
    const response=await handler(new Request(root+'adaptive-tournament',{
      headers:{Origin:origin,Authorization:'Bearer verified','x-user-id':'spoof'},
    }));
    assertEquals(response.status,fail?409:200);
    assertEquals(statements[0],'begin');
    assertEquals(statements.slice(-2),[fail?'rollback':'commit','release']);
  }
});
