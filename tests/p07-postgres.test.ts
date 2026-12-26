import {assert,assertEquals} from 'jsr:@std/assert@1';
import {createPredictionServer} from '../ops/universal-tournament/p07/predictionServer.ts';
import {fixtureAuth,fixturePool,id,makeTournamentFixture,request,services} from './p06-fixture.ts';
import type {AdaptiveSnapshot} from '../src/adaptiveTournamentContract.ts';
import type {GroupPgConnection} from '../src/postgresTournamentGroupStore.ts';
import type {PublishedTournament} from '../src/publishedTournament.ts';

export const publicPath='/api/universal-prediction';
export const adminPath=publicPath+'-admin';
export const closeTime=()=>new Date(Date.now()+3600_000).toISOString();
Deno.test('P07 predictions and locked team registry, with independent tournaments and immutable evaluations',async()=>{
  const pool=fixturePool();
  try {
    const {publication,admin}=services(pool);
    const handler=createPredictionServer(async()=>await pool.connect() as unknown as GroupPgConnection,fixtureAuth);
    async function call(path:string,event:string,body?:object,token='fixture-owner',status=200){
      const response=await handler(request(path+'?id='+event,body,token));
      const data=await response.json();
      assertEquals(response.status,status,JSON.stringify(data));
      return data;
    }
    const published=async(event:string):Promise<PublishedTournament> =>
      (await publication(request('/api/published-tournaments?id='+event,undefined,''))).json();
    let teamScore='',teamWinner='',champion='';
    const {team,individual,draft,publish}=await makeTournamentFixture(pool,async(event,publishEvent)=>{
      await publishEvent(event);
      const doc=await published(event);
      assertEquals(doc.roster?.length,16);
      const match=doc.groupMatches![0];
      const create=async(type:string)=>(await call(adminPath,event,{kind:'create',type,
        title:'پیش‌بینی '+type,phase:'group',matchId:match.matchId,close:closeTime()})).id;
      teamScore=await create('score');teamWinner=await create('winner');champion=await create('champion');
      assertEquals((await call(publicPath,event,undefined,'')).questions,[]);
      for(const question of [teamScore,teamWinner,champion])await call(adminPath,event,{kind:'publish',question});
      await call(publicPath,event,{kind:'answer',question:teamScore,answer:[4,0]},'fixture-user',200);
      await call(publicPath,event,{kind:'answer',question:teamScore,answer:[0,4]},'fixture-user',409);
      const racers=await Promise.all([0,1].map(()=>handler(request(publicPath+'?id='+event,
        {kind:'answer',question:teamWinner,answer:match.slots[0].entrant?.publicId},'fixture-manager'))));
      assertEquals(racers.map(response=>response.status).sort(),[200,409]);
      const drafts=await call(publicPath,event,undefined,'');
      assertEquals(drafts.questions.find((item:{id:string})=>item.id===teamScore).own_answer,null);
      await call(adminPath,event,{kind:'close',question:teamScore},'fixture-manager',403);
      await call(adminPath,event,{kind:'close',question:teamScore});
    });
    await publish(team);await publish(individual);
    const teamDoc=await published(team);
    const packet=await (await publication(request('/api/tournament-announcements?id='+team+'&template=results'))).json();
    assert(packet.pages.every((page:string)=>page.length<=3900));
    assert(packet.pages.join('\n').includes('نتایج رسمی'));
    assert(packet.pages.join('\n').includes('secret-member-')); // owner-only verified Plato IDs
    assertEquals(packet.deliveryEnabled,false);
    assertEquals(teamDoc.archived,true);
    assertEquals(teamDoc.podium?.map(row=>row.placement),[1,2,3,4]);
    assert(!JSON.stringify(teamDoc).includes('secret-'));
    const championAlias=teamDoc.podium?.find(rank=>rank.placement===1)?.entrants[0].publicId;
    assert(championAlias);
    assertEquals((await call(adminPath,team,{kind:'preview',question:champion})).answer,championAlias);
    const preview=await call(adminPath,team,{kind:'preview',question:teamScore});
    assertEquals(preview.total,1);
    assertEquals(preview.answer,teamDoc.groupMatches![0].result?.scores);
    await call(adminPath,team,{kind:'record',question:teamScore,key:preview.key});
    await call(adminPath,team,{kind:'record',question:teamScore,key:preview.key});
    assertEquals((await pool.query('select count(*)::int n from private.p07_evaluation where question_id=$1',[teamScore])).rows[0].n,1);
    assert((await call(adminPath,team,{kind:'preview',question:teamWinner})).answer);
    await call(publicPath,draft,undefined,'',404);
    await call(adminPath,individual,{kind:'preview',question:teamScore},'fixture-owner',404);

    const solo=await published(individual);
    const pending=solo.knockoutMatches!.find(match=>!match.result&&match.slots.every(slot=>slot.entrant?.publicId))!;
    const exact=(await call(adminPath,individual,{kind:'create',type:'score',title:'امتیاز انفرادی',phase:'knockout',
      matchId:pending.matchId,close:closeTime()})).id;
    const custom=(await call(adminPath,individual,{kind:'create',type:'custom',title:'انتخاب سفارشی',
      choices:['الف','ب'],close:closeTime()})).id;
    for(const question of [exact,custom])await call(adminPath,individual,{kind:'publish',question});
    await call(publicPath,individual,{kind:'answer',question:exact,answer:[5,0]},'fixture-user',200);
    await call(publicPath,individual,{kind:'answer',question:custom,answer:'1'},'',401);
    await call(publicPath,individual,{kind:'answer',question:custom,answer:'2'},'fixture-user');
    await pool.query("update private.p07_question set closes_at=clock_timestamp()-interval '1 second' where id=$1",[custom]);
    await call(publicPath,individual,{kind:'answer',question:custom,answer:'2'},'fixture-manager',409);
    await call(adminPath,individual,{kind:'custom-key',question:custom,answer:'2',reason:'تصمیم مستند مصنوعی'});
    const customPreview=await call(adminPath,individual,{kind:'preview',question:custom});
    assertEquals(customPreview.correct,1);
    await call(adminPath,individual,{kind:'record',question:custom,key:customPreview.key});
    await call(adminPath,individual,{kind:'custom-key',question:custom,answer:'1',reason:'اصلاح مصنوعی'});
    await call(adminPath,individual,{kind:'record',question:custom,key:customPreview.key},'fixture-owner',409);
    assertEquals((await call(adminPath,individual,{kind:'preview',question:custom})).correct,0);

    const soloDraw=await pool.query('select revision from public.tournament_knockout_draws where tournament_id=$1',[individual]);
    const record=async(expectedRevision:number,scores:number[],reason?:string,matchId=pending.matchId)=>{
      const response=await admin(request('/api/adaptive-tournament?id='+individual,{kind:'knockout-result',
        matchId,expectedRevision,decision:{kind:'score',scores},reason}));
      assertEquals(response.status,200,await response.text());
    };
    await record(soloDraw.rows[0].revision,[5,0]);
    await call(publicPath,individual,{kind:'answer',question:exact,answer:[5,0]},'fixture-manager',409);
    await call(adminPath,individual,{kind:'close',question:exact});
    await publish(individual);
    const first=await call(adminPath,individual,{kind:'preview',question:exact});
    assertEquals(first.correct,1);
    await call(adminPath,individual,{kind:'record',question:exact,key:first.key});
    await record(soloDraw.rows[0].revision+1,[6,4],'اصلاح نتیجهٔ مصنوعی');
    assertEquals((await call(adminPath,individual,{kind:'preview',question:exact})).key,first.key);
    await publish(individual);
    const corrected=await call(adminPath,individual,{kind:'preview',question:exact});
    assertEquals(corrected.answer,[6,4]);assertEquals(corrected.correct,0);
    await call(adminPath,individual,{kind:'record',question:exact,key:corrected.key});
    assertEquals((await pool.query('select count(*)::int n from private.p07_evaluation where question_id=$1',[exact])).rows[0].n,2);

    if(Deno.env.get('P08_ACCEPTANCE')==='true'){
      const path='/api/adaptive-tournament?id='+individual;
      const snapshot:AdaptiveSnapshot=await (await admin(request(path))).json();
      let revision=snapshot.knockout!.revision;
      for(const match of snapshot.knockout!.plan.matches){
        if(!match.winnerRegistrationId)await record(revision++,[5,0],undefined,match.id);
      }
      for(const kind of ['finish','archive']){
        const response=await admin(request(path,{kind}));
        assertEquals(response.status,200,await response.text());
      }
      await publish(individual);
      assertEquals((await published(individual)).podium?.map(row=>row.placement),[1,2,3,4]);
      assertEquals((await published(individual)).archived,true);
      await call(adminPath,individual,{kind:'registry'});
      assertEquals((await pool.query('select count(*)::int n from private.p07_registry_roster where tournament_id=$1',[individual])).rows[0].n,24);
    }

    await pool.query("insert into public.plato_land_temp_players(id,plato_id) values($1,'Legacy Synthetic'),($2,'secret-member-100')",[id(900),id(901)]);
    await pool.query("insert into public.plato_land_temp_player_entries(player_id,event_key,source_table) values($1,'series2','fixture')",[id(900)]);
    await call(adminPath,team,{kind:'registry'},'fixture-user',403);
    await call(adminPath,team,{kind:'registry'});
    await call(adminPath,team,{kind:'registry'});
    const roster: {registration_id:string;player_id:string;captain:boolean}[]=(await pool.query('select * from private.p07_registry_roster where tournament_id=$1',[team])).rows;
    assertEquals(roster.length,32);assert(!roster.some(row=>row.player_id===id(901)));assertEquals(roster.filter(row=>row.captain).length,16);
    const ranks=(await pool.query('select placements from private.p07_registry_revision where tournament_id=$1',[team])).rows;
    assertEquals(ranks.length,1);
    const winners=roster.filter(row=>ranks[0].placements[row.registration_id]===1);
    assertEquals(winners.length,2);
    await pool.query(`insert into public.plato_land_suspension_records(plato_id,reason,record_status)
      select plato_id,'محرومیت مصنوعی','lifted' from public.plato_land_temp_players where id=$1`,[winners[0].player_id]);
    const profile=await handler(request(adminPath+'?player='+winners[0].player_id));
    assertEquals(profile.status,200);
    const data=await profile.json();
    assertEquals(data.entries[0].results[0].placement,'1');assert(data.entries[0].group_points>=0);assertEquals(data.suspensions[0].status,'lifted');
    const outgoing=await (await handler(request(adminPath+'?player='+id(901)))).json();
    assertEquals(outgoing.membershipHistory[0].joined,false);assertEquals(outgoing.entries,[]);
    const incomingId=(await pool.query("select id from public.plato_land_temp_players where plato_id='replacement-member-100'")).rows[0].id;
    const incoming=await (await handler(request(adminPath+'?player='+incomingId))).json();
    assertEquals(incoming.membershipHistory[0].joined,true);assertEquals(incoming.entries.length,1);
    assertEquals((await pool.query("select has_table_privilege('authenticated','private.p07_answer','SELECT') allowed")).rows[0].allowed,false);
    assertEquals((await pool.query('select source_table from public.plato_land_temp_player_entries where player_id=$1',[id(900)])).rows[0].source_table,'fixture');
  } finally {await pool.end();}
});
