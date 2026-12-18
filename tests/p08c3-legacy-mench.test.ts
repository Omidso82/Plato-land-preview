import { assertEquals } from 'jsr:@std/assert@1';
import { createPredictionServer } from '../ops/universal-tournament/p07/predictionServer.ts';
import type { GroupPgConnection } from '../src/postgresTournamentGroupStore.ts';
import { fixtureAuth,fixturePool,id,request } from './p06-fixture.ts';

Deno.test('P07 bridges only enabled, visible and scheduled legacy Mench matches without editing the draw',async()=>{
  const pool=fixturePool();
  const event=id(2);
  const admin='/api/universal-prediction-admin?id='+event;
  const publicRoute='/api/universal-prediction?id='+event;
  const api=createPredictionServer(async()=>await pool.connect() as unknown as GroupPgConnection,fixtureAuth);
  const call=(path:string,body?:object,token='fixture-owner')=>api(request(path,body,token));
  const owner=await pool.connect();
  try{
    await owner.query("select set_config('request.jwt.claim.sub',$1,false)",[id(90)]);
    await owner.query("update public.tournaments set registration_open=false,platform_settings=platform_settings||'{\"publicBracket\":true}' where id=$1",[event]);
    await owner.query("insert into private.p02_external_series(id,league_code,series_number,series_name,lifecycle_status) values (fi(52),'official_mench',1,'Mench fixture','started')");
    await owner.query('select public.tournament_knockout_create_draw($1)',[event]);
    await owner.query('select public.p02_link_legacy_tournament($1,$2)',[event,id(52)]);
    assertEquals((await call(admin)).status,404);
    await owner.query('insert into private.p07_legacy_mench_event(tournament_id) values($1)',[event]);
    const question={kind:'create',type:'winner',phase:'knockout',matchId:'FINAL-1',title:'Synthetic Mench',
      close:new Date(Date.now()+30*60_000).toISOString()};
    assertEquals((await call(admin,question)).status,409);
    const scheduled=new Date(Date.now()+60*60_000).toISOString();
    await owner.query("update public.tournament_knockout_draws set draw=jsonb_set(draw,'{matches,0,scheduled_at}',to_jsonb($2::text)) where tournament_id=$1",[event,scheduled]);
    const snapshot=()=>owner.query(`select (select to_jsonb(d) from public.tournament_knockout_draws d where tournament_id=$1) draw,
      (select jsonb_agg(r order by id) from public.registrations r where tournament_id=$1) registrations,
      (select jsonb_agg(h order by id) from public.tournament_knockout_result_history h where tournament_id=$1) history,
      (select to_jsonb(t) from public.tournaments t where id=$1) tournament`,[event]);
    const before=(await snapshot()).rows;
    assertEquals((await call(admin,{...question,close:new Date(Date.now()+90*60_000).toISOString()})).status,409);
    assertEquals((await call(admin,{...question,type:'score'})).status,409);
    assertEquals((await call(admin,question,'fixture-manager')).status,403);
    const created=await call(admin,question);
    assertEquals(created.status,200,await created.clone().text());
    const questionId=(await created.json()).id;
    assertEquals((await call(admin,{kind:'publish',question:questionId})).status,200);
    const listing=await (await call(publicRoute,undefined,'')).json();
    assertEquals(listing.questions[0].is_open,true);
    const answer=listing.questions[0].spec.options[0].id;
    assertEquals((await call(publicRoute,{kind:'answer',question:questionId,answer},'fixture-user')).status,200);
    assertEquals((await snapshot()).rows,before);
    await owner.query("select public.tournament_knockout_save_result($1,'FINAL-1',4,0,'')",[event]);
    const closed=await (await call(publicRoute,undefined,'')).json();
    assertEquals(closed.questions[0].is_open,false);
    assertEquals((await call(publicRoute,{kind:'answer',question:questionId,answer},'fixture-manager')).status,409);
    await owner.query("update public.tournaments set platform_settings=platform_settings||'{\"publicBracket\":false}' where id=$1",[event]);
    assertEquals((await call(publicRoute,undefined,'')).status,404);
  }finally{owner.release();await pool.end();}
});
