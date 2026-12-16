-- R19: recover only the explicitly identified synthetic 24-player Mench draw.
-- The live registration roster, tournament settings, accounts and other events are never mutated.
begin;

alter table private.tournament_knockout_draw_reset_audit
  drop constraint if exists tournament_knockout_draw_reset_audit_action_check;
alter table private.tournament_knockout_draw_reset_audit
  add constraint tournament_knockout_draw_reset_audit_action_check
  check (action in (
    'RESET_DRAW_AND_REOPEN_REGISTRATION',
    'R19_TEST_DRAW_ARCHIVED_RESET',
    'R19_TEST_DRAW_ARCHIVED_RESTORED'
  ));

create table private.tournament_knockout_test_reset_archive (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  tournament_id uuid not null unique
    references public.tournaments(id) on delete restrict
    check (tournament_id = 'd0c00d7d-c544-42d7-9bc6-a49163f3d430'::uuid),
  archived_at timestamptz not null default pg_catalog.clock_timestamp(),
  archived_by uuid not null references auth.users(id) on delete restrict,
  draw_row jsonb not null check (pg_catalog.jsonb_typeof(draw_row) = 'object'),
  result_history_rows jsonb not null check (pg_catalog.jsonb_typeof(result_history_rows) = 'array'),
  tournament_result_rows jsonb not null check (pg_catalog.jsonb_typeof(tournament_result_rows) = 'array'),
  match_rows jsonb not null check (pg_catalog.jsonb_typeof(match_rows) = 'array'),
  roster_fingerprint text not null,
  tournament_fingerprint text not null,
  tournament_state jsonb not null check (pg_catalog.jsonb_typeof(tournament_state) = 'object'),
  restored_at timestamptz,
  restored_by uuid references auth.users(id) on delete restrict
);
alter table private.tournament_knockout_test_reset_archive enable row level security;
revoke all on private.tournament_knockout_test_reset_archive from public, anon, authenticated, service_role;

create or replace function private.mench_test_reset_fingerprints(p_tournament_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_roster text;
  v_tournament text;
  v_settings text;
  v_snapshots text;
begin
  select pg_catalog.md5(coalesce(
    pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id',r.id,'player_id',r.player_id,'status',r.status,'is_reserve',r.is_reserve,
      'registration_type',r.registration_type,'display_name',r.display_name,'plato_id',r.plato_id
    ) order by r.id)::text,'[]'))
  into v_roster
  from public.registrations r where r.tournament_id=p_tournament_id;

  select pg_catalog.md5(pg_catalog.jsonb_build_object(
    'title',t.title,'game_type',t.game_type,'series_name',t.series_name,
    'description',t.description,'rules',t.rules,'status',t.status,
    'registration_open',t.registration_open,'capacity',t.capacity,
    'prize_details',t.prize_details,'registration_starts_at',t.registration_starts_at,
    'registration_ends_at',t.registration_ends_at,'starts_at',t.starts_at,
    'platform_settings',t.platform_settings
  )::text)
  into v_tournament
  from public.tournaments t where t.id=p_tournament_id;

  select pg_catalog.md5(coalesce(
    pg_catalog.jsonb_agg(pg_catalog.to_jsonb(s) order by s.tournament_id)::text,'[]'))
  into v_settings
  from public.tournament_settings s where s.tournament_id=p_tournament_id;

  select pg_catalog.md5(coalesce(
    pg_catalog.jsonb_agg(pg_catalog.to_jsonb(c) order by c.tournament_id)::text,'[]'))
  into v_snapshots
  from public.competition_snapshots c where c.tournament_id=p_tournament_id;

  return pg_catalog.jsonb_build_object(
    'roster',v_roster,'tournament',v_tournament,'settings',v_settings,'snapshots',v_snapshots
  );
end;
$function$;
revoke all on function private.mench_test_reset_fingerprints(uuid) from public, anon, authenticated, service_role;

