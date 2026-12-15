import { assertEquals, assertRejects } from 'jsr:@std/assert';
import pg from 'npm:pg@8.16.3';
import { postgresTournamentKnockout } from '../src/postgresTournamentKnockout.ts';
import { postgresTournamentGroupStore, type GroupPgConnection } from '../src/postgresTournamentGroupStore.ts';
import { prepareGroupSchedule, saveGroupResult, confirmGroupResults } from '../src/tournamentGroupOperations.ts';
import { readGroupStage } from '../src/tournamentGroupStage.ts';

const id = (n: number) => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');

Deno.test('PostgreSQL: official 32-to-16 bridge, atomic writes, ACL, and legacy draw compatibility', async () => {
  const host = Deno.env.get('P04_PG_SOCKET');
  if (!host?.startsWith('/tmp/')) throw new Error('Temporary Unix socket is required');
  const pool = new pg.Pool({host,port:55432,database:'p04_fixture',user:'postgres'});
  const actor = id(90);
  const connect = (role: 'owner' | 'manager') => async () => {
    const client = await pool.connect();
    await client.query("select set_config('fixture.role',$1,false)", [role]);
    return client as unknown as GroupPgConnection;
  };
  const writer = postgresTournamentKnockout(connect('owner'), { auth: {
    getUser: () => Promise.resolve({ data:{ user:{id:actor} }, error:null }),
  } });
  const denied = postgresTournamentKnockout(connect('manager'), { auth: {
    getUser: () => Promise.resolve({ data:{ user:{id:id(91)} }, error:null }),
  } });
  try {
    const noSession = postgresTournamentKnockout(connect('owner'), { auth: {
      getUser: () => Promise.resolve({ data:{ user:null }, error:null }),
    } });
    await assertRejects(() => noSession.createDraw(id(1)), Error, 'Authenticated server session required');
    const mench = await writer.createDraw(id(3));
    assertEquals([mench.plan.entrantCount,mench.plan.preliminaryCount,mench.plan.byeCount],[24,8,8]);
    await assertRejects(() => denied.createDraw(id(1)));
    await assertRejects(() => writer.createDraw(id(1)), Error, 'Official group qualification required');
    const rules = (await pool.query('select rules from private.p02_registration_config where tournament_id=$1',[id(1)])).rows[0].rules;
    const groups = postgresTournamentGroupStore(connect('owner'), actor);
    let stage = await prepareGroupSchedule(groups,id(1), () => Promise.resolve({
      rules, optedIn:true, rosterLocked:true, tournamentStatus:'published', hasOfficialKnockout:false,
      entrants:Array.from({length:32},(_,i)=>({playerId:id(i+3),publicId:'P'+(i+3)})),
      existingMatches:[], random:()=>0.99,
    }));
    assertEquals(stage.matches.length,48);
    for (const match of stage.matches) {
      stage = await saveGroupResult(groups,{tournamentId:id(1),actorId:actor,matchId:match.id,expectedRevision:0,
        result:{kind:'score',scores:match.player_one_id<match.player_two_id?[5,0]:[0,5]}});
    }
    stage = await confirmGroupResults(groups,id(1),stage.revision);
    const ids = readGroupStage(stage).flatMap(group=>group.officialQualifiers.map(entrant=>id(Number(entrant.publicId.slice(1))+100)));
    const race = await Promise.allSettled([writer.createDraw(id(1)),writer.createDraw(id(1))]);
    assertEquals(race.filter(row=>row.status==='fulfilled').length,1);
    const completed = race.find(row=>row.status==='fulfilled')!;
    const draw = completed.value;
    assertEquals(draw.plan.entrantCount,16);
    assertEquals(draw.plan.matches.flatMap(match=>[match.slotOne,match.slotTwo])
      .flatMap(slot=>slot.kind==='entrant'?[slot.entrant.registrationId]:[]).sort(),[...ids].sort());

    const groupMatch = stage.matches.find(match=>[match.player_one_id,match.player_two_id].sort().join() === [id(3),id(11)].join())!;
    await assertRejects(() => saveGroupResult(groups,{tournamentId:id(1),actorId:actor,matchId:groupMatch.id,
      expectedRevision:1,expectedStageRevision:stage.revision,reason:'change qualifier order',
      result:{kind:'score',scores:groupMatch.player_one_score===5?[0,5]:[5,0]}}), Error,'dependent knockout slot');

    const command = { tournamentId:id(1),matchId:draw.plan.matches[0].id,expectedRevision:1,
      decision:{kind:'score' as const,scores:[6,4] as const} };
    const results = await Promise.allSettled([writer.saveResult(command),writer.saveResult(command)]);
    assertEquals(results.filter(row=>row.status==='fulfilled').length,1);
    await writer.saveResult({...command,expectedRevision:2,decision:{kind:'score',scores:[7,4]},reason:'checked score'});
    const audit = (await pool.query('select count(*)::int as count, min(recorded_by::text) as actor from public.tournament_knockout_result_history where tournament_id=$1',[id(1)])).rows[0];
    assertEquals(audit,{count:2,actor});

    const legacy = await pool.connect();
    try {
      await legacy.query("select set_config('fixture.role','owner',false),set_config('fixture.uid',$1,false)",[actor]);
      await legacy.query('set role authenticated');
      const opened = await legacy.query('select public.tournament_knockout_create_draw($1) as result',[id(2)]);
      assertEquals(opened.rows[0].result.draw.entrant_count,2);
      await legacy.query('select public.tournament_knockout_save_result($1,$2,4,0,$3)',[id(2),'FINAL-1','']);
      await assertRejects(()=>legacy.query('select public.tournament_knockout_save_result($1,$2,6,3,$3)',[id(1),command.matchId,'legacy bypass']), Error,'versioned result writer');
    } finally { legacy.release(); }
    const versioned = (await pool.query('select revision from public.tournament_knockout_draws where tournament_id=$1',[id(1)])).rows[0];
    assertEquals(versioned.revision,3);
  } finally { await pool.end(); }
});
