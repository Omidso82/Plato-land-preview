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
  async function register(event:string,number:number,teammate?:string,principal?:number) {
    const client=await pool.connect();
    const prefix='P'+number;
    try {
      await client.query('begin');
      await client.query("select set_config('request.jwt.claim.sub',$1,true)",[id(principal??number)]);
      await client.query(`insert into public.registrations(id,tournament_id,player_id,plato_id,display_name,team_name,registration_type)
        values($1,$2,$3,$4,$4,$5,'team')`,[id(number+5000),event,id(principal??number),prefix,'Team '+number]);
      await client.query(`insert into public.registration_members(registration_id,tournament_id,plato_id,is_captain,display_name)
        values($1,$2,$3,true,$3),($1,$2,$4,false,$4)`,[id(number+5000),event,prefix,teammate??prefix+'M']);
      await client.query('commit');
    }catch(error){await client.query('rollback');throw error;}finally{client.release();}
  }
  const score={min:0,max:4,winner_min:4,loser_max:3,allow_draw:false,winner_method:'score',no_show:'forfeit'} as const;
  const groupRules={...fixture.base,format:'groups_knockout',capacity_unit:'teams',seeding:'random',
    team:{size:2,mode:'member_matrix',aggregation:'wins',member_score_max:3,roster_changes:'replace_member_before_lock'},
    knockout:{third_place:true,allow_bye:false,score,stage_scores:{}},group:{...fixture.base.group,score,tie_breakers:['score_difference','score_for','head_to_head']},
  } as TournamentRulesV1;
  try {
    assertEquals((await call(91)).data.events.map((row:{id:string})=>row.id),[id(1)]);
    assertEquals((await call(92,id(1))).status,403);
    assertEquals((await call(93,id(1))).status,403);
    assertEquals((await call(91,id(1),{kind:'close'})).status,403);
    assertEquals((await call(91,id(1),{kind:'groups'})).status,403);
    assertEquals((await call(90,id(2))).status,403);

    const legacyLane=await pool.connect();
    try {
      await legacyLane.query('begin');
      await legacyLane.query('set local role authenticated');
      await legacyLane.query('insert into public.matches(id,tournament_id) values($1,$2)',[id(99),id(2)]);
      await assertRejects(()=>legacyLane.query('insert into public.matches(id,tournament_id) values($1,$2)',[id(98),id(1)]),
        Error,'Official group stage writes require the trusted writer');
    } finally { await legacyLane.query('rollback');legacyLane.release(); }

    const ownerConnection = await pool.connect();
    try {
      await ownerConnection.query('begin');
      await ownerConnection.query(`create function public.fixture_legacy_definer() returns void
        language sql security definer set search_path='' as $$
          insert into public.matches(id,tournament_id) values(public.fi(96),public.fi(1))
        $$`);
      await ownerConnection.query('set local role authenticated');
      await assertRejects(() => ownerConnection.query('select public.fixture_legacy_definer()'),
        Error,'Official group stage writes require the trusted writer');
    } finally { await ownerConnection.query('rollback');ownerConnection.release(); }

    for(const [mode,series,offset,shared] of [['groups_knockout',12,1000,false],['knockout_only',13,2000,false],['knockout_only',14,3000,true]] as const) {
      const {group,...rest}=groupRules;
      const rules:TournamentRulesV1=mode==='groups_knockout'?groupRules:{...rest,format:mode,
        team:shared?{size:2,mode:'shared',roster_changes:'locked'}:rest.team};
      const bad=await call(90,undefined,{kind:'define',title:'تیم '+mode,seriesId:id(series),capacity:16,rules,
        details:{registrationStartsAt:'2099-12-01T00:00:00.000Z',registrationEndsAt:'2099-11-01T00:00:00.000Z'}});
      assertEquals(bad.status,400);
      const details={description:'توضیح نمونه',publicRules:'قانون نمونه',prize:'جایزه نمونه',
        registrationStartsAt:new Date(Date.now()-86400000).toISOString(),registrationEndsAt:new Date(Date.now()+86400000).toISOString(),
        startsAt:new Date(Date.now()+172800000).toISOString(),requireProfileScreenshot:false};
      const created=await call(90,undefined,{kind:'define',title:'تیم '+mode,seriesId:id(series),capacity:16,rules,details});
      assertEquals(created.status,201,JSON.stringify(created));
      const event=created.data.id;
      const saved=(await pool.query('select description,rules,prize_details,registration_starts_at,registration_ends_at,starts_at,status,registration_open from public.tournaments where id=$1',[event])).rows[0];
      assertEquals(saved.description,details.description);assertEquals(saved.rules,details.publicRules);
      assertEquals(saved.prize_details,{text:details.prize});
      assertEquals(saved.registration_starts_at.toISOString(),details.registrationStartsAt);
      assertEquals(saved.registration_ends_at.toISOString(),details.registrationEndsAt);
      assertEquals(saved.starts_at.toISOString(),details.startsAt);
      assertEquals(saved.status,'draft');assertEquals(saved.registration_open,false);
      assertEquals((await call(91,event,{kind:'publish'})).status,403);
      const edited={...details,description:'ویرایش شده',requireProfileScreenshot:true};
      const edit={kind:'edit-details',title:'عنوان اصلاح شده',details:edited} as const;
      assertEquals((await call(91,event,edit)).status,403);
      assertEquals((await call(90,event,{...edit,details:{startsAt:'invalid'}})).status,400);
      const updated=await execute(90,event,edit);
      assertEquals(updated.details,edited);
      assertEquals(updated.event.title,edit.title);
      await execute(90,event,{...edit,details});
      await execute(90,event,{kind:'publish'});
      assertEquals((await call(90,event,edit)).status,409);
      if(mode==='groups_knockout'){
        await pool.query('insert into private.fixture_suspensions values($1,$2)',[id(series),'SuspendedMate']);
        await assertRejects(()=>register(event,offset+99,'SuspendedMate'));
      }
      for(let index=0;index<16;index++) await register(event,offset+index);
      if(mode==='groups_knockout'){
        await assertRejects(()=>register(event,offset+98,'P'+offset+'M'));
        await register(event,offset+16);
        const reserve=(await call(90,event)).data.roster.find((row:{id:string})=>row.id===id(offset+5016));
        assertEquals(reserve.is_reserve,true);
        await execute(90,event,{kind:'replace-member',registrationId:id(offset+5001),previousId:'P'+(offset+1)+'M',nextId:'NewMember',name:'عضو جدید',reason:'تأیید مالک'});
        await execute(90,event,{kind:'review',registrationId:id(offset+5000),approved:false});
        const promoted=(await call(90,event)).data.roster.find((row:{id:string})=>row.id===id(offset+5016));
        assertEquals(promoted.is_reserve,false);
        assertEquals((await pool.query('select count(*)::int as count from private.p05_member_history')).rows[0].count,1);
      }
      for(let index=mode==='groups_knockout'?1:0;index<(mode==='groups_knockout'?17:16);index++) {
        await execute(90,event,{kind:'review',registrationId:id(offset+5000+index),approved:true});
      }
      await execute(90,event,{kind:'close'});
      let state=await execute(90,event,{kind:'lock'});
      const teams=state.teams!;
      const active=state.roster!.filter(row=>row.status==='approved'&&!row.is_reserve);
      assertEquals(active.length,16);
      assertEquals(teams.filter(team=>active.some(row=>row.id===team.registrationId)).flatMap(team=>team.members).length,32);
      const legs=(a:typeof teams[number],b:typeof teams[number],firstWins:boolean)=>a.members.flatMap(one=>b.members.map(two=>({
        first:one.platoId,second:two.platoId,scores:(firstWins?[2,0]:[0,2]) as [number,number],
      })));
      if(mode==='groups_knockout'){
        state=await execute(90,event,{kind:'groups'});
        assertEquals(state.group!.matches.length,24);
        for(const match of state.group!.matches){
          const a=teams.find(team=>team.playerId===match.player_one_id)!,b=teams.find(team=>team.playerId===match.player_two_id)!;
          state=await execute(90,event,{kind:'team-result',phase:'group',matchId:match.id,expectedRevision:0,legs:legs(a,b,a.playerId<b.playerId)});
        }
        state=await execute(90,event,{kind:'confirm-groups',expectedRevision:state.group!.revision});
      }
      state=await execute(90,event,{kind:'draw'});
      assertEquals(state.knockout!.plan.entrantCount,mode==='groups_knockout'?8:16);
      state=await execute(90,event,{kind:'knockout-schedule',matchId:state.knockout!.plan.matches[0].id,
        revision:state.knockout!.revision,scheduledAt:'2027-01-10T12:00:00Z'});
      assertEquals(state.knockout!.plan.matches[0].scheduledAt,'2027-01-10T12:00:00.000Z');
      const played:string[]=[];
      for(const fixtureMatch of state.knockout!.plan.matches){
        const {plan,revision}=state.knockout!;
        const match=plan.matches.find(row=>row.id===fixtureMatch.id)!;
        const a=teams.find(team=>team.registrationId===resolveKnockoutSlot(match.slotOne,plan.matches)?.registrationId)!;
        const b=teams.find(team=>team.registrationId===resolveKnockoutSlot(match.slotTwo,plan.matches)?.registrationId)!;
        state=await execute(90,event,shared
          ? {kind:'knockout-result',matchId:match.id,expectedRevision:revision,decision:{kind:'score',scores:[4,0]}}
          : {kind:'team-result',phase:'knockout',matchId:match.id,expectedRevision:revision,legs:legs(a,b,true)});
        played.push(match.id);
      }
      const first=state.knockout!.plan.matches.find(row=>row.id===played[0])!;
      const a=teams.find(team=>team.registrationId===resolveKnockoutSlot(first.slotOne,state.knockout!.plan.matches)?.registrationId)!;
      const b=teams.find(team=>team.registrationId===resolveKnockoutSlot(first.slotTwo,state.knockout!.plan.matches)?.registrationId)!;
      assertEquals((await call(90,event,shared
        ? {kind:'knockout-result',matchId:first.id,expectedRevision:state.knockout!.revision,reason:'change winner',decision:{kind:'score',scores:[0,4]}}
        : {kind:'team-result',phase:'knockout',matchId:first.id,expectedRevision:state.knockout!.revision,reason:'change winner',legs:legs(a,b,false)})).status,409);
      await execute(90,event,{kind:'visibility',visible:true});
      state=await execute(90,event,{kind:'finish'});
      assertEquals(state.event.status,'completed');
      await execute(90,event,{kind:'archive'});
      assert(!(await call(90)).data.events.some((row:{id:string})=>row.id===event));
    }
    const seededIds=Array.from({length:32},(_,i)=>id(i+3));
    const savedSeeds:AdminCommand={kind:'save-group-seeding',expectedRevision:0,metric:'win_rate',
      stats:seededIds.map((player_id,i)=>({player_id,games_played:100,games_won:100-i})),orderedPlayerIds:seededIds};
    assertEquals((await call(91,id(1),savedSeeds)).status,403);
    const savedSeedState=await execute(90,id(1),savedSeeds);
    assertEquals(savedSeedState.groupSeeding?.revision,1);
    assertEquals(savedSeedState.groupSeeding?.orderedPlayerIds,seededIds);
    assertEquals((await call(90,id(1),savedSeeds)).status,409);
    assertEquals((await call(90,id(1),{kind:'groups',orderedPlayerIds:seededIds,seedRevision:0})).status,409);
    const [individualGroup,individualDraw]=await Promise.all([
      execute(90,id(1),{kind:'groups',orderedPlayerIds:seededIds,seedRevision:1}),
      execute(92,id(3),{kind:'draw',orderedPlayerIds:Array.from({length:24},(_,i)=>id(i+301))}),
    ]);
    assertEquals(individualGroup.group?.matches.length,48);
    assertEquals(individualGroup.groupSeeding?.revision,1);
    for(const g of individualGroup.group!.groups)assertEquals(g.entrants.map(entry=>Math.floor(seededIds.indexOf(entry.playerId)/8)).sort(),[0,1,2,3]);
    assertEquals((await call(90,id(1),{...savedSeeds,expectedRevision:1})).status,409);
    assertEquals(individualDraw.knockout?.plan.entrantCount,24);
    assertEquals(individualDraw.group,undefined);
    assertEquals(individualGroup.knockout,undefined);
    const scopedSchedule = await call(94,id(1));
    assertEquals(scopedSchedule.status,200);
    assertEquals(scopedSchedule.data.permissions,['schedule']);
    assertEquals(scopedSchedule.data.group,undefined);
    assertEquals(scopedSchedule.data.knockout,undefined);
    assertEquals(scopedSchedule.data.teams,undefined);
    assertEquals(scopedSchedule.data.roster,undefined);
    const ownerCapacity=(await call(90,id(1))).data.capacityManagement;
    assertEquals(scopedSchedule.data.capacityManagement,{capacity:ownerCapacity.capacity,occupied:ownerCapacity.occupied,reserves:ownerCapacity.reserves,canEdit:false,canWithdraw:false});
    assertEquals((await call(94,id(1),{kind:'resize-capacity',expectedCapacity:ownerCapacity.capacity,capacity:ownerCapacity.capacity+1})).status,403);
    assertEquals(Object.keys(scopedSchedule.data.schedule[0]).sort(),['editable','id','label','scheduledAt']);
    const matchId = scopedSchedule.data.schedule[0].id;
    const time = '2027-01-01T10:00:00Z';
    const changedSchedule = await execute(94,id(1),{kind:'schedule',matchId,scheduledAt:time});
    assertEquals(changedSchedule.schedule?.find(row=>row.id===matchId)?.scheduledAt,'2027-01-01T10:00:00.000Z');
    assertEquals((await call(94,id(3))).status,403);

    const legacy=await pool.query('select status from public.tournaments where id=$1',[id(2)]);
    assertEquals(legacy.rows[0].status,'published');
  }finally{await pool.end()}
});
