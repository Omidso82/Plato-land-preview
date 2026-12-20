import pg from 'npm:pg@8.16.3';
import { createAdaptiveAdmin } from '../ops/universal-tournament/p05/adaptiveAdmin.ts';
import { createPublicationServer } from '../ops/universal-tournament/p06/publicationServer.ts';
import type { GroupPgConnection } from '../src/postgresTournamentGroupStore.ts';
import type { AdminCommand, AdaptiveSnapshot } from '../src/adaptiveTournamentContract.ts';
import { resolveKnockoutSlot } from '../src/tournamentKnockout.ts';

export const id=(n:number)=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
export const all={roster:true,memberNames:true,groups:true,groupResults:true,knockout:true,knockoutResults:true};
export function fixturePool(){
  const host=Deno.env.get('P05_PG_SOCKET');
  if(!host?.startsWith('/tmp/'))throw Error('Temporary Unix socket required');
  return new pg.Pool({host,port:55432,database:(Deno.env.get('P07_FIXTURE')==='true'||Deno.env.get('P08_C2_FIXTURE')==='true'||Deno.env.get('P08_C3_FIXTURE')==='true')?'p07_fixture':'p06_fixture',user:'postgres'});
}
export function fixtureAuth(request:Request){
  const token=request.headers.get('authorization')?.replace(/^Bearer /,'');
  const actor=token==='fixture-owner'?90:token==='fixture-manager'?91:token==='fixture-user'?93:null;
  return {auth:{getUser:()=>Promise.resolve({data:{user:actor?{id:id(actor)}:null},error:null})}};
}
export function services(pool:ReturnType<typeof fixturePool>, sender?:(text:string,destination:'test_group'|'main_channel')=>Promise<void>){
  const connect=async()=>await pool.connect() as unknown as GroupPgConnection;
  return {admin:createAdaptiveAdmin(connect,fixtureAuth), publication:createPublicationServer(connect,fixtureAuth,sender?{destinations:['test_group','main_channel'],send:sender}:undefined)};
}
export function request(path:string,command?:object,token='fixture-owner'){
  return new Request('http://127.0.0.1'+path,{method:command?'POST':'GET',headers:token?{authorization:'Bearer '+token}:{},
    body:command?JSON.stringify(command):undefined});
}
export async function makeTournamentFixture(pool:ReturnType<typeof fixturePool>, beforeTeamResults?:(event:string,publish:(event:string)=>Promise<void>)=>Promise<void>){
  const {admin,publication}=services(pool);
  async function mutate(event:string|undefined,command:AdminCommand):Promise<AdaptiveSnapshot> {
    const response=await admin(request('/api/adaptive-tournament'+(event?'?id='+event:''),command));
    if(!response.ok)throw Error('Fixture command '+command.kind+' '+response.status+' '+await response.text());
    return response.json();
  }
  const score={min:0,max:4,winner_min:4,loser_max:3,allow_draw:false,winner_method:'score',no_show:'forfeit'} as const;
  const rules={schema_version:1,rules_revision:1,game_code:'backgammon',format:'groups_knockout',capacity_unit:'teams',
    seeding:'random',team:{size:2,mode:'member_matrix',aggregation:'wins',member_score_max:3,roster_changes:beforeTeamResults?'replace_member_before_lock':'locked'},
    knockout:{third_place:true,allow_bye:false,score,stage_scores:{}},
    group:{score,unresolved_tie:'hold',size:4,legs:1,qualifiers:2,points:{win:3,draw:0,loss:0},tie_breakers:['score_difference']},
  } as const;
  const create=await admin(request('/api/adaptive-tournament',{kind:'define',title:'تیم‌های مصنوعی',seriesId:id(12),capacity:16,rules}));
  if(create.status!==201)throw Error(await create.text());
  const team=(await create.json()).id as string;
  await mutate(team,{kind:'publish'});
  const acceptance = Deno.env.get('P08_ACCEPTANCE')==='true';
  async function register(n:number, teammate='secret-member-'+n){
    const client=await pool.connect();
    try{
      await client.query('begin');
      await client.query("select set_config('request.jwt.claim.sub',$1,true)",[id(n)]);
      await client.query(`insert into public.registrations(id,tournament_id,player_id,plato_id,display_name,team_name,registration_type)
        values($1,$2,$3,$4,$5,$6,'team')`,[id(n+5000),team,id(n),'secret-cap-'+n,'کاپیتان '+n,'تیم '+n]);
      await client.query(`insert into public.registration_members(registration_id,tournament_id,plato_id,is_captain,display_name)
        values($1,$2,$3,true,$4),($1,$2,$5,false,$6)`,[id(n+5000),team,'secret-cap-'+n,'کاپیتان '+n,teammate,'عضو '+n]);
      await client.query('commit');
    }catch(error){await client.query('rollback');throw error;}finally{client.release();}
  }
  if(acceptance){
    await pool.query('insert into private.fixture_suspensions values($1,$2)',[id(12),'synthetic-suspended']);
    let eligibilityRejected=false;
    try{await register(117,'synthetic-suspended');}catch(error){
      if((error as {code?:string}).code!=='42501')throw error;
      eligibilityRejected=true;
    }
    if(!eligibilityRejected)throw Error('Suspended team member was accepted');
  }
  for(let n=100;n<116;n++){
    await register(n);
    if(!acceptance||n!==115)await mutate(team,{kind:'review',registrationId:id(n+5000),approved:true});
  }
  if(acceptance){
    await register(116);
    await register(118);
    await pool.query('insert into private.fixture_suspensions values($1,$2)',[id(12),'secret-member-116']);
    const before=(await pool.query('select is_reserve from public.registrations where id=$1',[id(5116)])).rows[0];
    if(!before.is_reserve)throw Error('Overflow did not enter reserve queue');
    await mutate(team,{kind:'review',registrationId:id(5115),approved:false});
    const after=(await pool.query('select is_reserve from public.registrations where id=$1',[id(5118)])).rows[0];
    if(after.is_reserve)throw Error('Eligible reserve was not promoted');
    const skipped=(await pool.query('select status,is_reserve,reserve_position from public.registrations where id=$1',[id(5116)])).rows[0];
    if(!skipped.is_reserve||skipped.status!=='pending'||!skipped.reserve_position)throw Error('Ineligible reserve history was lost');
    await mutate(team,{kind:'review',registrationId:id(5118),approved:true});
  }
  if(beforeTeamResults)await mutate(team,{kind:'replace-member',registrationId:id(5100),previousId:'secret-member-100',
    nextId:'replacement-member-100',name:'عضو جایگزین',reason:'تغییر ترکیب مصنوعی'});
  await mutate(team,{kind:'close'});
  await mutate(team,{kind:'lock'});
  let state=await mutate(team,{kind:'groups'});
  const teams=state.teams!;
  await beforeTeamResults?.(team,publish);
  function legs(a:typeof teams[number],b:typeof teams[number],firstWins:boolean){
    return a.members.flatMap(one=>b.members.map(two=>({first:one.platoId,second:two.platoId,scores:(firstWins?[2,0]:[0,2]) as [number,number]})));
  }
  for(const match of state.group!.matches){
    const a=teams.find(item=>item.playerId===match.player_one_id)!,b=teams.find(item=>item.playerId===match.player_two_id)!;
    state=await mutate(team,{kind:'team-result',phase:'group',matchId:match.id,expectedRevision:0,legs:legs(a,b,a.playerId<b.playerId)});
  }
  await mutate(team,{kind:'confirm-groups',expectedRevision:state.group!.revision});
  state=await mutate(team,{kind:'draw'});
  await mutate(team,{kind:'visibility',visible:true});
  for(const match of state.knockout!.plan.matches){
    const plan=state.knockout!.plan;
    const a=teams.find(item=>item.registrationId===resolveKnockoutSlot(match.slotOne,plan.matches)?.registrationId)!;
    const b=teams.find(item=>item.registrationId===resolveKnockoutSlot(match.slotTwo,plan.matches)?.registrationId)!;
    state=await mutate(team,{kind:'team-result',phase:'knockout',matchId:match.id,expectedRevision:state.knockout!.revision,legs:legs(a,b,true)});
  }
  await mutate(team,{kind:'finish'});
  await mutate(team,{kind:'archive'});

  const individual=id(3);
  await pool.query("update public.tournaments set title='انفرادی مصنوعی' where id=$1",[individual]);
  const solo=await mutate(individual,{kind:'draw',orderedPlayerIds:Array.from({length:24},(_,i)=>id(i+301))});
  await mutate(individual,{kind:'visibility',visible:true});
  await mutate(individual,{kind:'knockout-result',matchId:solo.knockout!.plan.matches[0].id,expectedRevision:solo.knockout!.revision,
    decision:{kind:'score',scores:[5,0]}});
  const draft=(await (await admin(request('/api/adaptive-tournament',{kind:'define',title:'پیش‌نویس خصوصی',seriesId:id(13),capacity:16,rules}))).json()).id;
  async function publish(event:string,sections=all){
    const response=await publication(request('/api/tournament-announcements?id='+event,{kind:'publish',sections}));
    if(!response.ok)throw Error('Fixture publish '+response.status+' '+await response.text());
  }
  return {team,individual,draft,publish};
}

