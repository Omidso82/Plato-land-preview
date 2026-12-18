\set ON_ERROR_STOP on
-- Reuse CM26 synthetic P02 database; no real records.
alter table public.plato_land_league_series add column series_name text not null default 'Legacy',
 add column registration_status text not null default 'closed';
alter table public.registration_members add column id uuid default gen_random_uuid() primary key;
create table public.user_roles(user_id uuid,role text);
create table public.plato_land_league_series_events (series_id uuid, event_type text, actor_id uuid);
create table public.plato_land_suspension_records (
  id uuid primary key default gen_random_uuid(), plato_id text not null,
  plato_id_normalized text generated always as (btrim(plato_id)) stored,
  source_series_id uuid not null references public.plato_land_league_series(id), source_registration_table text, source_registration_key text,
  violation_type text, reason text, record_status text, created_by uuid,
  request_id uuid unique, created_at timestamptz default clock_timestamp()
);
create table public.plato_land_suspension_target_assignments (
  suspension_record_id uuid, target_series_id uuid, target_position smallint
);
create table public.plato_land_suspension_events (
  id uuid default gen_random_uuid(), suspension_record_id uuid, event_type text,
  reason text, actor_id uuid, occurred_at timestamptz default clock_timestamp()
);

create table public.plato_land_temp_players(id uuid primary key);
create table public.plato_land_temp_player_id_history(player_id uuid,plato_id_normalized text);
CREATE OR REPLACE FUNCTION private.plato_land_suspension_targets(source_id uuid)
 RETURNS uuid[]
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT ARRAY(
    SELECT s.id
    FROM public.plato_land_league_series origin
    JOIN public.plato_land_league_series s ON s.league_code = origin.league_code
    WHERE origin.id = source_id AND s.series_number > origin.series_number
      AND s.lifecycle_status <> 'cancelled'
      AND NOT EXISTS (
        SELECT 1 FROM public.plato_land_league_series_events e
        WHERE e.series_id = s.id AND e.event_type = 'official_cancellation'
      )
    ORDER BY s.series_number
    LIMIT 2
  );
$function$;

\ir ../supabase/migrations/20261215020000_suspension_official_series_sources.sql
revoke all on function public.plato_land_suspension_admin(text,uuid,uuid,uuid,text,boolean,uuid[],uuid,integer,integer) from public,anon;
grant execute on function public.plato_land_suspension_admin(text,uuid,uuid,uuid,text,boolean,uuid[],uuid,integer,integer) to authenticated;
\ir ../supabase/migrations/20261215030000_future_series_suspensions.sql
\ir ../ops/universal-tournament/p08/CM27-CENTRAL-SUSPENSION-CANDIDATE.sql
begin;
insert into public.user_roles values(fi(90),'owner'),(fi(91),'manager');
insert into private.p02_league_game(league_code,game_code,game_label) values('official_cm27_fixture','cm27_fixture','Synthetic game');
insert into private.p02_external_series(id,league_code,series_number,series_name,lifecycle_status) values
 (fi(27001),'official_cm27_fixture',1,'Source 1','started'),
 (fi(27002),'official_mench',2,'Mench 2','planned'),
 (fi(27003),'official_cm27_fixture',4,'Source 4','planned'),
 (fi(27004),'official_football',2,'Football 2','planned'),
 (fi(27005),'official_cm27_fixture',5,'Unlinked started','started');
insert into public.tournaments(id,game_type,status,registration_open,capacity,platform_settings) values
 (fi(27101),'cm27_fixture','ongoing',false,8,'{}');
insert into public.registrations(id,tournament_id,player_id,plato_id,status,registration_type,is_reserve)
 values(fi(27201),fi(27101),fi(27301),'Captain','approved','team',false),
 (fi(27202),fi(27101),fi(27302),'Reserve','pending','individual',true);
insert into public.registration_members(id,registration_id,tournament_id,plato_id,is_captain)
 values(fi(27401),fi(27201),fi(27101),'Captain',true),(fi(27402),fi(27201),fi(27101),'ExactMate',false);
select set_config('fixture.uid',fi(90)::text,true),set_config('fixture.role','owner',true);
select public.p02_link_legacy_tournament(fi(27101),fi(27001));
insert into public.plato_land_league_series(id,league_code,series_number,lifecycle_status,series_name)
 values(fi(27501),'official_backgammon',3,'completed','Legacy 3'),(fi(27502),'official_backgammon',4,'planned','Legacy 4'),
 (fi(27503),'official_backgammon',5,'planned','Legacy 5');
insert into public.plato_land_suspension_records(id,plato_id,source_series_id,record_status,created_by,reason)
 values(fi(27504),'LegacyPlayer',fi(27501),'active',fi(90),'Legacy case');
-- Legacy issued-target history must be populated as on the real legacy path.
insert into public.plato_land_suspension_target_assignments values(fi(27504),fi(27502),1),(fi(27504),fi(27503),2);
insert into public.plato_land_temp_players values(fi(27601)),(fi(27602));
insert into public.plato_land_temp_player_id_history values(fi(27601),'ExactMate'),(fi(27602),'LegacyPlayer');
select set_config('fixture.uid',fi(91)::text,true),set_config('fixture.role','manager',true);
do $test$ begin
 begin
  perform public.plato_land_suspension_admin('sources');
  raise exception 'nonowner accessed source';
 exception when insufficient_privilege then null; end;
