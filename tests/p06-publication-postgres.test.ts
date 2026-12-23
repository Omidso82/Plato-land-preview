import { assert, assertEquals } from 'jsr:@std/assert';
import { all, fixturePool, makeTournamentFixture, request, services } from './p06-fixture.ts';
import type { PublishedTournament } from '../src/publishedTournament.ts';

Deno.test('publication snapshot, RTL reports, access control and explicit delivery', async()=>{
  const pool=fixturePool();
  const delivered:Array<{message:string;destination:string}>=[];
  const {admin,publication}=services(pool,(message,destination)=>{delivered.push({message,destination});return Promise.resolve()});
  try {
    const {team,individual,draft,publish}=await makeTournamentFixture(pool);
    const publicPath='/api/published-tournaments?id='+team;
    const reportPath='/api/tournament-announcements?id='+team+'&template=results';
    const get=async(path:string,token='')=>publication(request(path,undefined,token));
    assertEquals((await get(publicPath)).status,404);
    assertEquals((await publication(request('/api/tournament-announcements?id='+draft,{kind:'publish',sections:all}))).status,404);
    assertEquals((await get(reportPath,'fixture-manager')).status,403);
    assertEquals((await get(reportPath)).status,401);
    await publish(team,{...all,memberNames:false,groupResults:false,knockoutResults:false});
    const schedule=await(await get(publicPath)).json() as PublishedTournament;
    assertEquals(schedule.roster?.length,16);
    assert(schedule.roster?.every(entry=>!entry.members));
    assert(schedule.groupMatches?.every(match=>!match.result));
    assert(schedule.knockoutMatches?.every(match=>!match.result&&match.slots.every(slot=>!slot.entrant)));
    assertEquals((await(await get(reportPath,'fixture-owner')).json()).pages,[]);
    await publish(team);await publish(individual);
    const doc=await(await get(publicPath)).json() as PublishedTournament;
    assert(doc.team&&doc.archived);
    assertEquals(doc.roster?.flatMap(team=>team.members??[]).length,32);
    assertEquals(doc.groupMatches?.length,24);
    assertEquals(doc.knockoutMatches?.some(match=>match.stage==='third_place'),true);
    assertEquals(doc.podium?.map(row=>row.placement),[1,2,3,4]);
    assertEquals(doc.groupMatches?.[0].result?.legs?.length,4);
    assertEquals(doc.knockoutMatches?.[0].result?.legs?.length,4);
    const serialized=JSON.stringify(doc);
    assert(!serialized.includes('secret-')&&!serialized.includes('registration_id')&&!serialized.includes('player_id'));
    const solo=await(await get('/api/published-tournaments?id='+individual)).json() as PublishedTournament;
    assertEquals(solo.team,false);
    assertEquals(solo.bracket?.byeCount,8);
    const soloResult=solo.knockoutMatches?.find(match=>match.result)!;
    const correction=await admin(request('/api/adaptive-tournament?id='+individual,{
      kind:'knockout-result',matchId:soloResult.matchId,expectedRevision:2,reason:'synthetic correction',
      decision:{kind:'score',scores:[6,4]},
    }));
    assertEquals(correction.status,200);
    const stillPublished=await(await get('/api/published-tournaments?id='+individual)).json() as PublishedTournament;
    assertEquals(stillPublished.knockoutMatches?.find(match=>match.matchId===soloResult.matchId)?.result?.scores,[5,0]);
    const raw=await pool.connect();
    try {
      await raw.query('begin');
      await raw.query("select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000090',true)");
      const legacy='00000000-0000-0000-0000-000000000002';
      await raw.query('select public.tournament_knockout_create_draw($1)',[legacy]);
      await raw.query("select set_config('request.jwt.claim.sub','',true)");
      await raw.query('set local role anon');
      assertEquals((await raw.query('select public.tournament_knockout_public_bracket($1) as raw',[legacy])).rows[0].raw.entrant_count,2);
      assertEquals((await raw.query('select public.tournament_knockout_public_bracket($1) as raw',[individual])).rows[0].raw,null);
      assert(!(await raw.query('select public.tournament_knockout_public_index() as raw')).rows[0].raw.includes(individual));
      for(const table of ['registrations','registration_members','matches','tournament_results']) {
        assertEquals((await raw.query('select count(*)::int as count from public.'+table+' where tournament_id=$1',[team])).rows[0].count,0);
      }
    }finally{await raw.query('rollback');raw.release();}
    const packet=await(await get(reportPath,'fixture-owner')).json();
    assert(packet.pages.join().includes('secret-cap-')&&packet.pages.join().includes('secret-member-'));
    const soloPacket=await(await get('/api/tournament-announcements?id='+individual+'&template=results','fixture-owner')).json();
    assert(soloPacket.pages.length>0&&soloPacket.pages.every((page:string)=>page.length<=3900));
    assert(!JSON.stringify(await(await get(publicPath)).json()).includes('secret-cap-'));
    assert(packet.pages.join().includes('كاپیتان')||packet.pages.join().includes('کاپیتان'));
    assert(packet.pages.join().includes('\u2066'+'0'+'\u2069'));
    assert(packet.pages.every((page:string)=>page.length<=3900));
    const send=(confirmed:boolean,key:string,token='fixture-owner',destination='test_group')=>publication(request(reportPath,{kind:'send',confirmed,key,part:0,destination},token));
    assertEquals((await send(false,packet.key)).status,400);
    assertEquals((await send(true,packet.key,'fixture-user')).status,403);
    assertEquals((await send(true,'wrong')).status,409);
    const race=await Promise.all([send(true,packet.key),send(true,packet.key)]);
    assertEquals(race.map(result=>result.status).sort(),[200,409]);
    assertEquals(delivered,[{message:packet.pages[0],destination:'test_group'}]);
    assertEquals((await send(true,packet.key,'fixture-owner','not_allowed')).status,400);
    assertEquals((await send(true,packet.key,'fixture-owner','main_channel')).status,200);
    assertEquals((await send(true,packet.key,'fixture-owner','main_channel')).status,409);
    assertEquals(delivered,[{message:packet.pages[0],destination:'test_group'},{message:packet.pages[0],destination:'main_channel'}]);
    const history=await(await get(reportPath,'fixture-owner')).json();
    assertEquals(history.history.map((row:{destination:string})=>row.destination).sort(),['main_channel','test_group']);
    // Exact restricted runtime role: owner sees receipts; ordinary JWT sees none.
    const deliveryRole=await pool.connect();
    try {
      await deliveryRole.query('begin');
      await deliveryRole.query("select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000090',true)");
      await deliveryRole.query('set local role p08_ir_service');
      assertEquals((await deliveryRole.query('select count(*)::int count from private.p06_delivery where tournament_id=$1',[team])).rows[0].count,2);
      await deliveryRole.query('savepoint wrong_actor');
      let refused=false;
      try{await deliveryRole.query(`insert into private.p06_delivery(tournament_id,revision,template,part,actor_id,state,destination) values($1,99,'results',0,'00000000-0000-0000-0000-000000000091','reserved','test_group')`,[team]);}catch{refused=true;}
      assert(refused);await deliveryRole.query('rollback to savepoint wrong_actor');
      await deliveryRole.query(`insert into private.p06_delivery(tournament_id,revision,template,part,actor_id,state,destination) values($1,99,'results',0,'00000000-0000-0000-0000-000000000090','reserved','test_group')`,[team]);
      assertEquals((await deliveryRole.query(`update private.p06_delivery set state='sent' where tournament_id=$1 and revision=99 and destination='test_group'`,[team])).rowCount,1);
      await deliveryRole.query("select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000091',true)");
      assertEquals((await deliveryRole.query('select count(*)::int count from private.p06_delivery where tournament_id=$1',[team])).rows[0].count,0);
    }finally{await deliveryRole.query('rollback');deliveryRole.release();}

    await pool.query("update public.tournaments set platform_settings=jsonb_set(platform_settings,'{publicBracket}','false') where id=$1",[team]);
    assertEquals((await(await get(publicPath)).json()).knockoutMatches,undefined);
    assertEquals((await send(true,packet.key)).status,409);
    await publication(request('/api/tournament-announcements?id='+team,{kind:'revoke'}));
    assertEquals((await get(publicPath)).status,404);
    await pool.query("update public.tournaments set status='draft' where id=$1",[individual]);
    assertEquals((await get('/api/published-tournaments?id='+individual)).status,404);
  } finally { await pool.end() }
});