create or replace function private.mench_test_draw_reset_allowed(p_tournament_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_t public.tournaments%rowtype;
  v_d public.tournament_knockout_draws%rowtype;
begin
  if p_tournament_id is distinct from 'd0c00d7d-c544-42d7-9bc6-a49163f3d430'::uuid
     or auth.uid() is null
     or not exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role='owner') then
    return false;
  end if;

  select * into v_t from public.tournaments t where t.id=p_tournament_id;
  if not found or v_t.game_type <> 'منچ' or v_t.status <> 'published'
     or v_t.registration_open is distinct from false
     or v_t.starts_at is null or v_t.starts_at <= pg_catalog.clock_timestamp()
     or v_t.completed_at is not null then
    return false;
  end if;

  select * into v_d from public.tournament_knockout_draws d
  where d.tournament_id=p_tournament_id;
  if not found or v_d.revision <> 26 or v_d.locked_at is null
     or v_d.draw->>'entrant_count' <> '24'
     or pg_catalog.jsonb_array_length(coalesce(v_d.draw->'matches','[]'::jsonb)) <> 24 then
    return false;
  end if;

  if (select count(*) from public.registrations r where r.tournament_id=p_tournament_id) <> 24
     or exists(
       select 1 from public.registrations r where r.tournament_id=p_tournament_id
         and (r.status <> 'approved' or coalesce(r.is_reserve,false)
           or r.registration_type <> 'individual' or nullif(pg_catalog.btrim(r.plato_id),'') is null)
     ) then
    return false;
  end if;

  if exists(
    select 1
    from pg_catalog.jsonb_array_elements(coalesce(v_d.draw->'matches','[]'::jsonb)) item(value)
    where item.value->'score_one' is null or item.value->'score_one' = 'null'::jsonb
       or item.value->'score_two' is null or item.value->'score_two' = 'null'::jsonb
       or nullif(item.value->>'winner_registration_id','') is null
       or not exists(
         select 1 from public.registrations r
         where r.tournament_id=p_tournament_id
           and r.id=(item.value->>'winner_registration_id')::uuid
       )
  ) then
    return false;
  end if;

  if (select count(*) from public.tournament_knockout_result_history h where h.tournament_id=p_tournament_id) <> 25
     or exists(
       select 1 from public.tournament_knockout_result_history h
       where h.tournament_id=p_tournament_id
         and not exists(
           select 1 from pg_catalog.jsonb_array_elements(coalesce(v_d.draw->'matches','[]'::jsonb)) item(value)
           where item.value->>'key'=h.match_key
         )
     )
     or exists(select 1 from public.tournament_results r where r.tournament_id=p_tournament_id)
     or exists(select 1 from public.matches m where m.tournament_id=p_tournament_id)
     or exists(select 1 from private.tournament_knockout_test_reset_archive a where a.tournament_id=p_tournament_id) then
    return false;
  end if;

  return true;
end;
$function$;
revoke all on function private.mench_test_draw_reset_allowed(uuid) from public, anon, authenticated, service_role;

create or replace function private.mench_test_draw_restore_allowed(p_tournament_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_t public.tournaments%rowtype;
  v_a private.tournament_knockout_test_reset_archive%rowtype;
  v_fingerprints jsonb;
begin
  if p_tournament_id is distinct from 'd0c00d7d-c544-42d7-9bc6-a49163f3d430'::uuid
     or auth.uid() is null
     or not exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role='owner') then
    return false;
  end if;

  select * into v_t from public.tournaments t where t.id=p_tournament_id;
  select * into v_a from private.tournament_knockout_test_reset_archive a where a.tournament_id=p_tournament_id;
  if not found or v_a.restored_at is not null then
    return false;
  end if;
  if v_t.id is null or v_t.status <> 'published' or v_t.starts_at is null
     or v_t.starts_at <= pg_catalog.clock_timestamp()
     or v_t.completed_at is not null
     or v_t.status is distinct from v_a.tournament_state->>'status'
     or v_t.registration_open is distinct from (v_a.tournament_state->>'registration_open')::boolean
     or v_t.registration_starts_at is distinct from (v_a.tournament_state->>'registration_starts_at')::timestamptz
     or v_t.registration_ends_at is distinct from (v_a.tournament_state->>'registration_ends_at')::timestamptz
     or v_t.starts_at is distinct from (v_a.tournament_state->>'starts_at')::timestamptz
     or exists(select 1 from public.tournament_knockout_draws d where d.tournament_id=p_tournament_id)
     or exists(select 1 from public.tournament_knockout_result_history h where h.tournament_id=p_tournament_id)
     or exists(select 1 from public.tournament_results r where r.tournament_id=p_tournament_id)
     or exists(select 1 from public.matches m where m.tournament_id=p_tournament_id)
     or pg_catalog.jsonb_array_length(v_a.tournament_result_rows) <> 0
     or pg_catalog.jsonb_array_length(v_a.match_rows) <> 0 then
    return false;
  end if;

  v_fingerprints := private.mench_test_reset_fingerprints(p_tournament_id);
  return v_fingerprints->>'roster' = v_a.roster_fingerprint
     and v_fingerprints->>'tournament' = v_a.tournament_fingerprint;
end;
$function$;
revoke all on function private.mench_test_draw_restore_allowed(uuid) from public, anon, authenticated, service_role;