end $test$;
select set_config('fixture.uid',fi(90)::text,true),set_config('fixture.role','owner',true);
do $test$
declare p jsonb; issued jsonb; history jsonb; targets uuid[]; cid uuid;
begin
 if not exists(select from jsonb_array_elements(public.plato_land_suspension_admin('sources')) v where v->>'id'=fi(27001)::text)
   or exists(select from jsonb_array_elements(public.plato_land_suspension_admin('sources')) v where v->>'id'=fi(27005)::text)
   then raise exception 'source boundaries'; end if;
 if jsonb_array_length(public.plato_land_suspension_admin('players',source_id=>fi(27001)))<>2
   then raise exception 'roster boundary'; end if;
 p:=public.plato_land_suspension_admin('preview',source_id=>fi(27001),registration_id=>fi(27402));
 if p->>'status' is distinct from 'ready' or p->>'plato_id' is distinct from 'ExactMate'
   or p#>>'{targets,0,number}' is distinct from '2' or p#>>'{targets,1,number}' is distinct from '3'
   or p#>>'{targets,0,name}' is distinct from 'هنوز تعریف نشده' then raise exception 'incorrect preview: %',p; end if;
 select array_agg((v->>'id')::uuid order by pos) into targets from jsonb_array_elements(p->'targets') with ordinality q(v,pos);
 if public.plato_land_suspension_admin('create',fi(27001),fi(27402),decision_reason=>'Synthetic reason',confirmed=>true,
   expected_targets=>array[fi(99)],operation_id=>fi(27701))->>'status' is distinct from 'targets_changed'
   then raise exception 'stale confirmation accepted'; end if;
 issued:=public.plato_land_suspension_admin('create',fi(27001),fi(27402),decision_reason=>'Synthetic reason',
    confirmed=>true,expected_targets=>targets,operation_id=>fi(27701));
 cid:=(issued->>'id')::uuid;
 if issued->>'status' is distinct from 'active' or cid is null then raise exception 'not issued'; end if;
 if public.plato_land_suspension_admin('create',fi(27001),fi(27402),decision_reason=>'Synthetic reason',
    confirmed=>true,expected_targets=>targets,operation_id=>fi(27701))->>'id' is distinct from cid::text
    then raise exception 'idempotence failed'; end if;
 if (select count(*) from public.plato_land_suspension_records where external_source_series_id=fi(27001))<>1
   or not exists(select from public.plato_land_suspension_records where id=cid and source_series_id is null
       and target_league_code='official_cm27_fixture' and target_numbers=array[2,3])
   then raise exception 'ledger mismatch'; end if;
 insert into private.p02_external_series(id,league_code,series_number,series_name,lifecycle_status) values
   (fi(27006),'official_cm27_fixture',2,'Source 2','planned'),(fi(27007),'official_cm27_fixture',3,'Source 3','planned');
 if private.p02_external_suspension_status(fi(27006),'ExactMate') is distinct from 'suspended'
   or private.p02_external_suspension_status(fi(27007),'ExactMate') is distinct from 'suspended'
   or private.p02_external_suspension_status(fi(27003),'ExactMate') is distinct from 'eligible'
   or private.p02_external_suspension_status(fi(27002),'ExactMate') is distinct from 'eligible'
   or private.p02_external_suspension_status(fi(27004),'ExactMate') is distinct from 'eligible'
   or private.p02_external_suspension_status(fi(27006),'Captain') is distinct from 'eligible'
   or private.p02_external_suspension_status(fi(27006),'exactmate') is distinct from 'eligible'
   or private.plato_land_check_suspension(fi(27502),'ExactMate')->>'status' is distinct from 'eligible'
   or private.plato_land_check_suspension(fi(27502),'LegacyPlayer')->>'status' is distinct from 'suspended'
   then raise exception 'eligibility or isolation mismatch'; end if;
 history:=public.plato_land_temp_player_suspension_history(fi(27601));
 if history#>>'{0,source_name}' is distinct from 'Synthetic game — Source 1'
   or history#>>'{0,issued_targets,0}' is distinct from 'Synthetic game — Source 2'
   then raise exception 'external history: %',history; end if;
 history:=public.plato_land_temp_player_suspension_history(fi(27602));
 if history#>>'{0,issued_targets,0}' is distinct from 'Legacy 4' then raise exception 'legacy history changed'; end if;
 if not exists(select from jsonb_array_elements(public.plato_land_suspension_admin('cases')) v
   where v->>'id'=cid::text and v#>>'{current_target_names,0}'='Synthetic game — Source 2') then
   raise exception 'central history missing'; end if;
 perform public.plato_land_suspension_admin('lift',case_id=>cid,decision_reason=>'Synthetic lift');
 if private.p02_external_suspension_status(fi(27006),'ExactMate') is distinct from 'eligible'
   then raise exception 'lift did not restore eligibility'; end if;
 if has_function_privilege('authenticated','private.p02_external_suspension_admin(text,uuid,uuid,text,boolean,uuid[],uuid)','EXECUTE')
    or has_function_privilege('authenticated','private.p02_external_suspension_status(uuid,text)','EXECUTE') then
    raise exception 'private helper exposed'; end if;
end $test$;
rollback;
select 'P08_CM27_CENTRAL_LEDGER_PASS' as result;
