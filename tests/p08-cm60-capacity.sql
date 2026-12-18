\set ON_ERROR_STOP on
-- Isolated synthetic schema; no production player data. Install exact pre-change
-- guards from the rollback, then test the candidate's actual PostgreSQL code.
do $$ begin
 if not exists(select from pg_roles where rolname='anon') then create role anon; end if;
 if not exists(select from pg_roles where rolname='authenticated') then create role authenticated; end if;
 if not exists(select from pg_roles where rolname='service_role') then create role service_role; end if;
 if not exists(select from pg_roles where rolname='p08_ir_service') then
   create role p08_ir_service nologin noinherit nosuperuser nocreatedb nocreaterole nobypassrls;
 end if;
end $$;
create schema auth;
create schema private;
create function public.fi(n int) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid $$;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('fixture.uid',true),'')::uuid $$;
create function private.has_role(text[]) returns boolean language sql stable as $$ select current_setting('fixture.role',true)=any($1) $$;
create function private.can_manage_tournament_section(uuid,text) returns boolean language sql stable as $$ select current_setting('fixture.role',true) in ('owner','manager') $$;
create table public.tournaments(id uuid primary key,game_type text,status text,registration_open boolean not null,
 registration_starts_at timestamptz,registration_ends_at timestamptz,starts_at timestamptz,capacity int,platform_settings jsonb not null);
create table private.p02_registration_config(tournament_id uuid primary key,series_id uuid,external_series_id uuid,roster_locked_at timestamptz,rules jsonb);
create table public.plato_land_league_series(id uuid primary key,lifecycle_status text);
create table private.p02_external_series(id uuid primary key,lifecycle_status text);
create table private.p03_group_stage(tournament_id uuid primary key,finalized boolean);
create table public.matches(tournament_id uuid,p03_group_id text);
create table public.tournament_knockout_draws(tournament_id uuid primary key,draw jsonb);
create table public.registrations(id uuid primary key,tournament_id uuid not null,player_id uuid,plato_id text,
 status text not null,registration_type text,is_reserve boolean not null default false,
 reserve_position bigint,slot_count integer not null default 1,created_at timestamptz not null default clock_timestamp());