create or replace function public.tournament_knockout_test_reset_status(p_tournament_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_is_owner boolean;
  v_archive_id uuid;
begin
  perform private.assert_tournament_knockout_manager(p_tournament_id);
  v_is_owner := exists(
    select 1 from public.user_roles r where r.user_id=auth.uid() and r.role='owner'
  );
  if v_is_owner and p_tournament_id='d0c00d7d-c544-42d7-9bc6-a49163f3d430'::uuid then
    select a.id into v_archive_id from private.tournament_knockout_test_reset_archive a
    where a.tournament_id=p_tournament_id;
  end if;
  return pg_catalog.jsonb_build_object(
    'can_reset_test_draw',v_is_owner and private.mench_test_draw_reset_allowed(p_tournament_id),
    'can_restore_test_draw',v_is_owner and private.mench_test_draw_restore_allowed(p_tournament_id),
    'test_reset_archive_id',case when v_is_owner then v_archive_id else null end
  );
end;
$function$;
revoke all on function public.tournament_knockout_test_reset_status(uuid) from public, anon, service_role;
grant execute on function public.tournament_knockout_test_reset_status(uuid) to authenticated;

create or replace function public.tournament_knockout_reset_test_draw(
  p_tournament_id uuid,
  p_confirmation text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_t public.tournaments%rowtype;
  v_d public.tournament_knockout_draws%rowtype;
  v_archive_id uuid;
  v_history jsonb;
  v_results jsonb;
  v_matches jsonb;
  v_fingerprints jsonb;
  v_reset_id uuid;
begin
  if auth.uid() is null or not exists(
    select 1 from public.user_roles r where r.user_id=auth.uid() and r.role='owner'
  ) then
    raise exception 'Only the owner may reset the R19 test draw.' using errcode='42501';
  end if;
  if p_tournament_id is distinct from 'd0c00d7d-c544-42d7-9bc6-a49163f3d430'::uuid
     or p_confirmation is distinct from 'R19_RESET_TEST_DRAW_d0c00d7d-c544-42d7-9bc6-a49163f3d430' then
    raise exception 'The exact R19 tournament ID and confirmation token are required.' using errcode='22023';
  end if;

  select * into v_t from public.tournaments t where t.id=p_tournament_id for update;
  if not found then raise exception 'Tournament not found.' using errcode='P0002'; end if;
  if exists(select 1 from private.tournament_knockout_test_reset_archive a where a.tournament_id=p_tournament_id) then
    raise exception 'The one-time R19 archive already exists; reset replay is blocked.' using errcode='22023';
  end if;
  select * into v_d from public.tournament_knockout_draws d
  where d.tournament_id=p_tournament_id for update;
  if not found then raise exception 'The expected locked test draw was not found.' using errcode='P0002'; end if;

  perform r.id from public.registrations r where r.tournament_id=p_tournament_id order by r.id for update;
  perform h.id from public.tournament_knockout_result_history h where h.tournament_id=p_tournament_id order by h.id for update;
  if not private.mench_test_draw_reset_allowed(p_tournament_id) then
    raise exception 'R19 reset preconditions failed; no data was changed.' using errcode='22023';
  end if;

  select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(h) order by h.created_at,h.id),'[]'::jsonb)
  into v_history from public.tournament_knockout_result_history h where h.tournament_id=p_tournament_id;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(r) order by r.id),'[]'::jsonb)
  into v_results from public.tournament_results r where r.tournament_id=p_tournament_id;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(m) order by m.id),'[]'::jsonb)
  into v_matches from public.matches m where m.tournament_id=p_tournament_id;
  v_fingerprints := private.mench_test_reset_fingerprints(p_tournament_id);

  insert into private.tournament_knockout_test_reset_archive(
    tournament_id,archived_by,draw_row,result_history_rows,tournament_result_rows,match_rows,
    roster_fingerprint,tournament_fingerprint,tournament_state
  ) values (
    p_tournament_id,auth.uid(),pg_catalog.to_jsonb(v_d),v_history,v_results,v_matches,
    v_fingerprints->>'roster',v_fingerprints->>'tournament',
    pg_catalog.jsonb_build_object(
      'status',v_t.status,'registration_open',v_t.registration_open,
      'registration_starts_at',v_t.registration_starts_at,
      'registration_ends_at',v_t.registration_ends_at,'starts_at',v_t.starts_at
    )
  ) returning id into v_archive_id;

  insert into private.tournament_knockout_draw_reset_audit(
    tournament_id,reset_by,action,draw_revision,draw_locked_at,entrant_count,
    registration_was_open,registration_starts_at,registration_ends_at
  ) values (
    p_tournament_id,auth.uid(),'R19_TEST_DRAW_ARCHIVED_RESET',v_d.revision,v_d.locked_at,24,
    v_t.registration_open,v_t.registration_starts_at,v_t.registration_ends_at
  ) returning id into v_reset_id;

  delete from public.tournament_knockout_result_history h where h.tournament_id=p_tournament_id;
  delete from public.tournament_knockout_draws d where d.tournament_id=p_tournament_id;

  return pg_catalog.jsonb_build_object(
    'archive_id',v_archive_id,'reset_audit_id',v_reset_id,'draw_removed',true,
    'history_rows_archived',pg_catalog.jsonb_array_length(v_history),
    'registration_open',v_t.registration_open,'registration_preserved',true
  );
