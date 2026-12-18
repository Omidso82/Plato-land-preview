import { assertEquals, assertRejects } from 'jsr:@std/assert';
import pg from 'npm:pg@8.16.3';
import { postgresTournamentGroupStore, type GroupPgConnection } from '../src/postgresTournamentGroupStore.ts';
import { prepareGroupSchedule, saveGroupResult, confirmGroupResults } from '../src/tournamentGroupOperations.ts';

const id = (n: number) => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');

Deno.test('PostgreSQL adapter stores one official result, rolls back stale writers and protects dependent slots', async () => {
  const host = Deno.env.get('P03_PG_SOCKET');
  if (!host?.startsWith('/tmp/')) throw new Error('Temporary Unix socket is required');
  const pool = new pg.Pool({ host, port: 55432, database: 'p03_fixture', user: 'postgres' });
  const actorId = id(90);
  const connect = (role: 'owner' | 'manager') => async () => {
    const client = await pool.connect();
    await client.query("select set_config('fixture.role',$1,false)", [role]);
    return client as unknown as GroupPgConnection;
  };
  try {
    const store = postgresTournamentGroupStore(connect('owner'), actorId);
    const rules = (await pool.query('select rules from private.p02_registration_config where tournament_id=$1',[id(1)])).rows[0].rules;
    const outsider = postgresTournamentGroupStore(connect('manager'), id(91));
    await assertRejects(() => outsider.withTournamentLock(id(1), () => Promise.resolve()));
    let stage = await prepareGroupSchedule(store, id(1), () => Promise.resolve({
      rules, optedIn:true, rosterLocked:true, tournamentStatus:'published', hasOfficialKnockout:false,
      entrants:[3,4,5,6].map(n => ({playerId:id(n),publicId:'P'+n})), existingMatches:[], random:()=>0.99,
    }));
    const command = (match: typeof stage.matches[number], direction: boolean, winner = 5) => ({
      actorId, tournamentId:id(1), matchId:match.id, expectedRevision:match.revision,
      result:{kind:'score' as const,scores: (direction ? [winner,0] : [0,winner]) as [number,number]},
    });
    const first = stage.matches[0];
    const race = await Promise.allSettled([saveGroupResult(store,command(first,true)), saveGroupResult(store,command(first,true))]);
    assertEquals(race.filter(row => row.status==='fulfilled').length,1);
    // Correct the first fixture to its deterministic result if necessary.
    stage = await store.withTournamentLock(id(1), async tx => (await tx.readStage())!);
    for (const match of stage.matches) {
      const expected = match.player_one_id < match.player_two_id;
      if (match.revision && (match.player_one_score === 5) === expected) continue;
      stage = await saveGroupResult(store,{...command(match,expected),reason:match.revision?'fixture correction':undefined});
    }
    stage = await confirmGroupResults(store,id(1),stage.revision);
    await pool.query('insert into public.tournament_knockout_draws values($1)',[id(1)]);
    const topPair = stage.matches.find(match=>[match.player_one_id,match.player_two_id].sort().join() === [id(3),id(4)].join())!;
    const expected = topPair.player_one_id < topPair.player_two_id;
    await assertRejects(() => saveGroupResult(store,{...command(topPair,!expected),expectedStageRevision:stage.revision, reason:'changes slots'}), Error, 'dependent knockout slot');
    const corrected = await saveGroupResult(store,{...command(topPair,expected,6),expectedStageRevision:stage.revision,reason:'score correction'});
    assertEquals(corrected.finalized,true);
    const audit = await pool.query(`select count(*)::int as count from private.p03_group_audit
      where change->>'reason'='score correction' and actor_id=$1`,[actorId]);
    assertEquals(audit.rows[0].count,1);
  } finally {
    await pool.end();
  }
});
