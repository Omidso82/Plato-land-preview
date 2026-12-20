import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

// Use the repository's existing temporary, runner-local PostgreSQL 17 cluster.
// This executable deliberately refuses every other host, database and opt-in.
assert.equal(process.env.CM101_TEST_ONLY,'1','explicit synthetic database opt-in required');
assert.equal(process.env.PGPORT,'55432');
assert.equal(process.env.PGDATABASE,'plato_cm101_test');
assert.ok(process.env.PGPASSWORD,'synthetic PostgreSQL password required');
const psqlArgs=['-X','-qAt','-v','ON_ERROR_STOP=1','-h','127.0.0.1','-p','55432','-U','postgres','-d','plato_cm101_test','-f','-'];
const literal=value=>value===null?'null':"E'"+String(value).replaceAll('\\','\\\\').replaceAll("'","''")+"'";
let role='postgres', testUid=null;
function run(sql,restoreSession=true){
 const prefix=restoreSession?('set role '+role+';\n'+(testUid===null?'':'set test.uid='+literal(testUid)+';\n')):'';
 const result=spawnSync('psql',psqlArgs,{input:prefix+sql+'\n',encoding:'utf8',maxBuffer:8*1024*1024,env:process.env});
 if(result.error)throw result.error;
 if(result.status!==0)throw new Error((result.stderr||result.stdout||'psql failed').trim());
 return result.stdout.trim();
}
assert.equal(run("select current_database()||':'||(current_setting('server_version_num')::int/10000);",false),'plato_cm101_test:17');
assert.equal(run("select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind in ('r','p','v','m');",false),'0','test database must be empty');
const db={
 async exec(sql){
  run(sql);
  // Only test instructions issuing explicit SET/RESET affect the next invocation.
  // PostgreSQL auth.uid() uses this exact synthetic user GUC.
  for(const match of sql.matchAll(/(?:^|;)\s*(reset role|set role\s+(anon|authenticated|service_role|postgres)|set test\.uid\s*=\s*'([^']*)')\s*(?=;|$)/gi)){
   if(/^reset role/i.test(match[1]))role='postgres';
   else if(match[2])role=match[2];
   else if(match[3]!==undefined)testUid=match[3];
  }
 },
 async query(sql,params=[]){
  const statement=sql.replace(/\$(\d+)/g,(_,n)=>{
   assert.ok(Number(n)>=1&&Number(n)<=params.length,'missing synthetic parameter');
   return literal(params[Number(n)-1]);
  }).trim().replace(/;$/,'');
  if(/^select\s/i.test(statement))return {rows:JSON.parse(run("select coalesce(json_agg(result),'[]'::json)::text from ("+statement+") result;"))};
  run(statement+';');
  return {rows:[]};
 },
 async close(){}
};
await db.exec(`
create role anon;
create role authenticated;
create role service_role;
create schema auth;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid',true),'')::uuid $$;
grant usage on schema auth to authenticated;
create table user_roles(user_id uuid,role text);
grant select on user_roles to authenticated;
insert into user_roles values ('00000000-0000-0000-0000-000000000001','owner');
create table plato_land_temp_game_types(game_key text primary key,label text not null,icon text default 'game',sort_order integer default 100,is_active boolean default true);
insert into plato_land_temp_game_types(game_key,label) values ('backgammon','Backgammon');
create table plato_land_series2_registration_requests(id uuid primary key,plato_id text not null,created_at timestamptz not null default now());
create table plato_land_series3_registration_requests(like plato_land_series2_registration_requests including all, registration_status text);
create table plato_land_series4_registration_requests(like plato_land_series3_registration_requests including all,plato_id_normalized text generated always as(lower(btrim(plato_id))) stored unique);
create table plato_land_black_friday_registration_requests(like plato_land_series2_registration_requests including all,selection_status text,plato_id_normalized text generated always as(lower(btrim(plato_id))) stored unique);
create table plato_land_black_friday_games(match_slot integer,game_no integer,player_a uuid,player_b uuid,score_a integer,score_b integer);
create table plato_land_black_friday_matches(slot integer,team_a uuid,team_b uuid,winner uuid);
create table plato_land_black_friday_teams(id uuid,name text,player_a uuid,player_b uuid);
create table plato_land_series3_knockout_match_results(match_id text,event_key text,stage_key text,player_a_plato_id text,player_b_plato_id text,score_a smallint,score_b smallint,result_status text,updated_at timestamptz);
create table plato_land_series3_third_place_playoff(event_key text,player_a_plato_id text,player_b_plato_id text,score_a integer,score_b integer,result_status text,updated_at timestamptz);
grant select on plato_land_series3_knockout_match_results,plato_land_series3_third_place_playoff to authenticated;
create table plato_land_series4_group_match_results(match_id text,event_key text,group_name text,match_date date,player_a_plato_id text,player_b_plato_id text,score_a smallint,score_b smallint,result_status text,updated_at timestamptz);
create table plato_land_series4_knockout_draw(bracket jsonb);
create table plato_land_series4_knockout_scores(match_id text,score_a integer,score_b integer,version integer);
create table plato_land_series4_knockout_score_history(match_id text,version integer,saved_at timestamptz);
create table plato_land_series4_cutoff_playoff(player_a text,player_b text,score_a integer,score_b integer,saved_at timestamptz);
grant select on plato_land_series4_group_match_results,plato_land_series4_knockout_draw,plato_land_series4_knockout_scores,plato_land_series4_knockout_score_history,plato_land_series4_cutoff_playoff to authenticated;
`);
const foundation=readFileSync('supabase/migrations/20261120104404_plato_land_temporary_player_registry_and_history.sql','utf8');
await db.exec(foundation.split('insert into public.plato_land_temp_players(plato_id)\nselect distinct')[0].replaceAll("in ('series2','series3')","in ('series1','series2','series3')"));
await db.exec(`
alter table plato_land_temp_player_entries add game_type_key text not null default 'backgammon';
alter table plato_land_temp_player_matches add game_type_key text not null default 'backgammon';
insert into plato_land_series2_registration_requests(id,plato_id) values ('00000000-0000-0000-0000-000000000010','Alpha');
insert into plato_land_black_friday_registration_requests(id,plato_id,selection_status) values
('00000000-0000-0000-0000-000000000011','alpha','accepted'),
('00000000-0000-0000-0000-000000000012','Bravo','excluded');
insert into plato_land_series4_registration_requests(id,plato_id,registration_status) values
('00000000-0000-0000-0000-000000000013','BRAVO','main');
`);
await db.exec(readFileSync('docs/temporary-player-bank/event-registry-proposed.sql','utf8'));
await db.exec(`
create table auth.users(id uuid primary key);
create schema private;
create function private.plato_land_suspension_targets(uuid) returns uuid[] language sql immutable as $$ select '{}'::uuid[] $$;
create table plato_land_league_series(id uuid primary key,series_name text,lifecycle_status text);
create table plato_land_suspension_records(id uuid primary key,plato_id text,plato_id_normalized text generated always as(lower(btrim(plato_id))) stored,reason text,created_at timestamptz,source_series_id uuid,record_status text);
create table plato_land_suspension_target_assignments(id uuid,suspension_record_id uuid,target_series_id uuid,target_position smallint);
create table plato_land_suspension_events(id uuid,suspension_record_id uuid,event_type text,reason text,occurred_at timestamptz);
create table private.p02_league_game(game_code text,game_label text,game_aliases text[]);
insert into private.p02_league_game values ('football','Football',array['soccer']),('domino','Domino',array[]::text[]);
create table private.p02_legacy_tournament_link(tournament_id uuid primary key);
create table private.p05_member_history(id uuid primary key default gen_random_uuid(),registration_id uuid,before_member jsonb,created_at timestamptz default now());
create table tournaments(id uuid primary key,title text,game_type text,status text);
create table registrations(id uuid primary key,tournament_id uuid,player_id uuid,plato_id text,status text,registration_type text,is_reserve bool,created_at timestamptz default now(),unique(tournament_id,player_id));
create table registration_members(id uuid primary key,registration_id uuid,tournament_id uuid,plato_id text,created_at timestamptz default now());
create table matches(id uuid primary key,tournament_id uuid,player_one_id uuid,player_two_id uuid,player_one_score integer,player_two_score integer,winner_id uuid,status text,scheduled_at timestamptz,updated_at timestamptz default now(),p03_group_id text,p03_outcome text,p03_playoff bool,p05_team_legs jsonb);
create table tournament_knockout_draws(tournament_id uuid primary key,draw jsonb);
create table tournament_knockout_result_history(tournament_id uuid,match_key text,created_at timestamptz);
CREATE OR REPLACE FUNCTION private.resolve_tournament_knockout_slot(p_slot jsonb, p_matches jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_source jsonb;
  v_winner text;
  v_resolved jsonb;
begin
  if p_slot ? 'registration_id' then return p_slot; end if;
  if not (p_slot ? 'source_match') then return null; end if;
  select value into v_source from jsonb_array_elements(p_matches) as items(value)
  where value->>'key'=p_slot->>'source_match';
  if v_source is null then return null; end if;
  v_winner := v_source->>'winner_registration_id';
  if v_winner is null then return null; end if;
  v_resolved := private.resolve_tournament_knockout_slot(v_source->'slot_one',p_matches);
  if p_slot->>'source_outcome'='loser' then
    if v_resolved is not null and v_resolved->>'registration_id'<>v_winner then return v_resolved; end if;
  elsif v_resolved->>'registration_id'=v_winner then return v_resolved;
  end if;
  v_resolved := private.resolve_tournament_knockout_slot(v_source->'slot_two',p_matches);
  if p_slot->>'source_outcome'='loser' then
    if v_resolved is not null and v_resolved->>'registration_id'<>v_winner then return v_resolved; end if;
  elsif v_resolved->>'registration_id'=v_winner then return v_resolved;
  end if;
  return null;
end;
$function$

`);
// Only the generic schema/function definitions are needed here; do not rerun
// the previous regression suite or its two actual historical ID operations.
const aliasMigration=readFileSync('supabase/migrations/20261203155011_temporary_player_id_change.sql','utf8');
await db.exec(aliasMigration.split('-- Apply the exact, user-approved identity changes')[0]+'commit;');
const rows=async(sql)=>(await db.query(sql)).rows;
const uid=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
const quote=value=>"'"+value+"'";
const t1=uid(100),t2=uid(101),t3=uid(102);
const r1=uid(201),r2=uid(202),r3=uid(203),r4=uid(204),r5=uid(205),r6=uid(206);
const p1=uid(301),p2=uid(302),p3=uid(303),p4=uid(304),p5=uid(305),p6=uid(306);
const oldAlpha=(await rows("select id from plato_land_temp_players where plato_id_normalized='alpha'"))[0].id;
await db.query("select plato_land_temp_change_player_id_internal($1,'AlphaNew',null,'synthetic-fixture')",[oldAlpha]);
await db.exec(`
insert into user_roles values ('${uid(1)}','مالک کل');
insert into tournaments values ('${t1}','Football One','soccer','published'),('${t2}','Domino Team','Domino','published'),('${t3}','Already Legacy','Football','published');
insert into private.p02_legacy_tournament_link values ('${t3}');
insert into registrations(id,tournament_id,player_id,plato_id,status,registration_type,is_reserve) values
('${r1}','${t1}','${p1}','ALPHA','approved','individual',false),
('${r2}','${t1}','${p2}','Gamma','approved','individual',false),
('${r3}','${t1}','${p3}','Delta','pending','individual',true),
('${r4}','${t2}','${p4}','CaptainOne','approved','team',false),
('${r5}','${t2}','${p5}','CaptainTwo','approved','team',false),
('${r6}','${t3}','${p6}','LegacyDoNotDuplicate','approved','individual',false);
insert into registration_members(id,registration_id,tournament_id,plato_id) values
('${uid(401)}','${r4}','${t2}','CaptainOne'),
('${uid(402)}','${r4}','${t2}','MemberNew'),
('${uid(403)}','${r5}','${t2}','CaptainTwo'),
('${uid(404)}','${r5}','${t2}','MemberTwo');
insert into private.p05_member_history(registration_id,before_member) values ('${r4}','{"plato_id":"MemberOld","created_at":"2026-01-01T00:00:00Z"}');
insert into matches(id,tournament_id,player_one_id,player_two_id,player_one_score,player_two_score,winner_id,status,p03_group_id,p03_outcome,p05_team_legs) values
('${uid(501)}','${t1}','${p1}','${p2}',3,1,'${p1}','completed','A','score',null),
('${uid(502)}','${t2}','${p4}','${p5}',2,1,'${p4}','completed','A','score','[{"first":"CaptainOne","second":"CaptainTwo","scores":[3,1]},{"first":"MemberNew","second":"MemberTwo","forfeitWinner":1}]');
`);
const slot=(id,plato_id)=>({registration_id:id,plato_id});
const m=(key,decision,winner,score_one=null,score_two=null)=>({key,stage:'final',slot_one:slot(r1,'ALPHA'),slot_two:slot(r2,'Gamma'),p04_decision:decision,winner_registration_id:winner,score_one,score_two,scheduled_at:'2026-01-01T21:00:00Z'});
await db.query("insert into tournament_knockout_draws values ($1,$2)",[t1,JSON.stringify({matches:[m('forfeit',{kind:'forfeit',winner:0},r1),m('double',{kind:'double_no_show'},null),m('tie',{kind:'score',scores:[3,3],tiebreak:[1,0]},r1,3,3)]})]);
await db.query("insert into tournament_knockout_result_history values ($1,'forfeit','2026-01-02T00:00:00Z')",[t1]);
const viewTypes=await rows("select attname,format_type(atttypid,atttypmod) typ from pg_attribute where attrelid='public.plato_land_temp_player_match_feed'::regclass and attnum>0 order by attnum");
await db.exec(readFileSync('docs/temporary-player-bank/cm101-engine-integration-proposed.sql','utf8'));
assert.deepEqual(await rows("select attname,format_type(atttypid,atttypmod) typ from pg_attribute where attrelid='public.plato_land_temp_player_match_feed'::regclass and attnum>0 order by attnum"),viewTypes);
await db.exec("set role authenticated; set test.uid='"+uid(1)+"'");
const engine='engine:'+t1,team='engine:'+t2;
assert.equal((await rows("select count(*)::int n from plato_land_temp_events where event_key like 'engine:%'"))[0].n,2);
assert.equal((await rows("select player_id from plato_land_temp_player_entries where event_key="+quote(engine)+" and registration_id="+quote(r1)))[0].player_id,oldAlpha);
assert.equal((await rows("select registration_status from plato_land_temp_player_entries where registration_id="+quote(r3)))[0].registration_status,'pending_reserve');
assert.equal((await rows("select registration_status from plato_land_temp_player_entries e join plato_land_temp_players p on p.id=e.player_id where e.event_key="+quote(team)+" and p.plato_id='MemberOld'"))[0].registration_status,'source_replaced');
const before=await rows("select id,player_id,registration_id,registration_status,updated_at from plato_land_temp_player_entries order by id");
await db.query('select plato_land_temp_sync_engine()');
assert.deepEqual(await rows("select id,player_id,registration_id,registration_status,updated_at from plato_land_temp_player_entries order by id"),before);
const results=await rows("select source_match_key,result_status,winner_player_id,score_a,score_b,played_at is not null has_time from plato_land_temp_player_match_feed where event_key="+quote(engine)+" order by source_match_key");
assert.equal(results.length,4); // duplicate role must not duplicate results.
assert.equal(results.find(x=>x.source_match_key==='knockout:forfeit').winner_player_id,oldAlpha);
assert.equal(results.find(x=>x.source_match_key==='knockout:forfeit').has_time,true);
assert.equal(results.find(x=>x.source_match_key==='knockout:double').result_status,'double_no_show');
assert.equal(results.find(x=>x.source_match_key==='knockout:tie').winner_player_id,oldAlpha);
assert.equal((await rows("select count(*)::int n from plato_land_temp_player_match_feed where event_key="+quote(team)))[0].n,2); // legs, not team aggregate.
assert.equal((await rows("select count(*)::int n from plato_land_temp_player_entries where event_key='series2'"))[0].n,1);
await db.exec("reset role; update registrations set status='rejected',is_reserve=false where id="+quote(r3)+"; set role authenticated;");
await db.query("select plato_land_temp_sync_engine()");
assert.equal((await rows("select registration_status from plato_land_temp_player_entries where registration_id="+quote(r3)))[0].registration_status,'rejected');
await db.exec("reset role; update registration_members set plato_id='MemberLater' where id="+quote(uid(402))+"; insert into private.p05_member_history(registration_id,before_member) values ('"+r4+"','{\"plato_id\":\"MemberNew\",\"created_at\":\"2026-01-01T00:00:00Z\"}'); set role authenticated;");
await db.query("select plato_land_temp_sync_engine()");
assert.equal((await rows("select registration_status from plato_land_temp_player_entries e join plato_land_temp_players p on p.id=e.player_id where e.event_key="+quote(team)+" and p.plato_id='MemberNew'"))[0].registration_status,'source_replaced');
assert.equal((await rows("select registration_status from plato_land_temp_player_entries e join plato_land_temp_players p on p.id=e.player_id where e.event_key="+quote(team)+" and p.plato_id='MemberLater'"))[0].registration_status,'approved');
await db.exec("set test.uid='"+uid(2)+"'");
await assert.rejects(db.query('select plato_land_temp_sync_engine()'),/owner_required/);
assert.equal((await rows('select count(*)::int n from plato_land_temp_engine_match_results()'))[0].n,0);
await db.exec('reset role; set role anon');
await assert.rejects(db.query('select plato_land_temp_sync_engine()'),/permission denied/);
await db.exec('reset role; set role service_role');
await assert.rejects(db.query('select plato_land_temp_sync_engine()'),/permission denied/);
assert.equal((await rows('select count(*)::int n from plato_land_temp_engine_match_results()'))[0].n,6);
await db.close();
console.log('PASS: CM101 isolated sync, alias reuse, prior team member, idempotency, results, deduplication and role boundaries');