create table public.registration_members(registration_id uuid,tournament_id uuid,plato_id text,is_captain boolean);
create table public.profiles(id uuid primary key,plato_id text);
create table private.fixture_suspensions(series_id uuid,plato_id text);
create function private.p02_internal_eligible(uuid,text) returns boolean language sql stable as $$ select not exists(select from private.fixture_suspensions where series_id=$1 and plato_id=$2) $$;
create function private.p02_check_eligible(uuid,text) returns void language plpgsql as $$ begin if not private.p02_internal_eligible($1,$2) then raise exception 'Suspended' using errcode='42501';end if;end $$;
CREATE OR REPLACE FUNCTION private.p02_lock_planned_series(p_tournament uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare c private.p02_registration_config%rowtype;
begin
 select * into c from private.p02_registration_config where tournament_id=p_tournament;
 if not found then raise exception 'Official series registration is closed' using errcode='55000'; end if;
 if c.external_series_id is not null then
   perform 1 from private.p02_external_series s where s.id=c.external_series_id and s.lifecycle_status='planned'
     and not exists(select from public.plato_land_league_series old where old.id=s.id) for share;
 else
   perform 1 from public.plato_land_league_series s where s.id=c.series_id and s.lifecycle_status='planned' for share;
 end if;
 if not found then raise exception 'Official series registration is closed' using errcode='55000'; end if;
end;
$function$;
CREATE OR REPLACE FUNCTION private.p02_validate_members(p_tournament uuid, p_registration uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r public.registrations%rowtype;
  config private.p02_registration_config%rowtype;
  member record;
  member_count integer;
  captain_count integer;
begin
  select * into config from private.p02_registration_config where tournament_id = p_tournament;
  if not found then return; end if;
  select * into r from public.registrations where id = p_registration and tournament_id = p_tournament;
  if not found then return; end if;
  select count(*), count(*) filter (where is_captain and lower(btrim(plato_id)) = lower(btrim(r.plato_id)))
    into member_count,captain_count
  from public.registration_members where registration_id = p_registration and tournament_id = p_tournament;
  if captain_count <> 1
     or member_count <> (case when r.registration_type = 'individual' then 1
          else coalesce((select (platform_settings->>'teamSize')::int from public.tournaments where id=p_tournament),0) end)
     or exists (select 1 from public.registration_members where registration_id = p_registration
       group by lower(btrim(plato_id)) having count(*) > 1)
     or exists (select 1 from public.registration_members where registration_id = p_registration
       and tournament_id is distinct from p_tournament) then
    raise exception 'Invalid registration roster' using errcode = '22023';
  end if;
  if config.external_series_id is not null and not exists (
    select from public.registration_members m where m.registration_id=p_registration and m.is_captain
      and btrim(m.plato_id) collate pg_catalog."C"=btrim(r.plato_id) collate pg_catalog."C"
  ) then raise exception 'Exact captain Plato ID required' using errcode='42501'; end if;
  for member in select plato_id from public.registration_members where registration_id = p_registration order by plato_id collate pg_catalog."C" loop
    if coalesce(btrim(member.plato_id),'') !~ '^[A-Za-z0-9_-]{1,80}$' then
      raise exception 'Invalid participant ID' using errcode = '22023';
    end if;
    if exists (select 1 from public.registration_members m where m.tournament_id = p_tournament
      and m.registration_id <> p_registration and lower(btrim(m.plato_id)) = lower(btrim(member.plato_id)))
      or exists (select 1 from public.registrations other where other.tournament_id = p_tournament
      and other.id <> p_registration and lower(btrim(other.plato_id)) = lower(btrim(member.plato_id))) then
      raise exception 'Participant already registered' using errcode = '23505';
    end if;
    perform private.p02_check_eligible(coalesce(config.series_id,config.external_series_id),member.plato_id);
  end loop;
end;
$function$;
CREATE OR REPLACE FUNCTION private.assign_registration_reserve()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_tournament public.tournaments%ROWTYPE;
 v_slots_used bigint;
 v_new_slots bigint;
 v_reserve_enabled boolean;
 v_close_days integer;
BEGIN
 IF auth.uid() IS NULL THEN
  RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501';
 END IF;

 SELECT * INTO v_tournament
 FROM public.tournaments
 WHERE id=NEW.tournament_id
 FOR UPDATE;

 IF NOT FOUND THEN RAISE EXCEPTION 'Tournament not found' USING ERRCODE='P0002'; END IF;
 IF v_tournament.status <> 'published'
    OR NOT v_tournament.registration_open
    OR (v_tournament.registration_starts_at IS NOT NULL AND v_tournament.registration_starts_at > pg_catalog.now())
    OR (v_tournament.registration_ends_at IS NOT NULL AND v_tournament.registration_ends_at <= pg_catalog.now())
    OR (v_tournament.starts_at IS NOT NULL AND v_tournament.starts_at <= pg_catalog.now()) THEN
  RAISE EXCEPTION 'Registration is closed' USING ERRCODE='22023';
 END IF;

 v_new_slots := greatest(1,coalesce(NEW.slot_count,1));
 NEW.slot_count := v_new_slots;
 v_reserve_enabled := coalesce((v_tournament.platform_settings->>'reserve_enabled')::boolean,false);
 IF v_tournament.capacity IS NULL THEN
  NEW.is_reserve := false;
  NEW.reserve_position := NULL;
  RETURN NEW;
 END IF;

 SELECT coalesce(pg_catalog.sum(r.slot_count),0) INTO v_slots_used
 FROM public.registrations r
 WHERE r.tournament_id=NEW.tournament_id
   AND r.status IN ('pending','approved','registered')
   AND NOT coalesce(r.is_reserve,false);

 IF v_slots_used + v_new_slots <= v_tournament.capacity THEN
  NEW.is_reserve := false;
  NEW.reserve_position := NULL;
  RETURN NEW;
 END IF;

 IF NOT v_reserve_enabled THEN
  RAISE EXCEPTION 'Tournament capacity is full' USING ERRCODE='22023';
 END IF;

 v_close_days := greatest(0,coalesce(nullif(v_tournament.platform_settings->>'reserve_close_days_before','')::integer,1));
 IF v_tournament.starts_at IS NOT NULL
    AND pg_catalog.now() >= (v_tournament.starts_at::date - pg_catalog.make_interval(days=>v_close_days)) THEN
  RAISE EXCEPTION 'Reserve registration deadline has passed' USING ERRCODE='22023';
 END IF;

 NEW.is_reserve := true;
 SELECT coalesce(pg_catalog.max(r.reserve_position),0)+1 INTO NEW.reserve_position
 FROM public.registrations r
 WHERE r.tournament_id=NEW.tournament_id
   AND r.is_reserve
   AND r.status='pending';
 RETURN NEW;
END;
$function$;
grant usage on schema public,private,auth to p08_ir_service,anon,authenticated,service_role;
-- Restore exact Production trigger definitions, then attach them on this synthetic schema.
\ir ../ops/universal-tournament/p08/CM60-CAPACITY-AND-RESERVE-ROLLBACK.sql
create trigger p02_tournament_guard before update on public.tournaments for each row execute function private.p02_tournament_guard();
create trigger p02_registration_guard before insert or update or delete on public.registrations for each row execute function private.p02_registration_guard();
create trigger registrations_assign_reserve before insert on public.registrations for each row execute function private.assign_registration_reserve();
insert into private.p02_external_series values(fi(101),'planned'),(fi(102),'planned'),(fi(103),'planned'),(fi(104),'planned');
insert into public.tournaments values
(fi(1),'monster','published',true,now()-interval '1 day',now()+interval '1 day',now()+interval '2 days',2,'{"capacity_unit":"players","reserve_enabled":true}'),
(fi(2),'mench','published',true,now()-interval '1 day',now()+interval '1 day',now()+interval '2 days',2,'{"capacity_unit":"teams","reserve_enabled":true,"teamSize":2}'),
(fi(3),'legacy','published',true,null,null,null,16,'{}'),
(fi(4),'monster','draft',false,null,null,null,16,'{"capacity_unit":"players","reserve_enabled":true}'),
(fi(5),'monster','published',true,now()-interval '2 days',now()-interval '1 day',now()+interval '2 days',16,'{"capacity_unit":"players","reserve_enabled":true}');
insert into private.p02_registration_config(tournament_id,external_series_id,rules) values
(fi(1),fi(101),'{"capacity_unit":"players","format":"knockout_only"}'),
(fi(2),fi(102),'{"capacity_unit":"teams","format":"knockout_only"}'),
(fi(4),fi(103),'{"capacity_unit":"players","format":"knockout_only"}'),
(fi(5),fi(104),'{"capacity_unit":"players","format":"knockout_only"}');
-- Simulated registration through the real assignment guard.
do $$ declare i int; label text; begin
 for i in 1..6 loop
  label:='Player'||i;
  insert into public.profiles values(fi(200+i),label);
  perform set_config('fixture.uid',fi(200+i)::text,false);
  perform set_config('fixture.role','player',false);
  insert into public.registrations(id,tournament_id,player_id,plato_id,status,registration_type)
   values(fi(10+i),fi(1),fi(200+i),label,'pending','individual');
  insert into public.registration_members values(fi(10+i),fi(1),label,true);
 end loop;
 for i in 1..4 loop
  label:='Team'||i;
  insert into public.profiles values(fi(300+i),label);
  perform set_config('fixture.uid',fi(300+i)::text,false);
  insert into public.registrations(id,tournament_id,player_id,plato_id,status,registration_type)
   values(fi(20+i),fi(2),fi(300+i),label,'pending','team');
  insert into public.registration_members values(fi(20+i),fi(2),label,true),(fi(20+i),fi(2),'Member'||i,false);
 end loop;
end $$;
select set_config('fixture.uid',fi(900)::text,false),set_config('fixture.role','owner',false);
update public.registrations set status='approved' where id in (fi(11),fi(12),fi(21),fi(22));
insert into private.fixture_suspensions values(fi(101),'Player3');
do $$ begin
 begin update public.tournaments set capacity=4 where id=fi(1);raise exception 'baseline admitted capacity change';
 exception when object_not_in_prerequisite_state then null;end;
end $$;
\ir ../ops/universal-tournament/p08/CM60-CAPACITY-AND-RESERVE-CANDIDATE.sql
do $$ begin
 if has_column_privilege('p08_ir_service','public.tournaments','capacity','UPDATE') or
   has_function_privilege('anon','private.p02_resize_capacity(uuid,integer,integer)','EXECUTE') or
   has_function_privilege('authenticated','private.p02_record_withdrawal(uuid,uuid)','EXECUTE') or
   has_function_privilege('p08_ir_service','private.p02_fill_capacity_reserves(uuid)','EXECUTE') then
  raise exception 'Unexpected broad privilege';
 end if;
end $$;
set role p08_ir_service;
select set_config('fixture.role','manager',false);
do $$ begin
 begin perform private.p02_resize_capacity(fi(1),2,4);raise exception 'manager resize';exception when insufficient_privilege then null;end;
 begin perform private.p02_record_withdrawal(fi(1),fi(11));raise exception 'manager withdrawal';exception when insufficient_privilege then null;end;
end $$;
select set_config('fixture.role','owner',false);
select private.p02_resize_capacity(fi(1),2,4);
select private.p02_resize_capacity(fi(2),2,3);
select private.p02_resize_capacity(fi(4),16,32);
do $$ begin
 begin perform private.p02_resize_capacity(fi(1),4,3);raise exception 'demotion accepted';exception when object_not_in_prerequisite_state then null;end;
 begin perform private.p02_resize_capacity(fi(1),2,5);raise exception 'stale edit accepted';exception when object_not_in_prerequisite_state then null;end;
 begin perform private.p02_resize_capacity(fi(3),16,32);raise exception 'legacy accepted';exception when object_not_in_prerequisite_state then null;end;
 begin perform private.p02_resize_capacity(fi(5),16,32);raise exception 'expired event accepted';exception when object_not_in_prerequisite_state then null;end;
 begin perform private.p02_record_withdrawal(fi(1),fi(21));raise exception 'cross event withdrawal';exception when object_not_in_prerequisite_state then null;end;
end $$;
reset role;
do $$ begin
 if (select capacity from public.tournaments where id=fi(1))<>4 or
 (select count(*) from public.registrations where tournament_id=fi(1) and not is_reserve and status in('pending','approved','registered'))<>4 or
 not exists(select from public.registrations where id=fi(13) and is_reserve and reserve_position=1) or
 (select count(*) from public.registrations where id in(fi(14),fi(15)) and not is_reserve and status='pending')<>2 or
 not exists(select from public.registrations where id=fi(16) and is_reserve) or
 not exists(select from public.registrations where id=fi(23) and not is_reserve and status='pending') then
 raise exception 'FIFO, eligible skip, pending review or team slot mismatch';end if;
end $$;
set role p08_ir_service;
select private.p02_record_withdrawal(fi(1),fi(11));
select private.p02_record_withdrawal(fi(1),fi(12));
select private.p02_resize_capacity(fi(1),4,3);
reset role;
do $$ begin
 if (select count(*) from public.registrations where id in (fi(11),fi(12)) and status='withdrawn')<>2 or
 not exists(select from public.registrations where id=fi(16) and not is_reserve and status='pending') or
 (select count(*) from public.registration_members where registration_id in(fi(11),fi(12)))<>2 or
 (select capacity from public.tournaments where id=fi(1))<>3 then raise exception 'withdrawal history or reduction mismatch';end if;
end $$;
update public.tournaments set registration_open=false where id=fi(1);
set role p08_ir_service;
do $$ begin
 begin perform private.p02_resize_capacity(fi(1),3,5);raise exception 'closed resize';exception when object_not_in_prerequisite_state then null;end;
end $$;
reset role;
update private.p02_registration_config set roster_locked_at=clock_timestamp() where tournament_id=fi(1);
set role p08_ir_service;
do $$ begin
 begin perform private.p02_record_withdrawal(fi(1),fi(14));raise exception 'locked withdrawal';exception when object_not_in_prerequisite_state then null;end;
end $$;
reset role;
\ir ../ops/universal-tournament/p08/CM60-CAPACITY-AND-RESERVE-ROLLBACK.sql
do $$ begin
 if to_regprocedure('private.p02_resize_capacity(uuid,integer,integer)') is not null or
 (select capacity from public.tournaments where id=fi(1))<>3 or
 (select count(*) from public.registrations where id in(fi(11),fi(12)) and status='withdrawn')<>2 then raise exception 'rollback modified data or retained RPC';end if;
 begin update public.tournaments set capacity=17 where id=fi(4);raise exception 'rollback guard failed';exception when object_not_in_prerequisite_state then null;end;
end $$;
select 'CM60_CAPACITY_RESERVE_PROTECTION_PASS' as result;