end;
$function$;
revoke all on function public.tournament_knockout_reset_test_draw(uuid,text) from public, anon, service_role;
grant execute on function public.tournament_knockout_reset_test_draw(uuid,text) to authenticated;

create or replace function public.tournament_knockout_restore_test_draw(
  p_tournament_id uuid,
  p_confirmation text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_t public.tournaments%rowtype;
  v_a private.tournament_knockout_test_reset_archive%rowtype;
  v_draw jsonb;
  v_item jsonb;
  v_restored_history integer := 0;
  v_restore_audit uuid;
begin
  if auth.uid() is null or not exists(
    select 1 from public.user_roles r where r.user_id=auth.uid() and r.role='owner'
  ) then
    raise exception 'Only the owner may restore the R19 test draw.' using errcode='42501';
  end if;
  if p_tournament_id is distinct from 'd0c00d7d-c544-42d7-9bc6-a49163f3d430'::uuid
     or p_confirmation is distinct from 'R19_RESTORE_TEST_DRAW_d0c00d7d-c544-42d7-9bc6-a49163f3d430' then
    raise exception 'The exact R19 tournament ID and restore token are required.' using errcode='22023';
  end if;

  select * into v_t from public.tournaments t where t.id=p_tournament_id for update;
  if not found then raise exception 'Tournament not found.' using errcode='P0002'; end if;
  select * into v_a from private.tournament_knockout_test_reset_archive a
  where a.tournament_id=p_tournament_id for update;
  if not found or v_a.restored_at is not null then
    raise exception 'No unused R19 archive is available; restore replay is blocked.' using errcode='22023';
  end if;
  perform r.id from public.registrations r where r.tournament_id=p_tournament_id order by r.id for update;
  if not private.mench_test_draw_restore_allowed(p_tournament_id) then
    raise exception 'Restore preconditions failed; active tournament data changed or a draw/result exists.' using errcode='22023';
  end if;

  v_draw := v_a.draw_row;
  insert into public.tournament_knockout_draws(
    tournament_id,draw,revision,locked_at,locked_by,created_at,updated_at
  ) values (
    (v_draw->>'tournament_id')::uuid,v_draw->'draw',(v_draw->>'revision')::integer,
    (v_draw->>'locked_at')::timestamptz,nullif(v_draw->>'locked_by','')::uuid,
    (v_draw->>'created_at')::timestamptz,(v_draw->>'updated_at')::timestamptz
  );

  for v_item in select value from pg_catalog.jsonb_array_elements(v_a.result_history_rows)
  loop
    insert into public.tournament_knockout_result_history(
      id,tournament_id,match_key,previous_result,new_result,reason,recorded_by,created_at
    ) values (
      (v_item->>'id')::uuid,(v_item->>'tournament_id')::uuid,v_item->>'match_key',
      v_item->'previous_result',v_item->'new_result',v_item->>'reason',
      nullif(v_item->>'recorded_by','')::uuid,(v_item->>'created_at')::timestamptz
    );
    v_restored_history := v_restored_history+1;
  end loop;

  update private.tournament_knockout_test_reset_archive
  set restored_at=pg_catalog.clock_timestamp(),restored_by=auth.uid()
  where id=v_a.id;

  insert into private.tournament_knockout_draw_reset_audit(
    tournament_id,reset_by,action,draw_revision,draw_locked_at,entrant_count,
    registration_was_open,registration_starts_at,registration_ends_at
  ) values (
    p_tournament_id,auth.uid(),'R19_TEST_DRAW_ARCHIVED_RESTORED',
    (v_draw->>'revision')::integer,(v_draw->>'locked_at')::timestamptz,24,
    false,null,null
  ) returning id into v_restore_audit;

  return pg_catalog.jsonb_build_object(
    'archive_id',v_a.id,'restore_audit_id',v_restore_audit,'draw_restored',true,
    'history_rows_restored',v_restored_history,'registration_open',v_t.registration_open
  );
end;
$function$;
revoke all on function public.tournament_knockout_restore_test_draw(uuid,text) from public, anon, service_role;
grant execute on function public.tournament_knockout_restore_test_draw(uuid,text) to authenticated;

commit;
