\set ON_ERROR_STOP on
begin;
create role anon;
create role authenticated;
create schema auth;
create schema private;
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('fixture.uid', true), '')::uuid
$$;
create table public.user_roles (user_id uuid, role text);
create table public.plato_land_league_series (
  id uuid primary key, league_code text not null, series_number integer not null,
  series_name text not null, lifecycle_status text not null, registration_status text not null default 'closed',
  registration_source_table text, registration_source_key text,
  unique (league_code, series_number)
);
create table public.plato_land_league_series_events (series_id uuid, event_type text, actor_id uuid);
create table public.plato_land_suspension_records (
  id uuid primary key default gen_random_uuid(), plato_id text not null,
  plato_id_normalized text generated always as (btrim(plato_id)) stored,
  source_series_id uuid, source_registration_table text, source_registration_key text,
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
create table public.plato_land_series3_registration_requests (id uuid primary key, plato_id text);
create table public.plato_land_series4_registration_requests (id uuid primary key, plato_id text);
create table public.plato_land_series7_registration_requests (id uuid primary key, plato_id text);
create function public.fixture_id(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid
$$;
insert into public.user_roles values (fixture_id(90),'owner'),(fixture_id(91),'manager');
insert into public.plato_land_league_series
  (id,league_code,series_number,series_name,lifecycle_status,registration_source_table,registration_source_key)
values
  (fixture_id(3),'official_backgammon',3,'Series 3','archived','public.plato_land_series3_registration_requests','id'),
  (fixture_id(4),'official_backgammon',4,'Series 4','started','public.plato_land_series4_registration_requests','id'),
  (fixture_id(5),'official_backgammon',5,'Series 5','planned',null,null),
  (fixture_id(6),'official_backgammon',6,'Series 6','planned','public.plato_land_series4_registration_requests','id'),
  (fixture_id(7),'official_backgammon',7,'Series 7','planned','public.plato_land_series7_registration_requests','id'),
  (fixture_id(8),'official_backgammon',8,'Series 8','cancelled',null,null),
  (fixture_id(14),'other_league',4,'Other League','started','public.plato_land_series4_registration_requests','id');
insert into public.plato_land_series3_registration_requests values (fixture_id(31),'SyntheticThree');
insert into public.plato_land_series4_registration_requests values (fixture_id(41),'SyntheticFour');
insert into public.plato_land_series7_registration_requests values (fixture_id(71),'SyntheticSeven');

-- Existing calculation and registration checks, captured from the active definitions.
CREATE OR REPLACE FUNCTION private.plato_land_check_suspension(destination_id uuid, submitted_plato_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE
  affected_series jsonb;
BEGIN
  IF nullif(btrim(submitted_plato_id), '') IS NULL THEN
    RETURN jsonb_build_object('status', 'invalid_plato_id');
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.plato_land_league_series s
    WHERE s.id = destination_id AND s.series_number >= 3
      AND s.lifecycle_status <> 'cancelled'
      AND NOT EXISTS (
        SELECT 1 FROM public.plato_land_league_series_events e
        WHERE e.series_id = s.id AND e.event_type = 'official_cancellation'
      )
  ) THEN
    RETURN jsonb_build_object('status', 'destination_unavailable');
  END IF;

  SELECT jsonb_agg(jsonb_build_object('number', s.series_number, 'name', s.series_name)
                   ORDER BY s.series_number)
  INTO affected_series
  FROM public.plato_land_league_series s
  WHERE s.id IN (
    SELECT unnest(targets.ids)
    FROM public.plato_land_suspension_records r
    CROSS JOIN LATERAL (
      SELECT private.plato_land_suspension_targets(r.source_series_id) AS ids
    ) targets
    WHERE r.record_status = 'active'
      AND r.plato_id_normalized COLLATE pg_catalog."C" = btrim(submitted_plato_id) COLLATE pg_catalog."C"
      AND destination_id = ANY(targets.ids)
  );

  IF affected_series IS NULL THEN
    RETURN jsonb_build_object('status', 'eligible');
  END IF;
  RETURN jsonb_build_object(
    'status', 'suspended',
    'reason', 'انصراف غیرمجاز پس از شروع رسمی مسابقات',
    'series', affected_series
  );
END;
$function$;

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
revoke all on function public.plato_land_suspension_admin(text,uuid,uuid,uuid,text,boolean,uuid[],uuid,integer,integer) from public, anon;
grant execute on function public.plato_land_suspension_admin(text,uuid,uuid,uuid,text,boolean,uuid[],uuid,integer,integer) to authenticated;
set local role authenticated;
select set_config('fixture.uid',fixture_id(91)::text,true);
do $$
begin
  perform public.plato_land_suspension_admin('sources');
  raise exception 'Manager was allowed to read sources';
exception when insufficient_privilege then null;
end;
$$;
select set_config('fixture.uid',fixture_id(90)::text,true);
do $$
declare sources jsonb; preview jsonb; issued jsonb; cases jsonb;
begin
  sources := public.plato_land_suspension_admin('sources');
  if (select array_agg((s->>'number')::int order by (s->>'number')::int) from jsonb_array_elements(sources) s)
        is distinct from array[3,4,5,6,7]
     or sources->1->>'roster_available' is distinct from 'true'
     or sources->2->>'roster_available' is distinct from 'false'
     or sources->3->>'roster_available' is distinct from 'false'
     or sources->4->>'roster_available' is distinct from 'true' then
    raise exception 'Incorrect official source visibility or roster availability';
  end if;
  if public.plato_land_suspension_admin('players',fixture_id(3))->0->>'plato_id' is distinct from 'SyntheticThree'
     or public.plato_land_suspension_admin('players',fixture_id(4))->0->>'plato_id' is distinct from 'SyntheticFour'
     or public.plato_land_suspension_admin('players',fixture_id(7))->0->>'plato_id' is distinct from 'SyntheticSeven' then
    raise exception 'Roster escaped the selected series';
  end if;
  begin
    perform public.plato_land_suspension_admin('preview',fixture_id(4),fixture_id(31));
    raise exception 'Expected cross-series rejection';
  exception when raise_exception then
    if sqlerrm <> 'registration_not_found' then raise; end if;
  end;
  begin
    perform public.plato_land_suspension_admin('players',fixture_id(6));
    raise exception 'Expected bad mapping rejection';
  exception when raise_exception then
    if sqlerrm <> 'source_mapping_unavailable' then raise; end if;
  end;
  if public.plato_land_suspension_admin('preview',fixture_id(7),fixture_id(71))->>'status'
      is distinct from 'official_start_unverified' then
    raise exception 'Future series bypassed official start';
  end if;
  preview := public.plato_land_suspension_admin('preview',fixture_id(4),fixture_id(41));
  if preview->>'status' is distinct from 'ready'
     or preview#>>'{targets,0,number}' is distinct from '5'
     or preview#>>'{targets,1,number}' is distinct from '6' then
    raise exception 'Series 4 must target 5 and 6';
  end if;
  if public.plato_land_suspension_admin('create',fixture_id(4),fixture_id(41),
       decision_reason=>'Synthetic reason',confirmed=>true,
       expected_targets=>array[fixture_id(5),fixture_id(7)],operation_id=>fixture_id(80))->>'status'
       is distinct from 'targets_changed' then
    raise exception 'Changed target confirmation was accepted';
  end if;
  issued := public.plato_land_suspension_admin('create',fixture_id(4),fixture_id(41),
     decision_reason=>'Synthetic reason',confirmed=>true,
     expected_targets=>array[fixture_id(5),fixture_id(6)],operation_id=>fixture_id(81));
  if issued->>'status' is distinct from 'active' then raise exception 'Issue failed'; end if;
  if public.plato_land_suspension_admin('create',fixture_id(4),fixture_id(41),
     decision_reason=>'Synthetic reason',confirmed=>true,
     expected_targets=>array[fixture_id(5),fixture_id(6)],operation_id=>fixture_id(81))->>'id'
     is distinct from issued->>'id' then raise exception 'Retry created another case'; end if;
  cases := public.plato_land_suspension_admin('cases');
  if jsonb_array_length(cases) <> 1
     or cases->0->>'reason' is distinct from 'Synthetic reason'
     or cases#>>'{0,issued_target_names,1}' is distinct from 'Series 6' then
    raise exception 'Case history or issued targets missing';
  end if;
end;
$$;
reset role;
do $$
begin
  if private.plato_land_check_suspension(fixture_id(5),'SyntheticFour')->>'status' is distinct from 'suspended'
     or private.plato_land_check_suspension(fixture_id(6),'SyntheticFour')->>'status' is distinct from 'suspended'
     or private.plato_land_check_suspension(fixture_id(7),'SyntheticFour')->>'status' is distinct from 'eligible'
     or private.plato_land_check_suspension(fixture_id(5),'SyntheticThree')->>'status' is distinct from 'eligible' then
    raise exception 'Registration eligibility or series isolation changed';
  end if;
end;
$$;
insert into public.plato_land_league_series_events values(fixture_id(6),'official_cancellation',fixture_id(90));
do $$
declare cases jsonb; case_id uuid;
begin
  cases := public.plato_land_suspension_admin('cases');
  case_id := (cases->0->>'id')::uuid;
  if cases#>>'{0,issued_target_names,1}' is distinct from 'Series 6'
     or cases#>>'{0,current_target_names,1}' is distinct from 'Series 7'
     or private.plato_land_check_suspension(fixture_id(7),'SyntheticFour')->>'status' is distinct from 'suspended' then
    raise exception 'Official cancellation did not recalculate current targets while retaining history';
  end if;
  perform public.plato_land_suspension_admin('lift',case_id=>case_id,decision_reason=>'Synthetic lift');
  if private.plato_land_check_suspension(fixture_id(5),'SyntheticFour')->>'status' is distinct from 'eligible' then
    raise exception 'Lift did not restore eligibility';
  end if;
  cases := public.plato_land_suspension_admin('cases');
  if cases->0->>'record_status' is distinct from 'lifted'
     or cases#>>'{0,events,0,reason}' is distinct from 'Synthetic lift'
     or cases#>>'{0,issued_target_names,1}' is distinct from 'Series 6' then
    raise exception 'Lift history missing';
  end if;
end;
$$;
rollback;
