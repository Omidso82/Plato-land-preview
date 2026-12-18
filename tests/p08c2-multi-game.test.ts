import { assert, assertEquals } from 'jsr:@std/assert@1';
import { createPredictionServer } from '../ops/universal-tournament/p07/predictionServer.ts';
import { tournamentRulePreset } from '../src/tournamentRulePresets.ts';
import type { GroupPgConnection } from '../src/postgresTournamentGroupStore.ts';
import type { PublishedTournament } from '../src/publishedTournament.ts';
import { all, fixtureAuth, fixturePool, id, request, services } from './p06-fixture.ts';

Deno.test('mapped sports share admin, publication, Telegram, and prediction paths', async () => {
  const pool = fixturePool();
  try {
    const {admin,publication}=services(pool);
    const prediction=createPredictionServer(async()=>await pool.connect() as unknown as GroupPgConnection,fixtureAuth);
    await pool.query(`insert into public.plato_land_league_series values
      (fi(50),'official_mench',3,'planned',null,null),
      (fi(51),'official_football',3,'planned',null,null)`);
    await pool.query(`insert into private.p02_external_series(id,league_code,series_number,series_name,lifecycle_status) values (fi(52),'official_mench',1,'Mench fixture','started')`);
    const adminPath='/api/adaptive-tournament';
    const anonPath='/api/published-tournaments?id=';
    const createQuestion='/api/universal-prediction-admin?id=';
    const listing=await (await admin(request(adminPath))).json();
    assertEquals(listing.series.filter((series:{id:string})=>[id(50),id(51)].includes(series.id))
      .map((series:{game_code:string})=>series.game_code).sort(),['football','mench']);
    const wrong=await admin(request(adminPath,{kind:'define',title:'Wrong league',seriesId:id(51),
      capacity:4,rules:tournamentRulePreset('mench')}));
    assertEquals(wrong.status,400);

    const questions:string[]=[];
    const events:string[]=[];
    for(const [game,series,offset] of [['mench',50,500],['football',51,600]] as const) {
      const rules=tournamentRulePreset(game)!;
      const created=await admin(request(adminPath,{kind:'define',title:'Synthetic '+game,seriesId:id(series),capacity:4,rules}));
      assertEquals(created.status,201);
      const event=(await created.json()).id as string;
      events.push(event);
      const mutate=async (command:object,status=200)=>{
        const response=await admin(request(adminPath+'?id='+event,command));
        const result=await response.json();
        assertEquals(response.status,status,JSON.stringify(result));
        return result;
      };
      await mutate({kind:'publish'});
      for(let n=offset;n<offset+4;n++){
        const client=await pool.connect();
        try{
          await client.query('begin');
          await client.query("select set_config('request.jwt.claim.sub',$1,true)",[id(n)]);
          await client.query(`insert into public.registrations(id,tournament_id,player_id,plato_id,display_name,registration_type)
            values($1,$2,$3,$4,$4,'individual')`,[id(n+2000),event,id(n),'P'+n]);
          await client.query(`insert into public.registration_members(registration_id,tournament_id,plato_id,is_captain,display_name)
            values($1,$2,$3,true,$3)`,[id(n+2000),event,'P'+n]);
          await client.query('commit');
        }catch(error){await client.query('rollback');throw error;}finally{client.release();}
        await mutate({kind:'review',registrationId:id(n+2000),approved:true});
      }
      await mutate({kind:'close'});
      await mutate({kind:'lock'});
      const phase=game==='football'?'group':'knockout';
      if(phase==='group') {
        await mutate({kind:'groups'});
      } else {
        const draw=await mutate({kind:'draw'});
        const match=draw.knockout.plan.matches[0];
        await mutate({kind:'knockout-result',matchId:match.id,expectedRevision:draw.knockout.revision,decision:{kind:'score',scores:[4,0]}},409);
        await mutate({kind:'visibility',visible:true});
      }
      const publish=async()=>{
        const res=await publication(request('/api/tournament-announcements?id='+event,{kind:'publish',sections:all}));
        assertEquals(res.status,200,await res.text());
      };
      await publish();
      const doc:PublishedTournament=await (await publication(request(anonPath+event,undefined,''))).json();
      const match=(phase==='group'?doc.groupMatches:doc.knockoutMatches)![0];
      const createdQuestion=await prediction(request(createQuestion+event,{kind:'create',type:'winner',phase,
        title:'Synthetic prediction',matchId:match.matchId,close:new Date(Date.now()+3600_000).toISOString()}));
      assertEquals(createdQuestion.status,200,await createdQuestion.clone().text());
      const question=(await createdQuestion.json()).id as string;
      questions.push(question);
      const publicQuestion=await prediction(request(createQuestion+event,{kind:'publish',question}));
      assertEquals(publicQuestion.status,200,await publicQuestion.text());
      const publicList=await (await prediction(request('/api/universal-prediction?id='+event,undefined,''))).json();
      assertEquals(publicList.questions[0].spec.options.some((option:{id:string})=>option.id==='draw'),game==='football');
      if(game==='football') {
        const current=await mutate({kind:'group-result',matchId:match.matchId,expectedRevision:0,expectedStageRevision:0,
          result:{kind:'score',scores:[0,0]}});
        assertEquals(current.group.matches.find((row:{id:string})=>row.id===match.matchId).player_one_score,0);
      }
      assertEquals((await publication(request('/api/tournament-announcements?id='+event+'&template=results'))).status,200);
    }
    assert(events[0]!==events[1] && questions[0]!==questions[1]);
    const unrelated=await prediction(request(createQuestion+events[1],{kind:'close',question:questions[0]}));
    assertEquals(unrelated.status,404);

    const legacy=id(2);
    const inventory=()=>pool.query(`select (select jsonb_agg(r order by id) from public.registrations r where tournament_id=$1) registrations,
      (select draw from public.tournament_knockout_draws where tournament_id=$1) draw,
      (select jsonb_agg(m order by id) from public.matches m where tournament_id=$1) matches,
      (select jsonb_agg(s order by player_id) from public.tournament_results s where tournament_id=$1) standings,
      (select jsonb_agg(h order by id) from public.tournament_knockout_result_history h where tournament_id=$1) history,
      (select to_jsonb(t) from public.tournaments t where id=$1) tournament`,[legacy]);
    await pool.query("update public.tournaments set registration_open=false where id=$1",[legacy]);
    const owner=await pool.connect();
    try {
      await owner.query("select set_config('request.jwt.claim.sub',$1,false)",[id(90)]);
      await owner.query('select public.tournament_knockout_create_draw($1)',[legacy]);
      await owner.query("select public.tournament_knockout_save_result($1,'FINAL-1',4,0,'')",[legacy]);
      const before=(await inventory()).rows;
      await owner.query('select public.p02_link_legacy_tournament($1,$2)',[legacy,id(52)]);
      assertEquals((await inventory()).rows,before);
      assertEquals((await owner.query('select count(*)::int as n from private.p02_registration_config where tournament_id=$1',[legacy])).rows[0].n,0);
    } finally { owner.release(); }
  } finally { await pool.end(); }
});
