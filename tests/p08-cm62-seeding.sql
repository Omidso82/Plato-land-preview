\set ON_ERROR_STOP on
-- Disposable synthetic database; no real user data.
do $$ begin
 if not exists(select from pg_roles where rolname='anon') then create role anon; end if;
 if not exists(select from pg_roles where rolname='authenticated') then create role authenticated; end if;
 if not exists(select from pg_roles where rolname='service_role') then create role service_role; end if;
 if not exists(select from pg_roles where rolname='p08_ir_service') then create role p08_ir_service nologin noinherit nosuperuser nocreatedb nocreaterole nobypassrls; end if;
end $$;
create schema auth;
create schema private;
create function public.fi(n int) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid $$;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('fixture.uid',true),'')::uuid $$;
create function private.has_role(text[]) returns boolean language sql stable as $$ select auth.uid()=public.fi(90) and 'owner'=any($1) $$;
create function private.can_manage_tournament_section(uuid,text) returns boolean language sql stable as $$ select private.has_role(array['owner']) or (auth.uid()=public.fi(91) and $1=public.fi(1) and $2='groups') $$;
create table public.tournaments(id uuid primary key,status text,registration_open boolean);
create table private.p02_registration_config(tournament_id uuid primary key,rules jsonb,roster_locked_at timestamptz);
create table public.registrations(tournament_id uuid,player_id uuid,status text,is_reserve boolean);
create table private.p03_group_stage(tournament_id uuid);
create table public.tournament_knockout_draws(tournament_id uuid);
create table public.matches(tournament_id uuid);
grant usage on schema private to p08_ir_service;
insert into public.tournaments values(fi(1),'published',false),(fi(2),'published',false),(fi(3),'published',true);
insert into private.p02_registration_config values
 (fi(1),'{"format":"groups_knockout","seeding":"ranked"}',now()),
 (fi(2),'{"format":"groups_knockout","seeding":"ranked"}',now()),
 (fi(3),'{"format":"groups_knockout","seeding":"ranked"}',null);
insert into public.registrations values(fi(1),fi(10),'approved',false),(fi(1),fi(11),'registered',false),
 (fi(1),fi(12),'pending',true),(fi(2),fi(20),'approved',false),(fi(2),fi(21),'approved',false);
\ir ../ops/universal-tournament/p08/CM62-GROUP-SEEDING-CANDIDATE.sql
\ir ../ops/universal-tournament/p08/CM62-GROUP-SEEDING-ROLLBACK.sql
\ir ../ops/universal-tournament/p08/CM62-GROUP-SEEDING-CANDIDATE.sql
do $$ begin
 if has_table_privilege('p08_ir_service','private.p09_group_seeding','SELECT') or has_table_privilege('p08_ir_service','private.p09_group_seeding','INSERT')
    or has_function_privilege('anon','private.p09_read_group_seeding(uuid)','EXECUTE')
    or has_function_privilege('authenticated','private.p09_save_group_seeding(uuid,int,text,jsonb,jsonb)','EXECUTE')
    or has_function_privilege('service_role','private.p09_save_group_seeding(uuid,int,text,jsonb,jsonb)','EXECUTE') then
    raise exception 'Excessive seeding privilege';
 end if;
end $$;
set role p08_ir_service;
select set_config('fixture.uid',fi(90)::text,false);
do $$
declare stats jsonb:=jsonb_build_array(jsonb_build_object('player_id',fi(10),'games_played',10,'games_won',7),
  jsonb_build_object('player_id',fi(11),'games_played',null,'games_won',null));
 ord jsonb:=jsonb_build_array(fi(10),fi(11)); other jsonb:=jsonb_build_array(fi(10),fi(12));
begin
 if private.p09_read_group_seeding(fi(1)) is not null then raise exception 'Unexpected data'; end if;
 if private.p09_save_group_seeding(fi(1),0,'win_rate',stats,ord)<>1 then raise exception 'Save revision';end if;
 if private.p09_read_group_seeding(fi(1))->'stats'<>stats then raise exception 'Statistics not persisted';end if;
 if private.p09_read_group_seeding(fi(2)) is not null then raise exception 'Other tournament leaked';end if;
 begin perform private.p09_save_group_seeding(fi(1),0,'wins',stats,ord); raise exception 'Stale accepted'; exception when serialization_failure then null;end;
 begin perform private.p09_save_group_seeding(fi(1),1,'wins',stats,other);raise exception 'Reserve accepted'; exception when invalid_parameter_value then null;end;
 begin perform private.p09_save_group_seeding(fi(1),1,'wins',jsonb_set(stats,'{0,games_won}','11'),ord);raise exception 'Invalid stats accepted'; exception when invalid_parameter_value then null;end;
 begin perform private.p09_save_group_seeding(fi(3),0,'games',stats,ord);raise exception 'Unlocked accepted'; exception when object_not_in_prerequisite_state then null;end;
 if private.p09_save_group_seeding(fi(1),1,'games',stats,jsonb_build_array(fi(11),fi(10)))<>2 then raise exception 'Second revision';end if;
 perform set_config('fixture.uid',fi(91)::text,false);
 if private.p09_read_group_seeding(fi(1))->>'metric'<>'games' then raise exception 'Group manager read failed';end if;
 begin perform private.p09_save_group_seeding(fi(1),2,'wins',stats,ord);raise exception 'Manager saved';exception when insufficient_privilege then null;end;
 begin perform private.p09_read_group_seeding(fi(2));raise exception 'Unauthorized tournament read';exception when insufficient_privilege then null;end;
end $$;
reset role;
insert into private.p03_group_stage values(fi(1));
set role p08_ir_service;
select set_config('fixture.uid',fi(90)::text,false);
do $$ begin
 begin perform private.p09_save_group_seeding(fi(1),2,'wins','[]','[]');raise exception 'Post-draw accepted';exception when object_not_in_prerequisite_state then null;end;
end $$;
reset role;
do $$ begin
 if (select count(*) from private.p09_group_seeding where tournament_id=fi(1))<>2 then raise exception 'History changed';end if;
end $$;
select 'CM62_SEEDING_SQL_OK';
