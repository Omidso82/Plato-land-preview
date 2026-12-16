\set ON_ERROR_STOP on
\i tests/general-knockout-db-bootstrap.sql

-- The R19 fixture models a results manager who may enter the manager UI but may not reset.
create or replace function private.can_manage_tournament_section(p_tournament_id uuid,p_permission_key text)
returns boolean language sql stable security definer set search_path=''
as $
  select auth.uid() is not null and p_permission_key='results' and exists (
    select 1 from public.user_roles r where r.user_id=auth.uid()
      and r.role in ('owner','مالک کل','results_manager')
  )
$;

-- Match the current Production columns used by the narrowly scoped reset guard.
alter table public.tournaments add column if not exists description text;
alter table public.tournaments add column if not exists rules text;
alter table public.tournaments add column if not exists capacity integer;
alter table public.tournaments add column if not exists prize_details jsonb;
alter table public.tournaments add column if not exists completed_at timestamptz;

create table public.matches (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  tournament_id uuid not null references public.tournaments(id)
);
create table public.tournament_settings (
  tournament_id uuid primary key references public.tournaments(id),
  settings jsonb not null default '{}'::jsonb,
  visibility jsonb not null default '{}'::jsonb,
  updated_by uuid,
  updated_at timestamptz default pg_catalog.now()
);
create table public.competition_snapshots (
  tournament_id uuid primary key references public.tournaments(id),
  snapshot jsonb not null default '{}'::jsonb,
  version integer not null default 1,
  updated_by uuid,
  updated_at timestamptz default pg_catalog.now()
);

\i supabase/migrations/20261211210000_general_tournament_knockout.sql
\i supabase/migrations/20261214010000_mench_knockout_public_recovery.sql
\i supabase/migrations/20261214020000_mench_knockout_safe_reset.sql
\i supabase/migrations/20261216010000_mench_test_draw_recovery.sql

DO $$
DECLARE
  v_owner uuid := '91000000-0000-4000-8000-000000000022';
  v_manager uuid := '91000000-0000-4000-8000-000000000023';
  v_target uuid := 'd0c00d7d-c544-42d7-9bc6-a49163f3d430';
  v_other uuid := '91000000-0000-4000-8000-000000000024';
  v_first_registration uuid;
  v_draw jsonb;
  v_item record;
  v_match_keys text[];
  i integer;
BEGIN
  insert into auth.users(id) values(v_owner),(v_manager);
  insert into public.user_roles(user_id,role) values(v_owner,'owner'),(v_manager,'results_manager');
  insert into public.tournaments(id,title,description,rules,capacity,prize_details,status,registration_open,
    registration_starts_at,registration_ends_at,starts_at,series_name,game_type,platform_settings)
  values
    (v_target,'R19 synthetic target','Synthetic only','R19 synthetic rules',24,'{}','published',false,
      null,null,pg_catalog.now()+interval '1 day','QA','منچ','{"publicBracket":true}'),
    (v_other,'R19 synthetic other tournament','Other synthetic','Other rules',2,'{}','published',false,
      null,null,pg_catalog.now()+interval '2 days','QA','Chess','{"publicBracket":true}');
  insert into public.tournament_settings(tournament_id,settings,visibility,updated_by)
  values(v_target,'{"synthetic":"keep"}','{"bracket":true}',v_owner),(v_other,'{"other":"keep"}','{}',v_owner);
  insert into public.competition_snapshots(tournament_id,snapshot,version,updated_by)
  values(v_target,'{"groups":{"A":[]}}',3,v_owner),(v_other,'{"other":"keep"}',1,v_owner);

  insert into public.registrations(tournament_id,status,is_reserve,registration_type,display_name,plato_id,player_id)
  select v_target,'approved',false,'individual','R19 Test Player '||n,'R19TEST'||n,
    ('91000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
  from generate_series(1,24) n;
  insert into public.registrations(tournament_id,status,is_reserve,registration_type,display_name,plato_id,player_id)
  select v_other,'approved',false,'individual','Other Test Player '||n,'OTHERTEST'||n,
    ('92000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
  from generate_series(1,2) n;
  select r.id into v_first_registration from public.registrations r
  where r.tournament_id=v_target order by r.id limit 1;

  perform pg_catalog.set_config('request.jwt.claim.sub',v_owner::text,true);
  perform public.tournament_knockout_create_draw(v_target);
  perform public.tournament_knockout_create_draw(v_other);

  select d.draw into v_draw from public.tournament_knockout_draws d where d.tournament_id=v_target;
  for v_item in
    select value,ordinality from pg_catalog.jsonb_array_elements(v_draw->'matches') with ordinality
  loop
    v_draw := pg_catalog.jsonb_set(v_draw,array['matches',(v_item.ordinality-1)::text],
      v_item.value || pg_catalog.jsonb_build_object(
        'score_one',2,'score_two',0,'winner_registration_id',v_first_registration::text
      ),false);
  end loop;
  update public.tournament_knockout_draws d
  set draw=v_draw,revision=26
  where d.tournament_id=v_target;

  select pg_catalog.array_agg(value->>'key' order by ordinality) into v_match_keys
  from public.tournament_knockout_draws d,
       pg_catalog.jsonb_array_elements(d.draw->'matches') with ordinality
  where d.tournament_id=v_target;
  for i in 1..24 loop
    insert into public.tournament_knockout_result_history(
      tournament_id,match_key,previous_result,new_result,reason,recorded_by
    ) values(
      v_target,v_match_keys[i],null,'{"score_one":2,"score_two":0}',
      'Synthetic R19 result',v_owner
    );
  end loop;
  insert into public.tournament_knockout_result_history(
    tournament_id,match_key,previous_result,new_result,reason,recorded_by
  ) values(v_target,v_match_keys[1],'{"score_one":1,"score_two":0}',
    '{"score_one":2,"score_two":0}','Synthetic R19 correction',v_owner);

  if (select count(*) from public.registrations r where r.tournament_id=v_target)<>24
     or (select count(*) from public.tournament_knockout_result_history h where h.tournament_id=v_target)<>25
     or (select revision from public.tournament_knockout_draws d where d.tournament_id=v_target)<>26 then
    raise exception 'R19 synthetic fixture is incomplete';
  end if;
END;
$$;
