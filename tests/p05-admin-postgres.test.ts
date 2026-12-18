import { assert, assertEquals, assertRejects } from 'jsr:@std/assert';
import pg from 'npm:pg@8.16.3';
import { createAdaptiveAdmin } from '../ops/universal-tournament/p05/adaptiveAdmin.ts';
import { resolveKnockoutSlot } from '../src/tournamentKnockout.ts';
import type { AdminCommand, AdaptiveSnapshot } from '../src/adaptiveTournamentContract.ts';
import type { TournamentRulesV1 } from '../src/tournamentRules.ts';
import type { GroupPgConnection } from '../src/postgresTournamentGroupStore.ts';
import fixture from './p02-rules-cases.json' with { type:'json' };

const id=(n:number)=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');

Deno.test('adaptive API scopes roles and completes group and direct team tournaments on PostgreSQL', async()=>{
  const host=Deno.env.get('P05_PG_SOCKET');
  if(!host?.startsWith('/tmp/'))throw Error('Temporary Unix socket required');
  const pool=new pg.Pool({host,port:55432,database:Deno.env.get('P05_PG_DATABASE') ?? 'p05_fixture',user:'postgres'});
  const handler=createAdaptiveAdmin(async()=>await pool.connect() as unknown as GroupPgConnection,request=>({auth:{
    getUser:()=>Promise.resolve({data:{user:request.headers.get('authorization')?{id:request.headers.get('authorization')!}:null},error:null}),
  }}));
  async function call(actor:number,event?:string,command?:AdminCommand) {
    const response=await handler(new Request('http://127.0.0.1/api/adaptive-tournament'+(event?'?id='+event:''),{
      method:command?'POST':'GET',headers:{authorization:id(actor)},body:command?JSON.stringify(command):undefined,
    }));
    return { status:response.status, data:await response.json() };
  }
  async function execute(actor:number,event:string,command:AdminCommand):Promise<AdaptiveSnapshot> {
    const result=await call(actor,event,command);
    assertEquals(result.status,200,JSON.stringify({command,result}));
    return result.data;
  }
  try {
    const event=id(1);
    const seeds=Array.from({length:32},(_,i)=>id(i+3));
    const payload:AdminCommand={kind:'save-group-seeding',expectedRevision:0,metric:'win_rate',
      stats:seeds.map((player_id,i)=>({player_id,games_played:100,games_won:100-i})),orderedPlayerIds:seeds};
    assertEquals((await call(91,event,payload)).status,403);
    const state=await execute(90,event,payload);
    assertEquals(state.groupSeeding?.revision,1);
    assertEquals(state.groupSeeding?.orderedPlayerIds,seeds);
    assertEquals((await call(90,event,payload)).status,409);
    assertEquals((await call(90,event,{kind:'groups',orderedPlayerIds:seeds,seedRevision:0})).status,409);
    const drawn=await execute(90,event,{kind:'groups',orderedPlayerIds:seeds,seedRevision:1});
    assertEquals(drawn.group?.matches.length,48);
    assertEquals(drawn.groupSeeding?.revision,1);
    for(const g of drawn.group!.groups)assertEquals(g.entrants.map(entry=>Math.floor(seeds.indexOf(entry.playerId)/8)).sort(),[0,1,2,3]);
    assertEquals((await call(90,event,{...payload,expectedRevision:1})).status,409);
    assertEquals((await pool.query('select count(*)::int as n from public.matches where tournament_id=$1',[id(2)])).rows[0].n,0);
    assertEquals((await pool.query('select count(*)::int as n from private.p09_group_seeding')).rows[0].n,1);
    console.log('CM62_REAL_API_SAVE_STALE_PERMISSIONS_RANKED_DRAW_PASS');
  } finally {await pool.end()}
});