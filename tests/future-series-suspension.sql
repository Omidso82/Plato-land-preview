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
\ir ../supabase/migrations/20261215030000_future_series_suspensions.sql
CREATE OR REPLACE FUNCTION private.plato_land_registration_gate(destination_id uuid, submitted_plato_id text)
RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  PERFORM 1 FROM public.plato_land_league_series s WHERE s.id=destination_id
    AND s.lifecycle_status='planned' AND s.registration_status='open' FOR SHARE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','registration_closed'); END IF;
  RETURN private.plato_land_check_suspension(destination_id,submitted_plato_id);
END $$;
-- Synthetic fixtures only, inside a rolled-back transaction.
delete from public.plato_land_league_series where id=fixture_id(6);
set local role authenticated;
select set_config('fixture.uid',fixture_id(91)::text,true);
do $$ begin
  begin
    perform public.plato_land_suspension_admin('sources');
    raise exception 'non-owner allowed';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('fixture.uid',fixture_id(90)::text,true);
do $$
declare p jsonb; issued jsonb; tokens uuid[];
begin
  p:=public.plato_land_suspension_admin('preview',fixture_id(4),fixture_id(41));
  if p->>'status' <> 'ready' or p#>>'{targets,0,number}' <> '5'
    or p#>>'{targets,1,number}' <> '6' or p#>>'{targets,1,name}' <> 'هنوز تعریف نشده' then
    raise exception 'Missing future target preview: %',p; end if;
  select array_agg((v->>'id')::uuid order by pos) into tokens
    from jsonb_array_elements(p->'targets') with ordinality t(v,pos);
  issued:=public.plato_land_suspension_admin('create',fixture_id(4),fixture_id(41),
    decision_reason=>'Synthetic reason',confirmed=>true,expected_targets=>tokens,operation_id=>fixture_id(81));
  if issued->>'status' <> 'active' then raise exception 'issue failed'; end if;
  if public.plato_land_suspension_admin('create',fixture_id(4),fixture_id(41),
    decision_reason=>'Synthetic reason',confirmed=>true,expected_targets=>tokens,operation_id=>fixture_id(81))->>'id'
    is distinct from issued->>'id' then raise exception 'retry failed'; end if;
end $$;
reset role;
do $$ begin
  if private.plato_land_check_suspension(fixture_id(5),'SyntheticFour')->>'status' <> 'suspended'
    or private.plato_land_check_suspension(fixture_id(7),'SyntheticFour')->>'status' <> 'eligible'
    or private.plato_land_check_suspension(fixture_id(14),'SyntheticFour')->>'status' <> 'eligible' then
    raise exception 'eligibility or league isolation failed'; end if;
end $$;
insert into public.plato_land_league_series(id,league_code,series_number,series_name,lifecycle_status)
 values(fixture_id(6),'official_backgammon',6,'Series 6','planned');
do $$ declare cid uuid; begin
  if private.plato_land_registration_gate(fixture_id(6),'SyntheticFour')->>'status' <> 'registration_closed' then
    raise exception 'closed gate failed'; end if;
  if private.plato_land_check_suspension(fixture_id(6),'SyntheticFour')->>'status' <> 'suspended' then
    raise exception 'future series not blocked'; end if;
  update public.plato_land_league_series set registration_status='open' where id=fixture_id(6);
  if private.plato_land_registration_gate(fixture_id(6),'SyntheticFour')->>'status' <> 'suspended'
    or private.plato_land_registration_gate(fixture_id(6),'OtherSynthetic')->>'status' <> 'eligible' then
    raise exception 'Open future registration gate failed'; end if;
  select id into cid from public.plato_land_suspension_records;
  perform public.plato_land_suspension_admin('lift',case_id=>cid,decision_reason=>'Synthetic lift');
  if private.plato_land_check_suspension(fixture_id(6),'SyntheticFour')->>'status' <> 'eligible' then
    raise exception 'lift failed'; end if;
end $$;

-- A pre-existing legacy case keeps its original calculation and history.
create table public.plato_land_temp_players (id uuid primary key);
create table public.plato_land_temp_player_id_history (player_id uuid, plato_id_normalized text);
insert into public.plato_land_temp_players values (fixture_id(100));
insert into public.plato_land_temp_player_id_history values (fixture_id(100),'LegacySynthetic');
insert into public.plato_land_suspension_records
  (id,plato_id,source_series_id,record_status,created_by,reason)
  values (fixture_id(101),'LegacySynthetic',fixture_id(3),'active',fixture_id(90),'Legacy fixture');
insert into public.plato_land_suspension_target_assignments
  values (fixture_id(101),fixture_id(4),1),(fixture_id(101),fixture_id(5),2);
select set_config('fixture.uid',fixture_id(90)::text,true);
do $$ declare h jsonb; begin
  if private.plato_land_check_suspension(fixture_id(4),'LegacySynthetic')->>'status' <> 'suspended'
    or private.plato_land_check_suspension(fixture_id(6),'LegacySynthetic')->>'status' <> 'eligible' then
    raise exception 'Legacy eligibility changed'; end if;
  h:=public.plato_land_temp_player_suspension_history(fixture_id(100));
  if h#>>'{0,issued_targets,0}' <> 'Series 4' or h#>>'{0,issued_targets,1}' <> 'Series 5' then
    raise exception 'Legacy history changed'; end if;
end $$;

insert into public.plato_land_temp_players values (fixture_id(102));
insert into public.plato_land_temp_player_id_history values (fixture_id(102),'SyntheticFour');
do $$ declare h jsonb; begin
  h:=public.plato_land_temp_player_suspension_history(fixture_id(102));
  if h#>>'{0,status}' is distinct from 'lifted'
    or h#>>'{0,issued_targets,0}' is distinct from 'Series 5'
    or h#>>'{0,issued_targets,1}' is distinct from 'Series 6' then
    raise exception 'Numbered case history changed'; end if;
end $$;
rollback;
