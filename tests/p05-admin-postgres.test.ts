import { assert, assertEquals, assertRejects } from 'jsr:@std/assert';
import pg from 'npm:pg@8.16.3';
import { createAdaptiveAdmin } from '../ops/universal-tournament/p05/adaptiveAdmin.ts';
import { resolveKnockoutSlot } from '../src/tournamentKnockout.ts';
import type { AdminCommand, AdaptiveSnapshot } from '../src/adaptiveTournamentContract.ts';
import type { TournamentRulesV1 } from '../src/tournamentRules.ts';
import type { GroupPgConnection } from '../src/postgresTournamentGroupStore.ts';
import fixture from './p02-rules-cases.json' with { type:'json' };

const id=(n:number)=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');

Deno.test('CM63 isolated API catalog and atomic owner-only allocation', async()=>{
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
    const original=(await pool.query('select count(*)::int as n from public.tournaments')).rows[0].n;
    const registrations=(await pool.query('select count(*)::int as n from public.registrations')).rows[0].n;
    const catalog=await call(90);
    assertEquals(catalog.status,200);
    assert(catalog.data.games.some((g:{game_code:string})=>g.game_code==='football'));
    assertEquals((await call(91)).data.games,[]);
    const rules={...fixture.base,game_code:'football'} as TournamentRulesV1;
    const payload:AdminCommand={kind:'define',gameCode:'football',title:'CM63 synthetic fixture',capacity:32,rules};
    assertEquals((await call(91,undefined,payload)).status,403);
    assertEquals((await call(90,undefined,{...payload,gameCode:'mench'})).status,400);
    const created=await call(90,undefined,payload);
    assertEquals(created.status,201,JSON.stringify(created));
    const event=created.data.id;
    const listed=await call(90);
    assertEquals(listed.status,200);
    const draft=listed.data.events.find((e:{id:string})=>e.id===event);
    assertEquals(draft.status,'draft');
    assertEquals(draft.seriesNumber,1);
    const saved=(await pool.query('select technical_number,display_number from private.p10_series_display where tournament_id=$1',[event])).rows[0];
    assertEquals(saved,{technical_number:1,display_number:1});
    assertEquals((await call(90,undefined,payload)).status,409);
    assertEquals((await pool.query('select count(*)::int as n from public.tournaments')).rows[0].n,original+1);
    assertEquals((await pool.query('select count(*)::int as n from public.registrations')).rows[0].n,registrations);
    console.log('CM63_REAL_API_CATALOG_OWNER_DRAFT_NUMBER_ATOMIC_ROLLBACK_PASS');
  } finally {await pool.end()}
});