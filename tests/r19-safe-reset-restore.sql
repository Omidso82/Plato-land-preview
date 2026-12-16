\set ON_ERROR_STOP on
\i tests/r19-safe-reset-bootstrap.sql

DO $$
DECLARE
  v_owner uuid := '91000000-0000-4000-8000-000000000022';
  v_manager uuid := '91000000-0000-4000-8000-000000000023';
  v_target uuid := 'd0c00d7d-c544-42d7-9bc6-a49163f3d430';
  v_other uuid := '91000000-0000-4000-8000-000000000024';
  v_draw_before jsonb;
  v_history_before jsonb;
  v_roster_before jsonb;
  v_other_draw_before jsonb;
  v_settings_before jsonb;
  v_snapshot_before jsonb;
  v_auth_count integer;
  v_auth_before jsonb;
  v_tournament_before jsonb;
  v_response jsonb;
BEGIN
  perform pg_catalog.set_config('request.jwt.claim.sub',v_owner::text,true);
  select pg_catalog.to_jsonb(d) into v_draw_before from public.tournament_knockout_draws d where d.tournament_id=v_target;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(h) order by h.created_at,h.id),'[]'::jsonb)
    into v_history_before from public.tournament_knockout_result_history h where h.tournament_id=v_target;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id',r.id,'player_id',r.player_id,'status',r.status,'is_reserve',r.is_reserve,
      'registration_type',r.registration_type,'display_name',r.display_name,'plato_id',r.plato_id
    ) order by r.id),'[]'::jsonb) into v_roster_before
    from public.registrations r where r.tournament_id=v_target;
  select pg_catalog.to_jsonb(d) into v_other_draw_before from public.tournament_knockout_draws d where d.tournament_id=v_other;
  select pg_catalog.to_jsonb(s) into v_settings_before from public.tournament_settings s where s.tournament_id=v_target;
  select pg_catalog.to_jsonb(c) into v_snapshot_before from public.competition_snapshots c where c.tournament_id=v_target;
  select count(*) into v_auth_count from auth.users;
  select coalesce(pg_catalog.jsonb_agg(u.id order by u.id),'[]'::jsonb) into v_auth_before from auth.users u;
  select pg_catalog.to_jsonb(t) into v_tournament_before from public.tournaments t where t.id=v_target;

  if public.tournament_knockout_test_reset_status(v_target)->>'can_reset_test_draw' is distinct from 'true'
     or public.tournament_knockout_test_reset_status(v_target)->>'can_restore_test_draw' is distinct from 'false' then
    raise exception 'eligible owner cannot see the reset action';
  end if;
  if has_function_privilege('anon','public.tournament_knockout_reset_test_draw(uuid,text)','EXECUTE')
     or has_function_privilege('service_role','public.tournament_knockout_reset_test_draw(uuid,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.tournament_knockout_reset_test_draw(uuid,text)','EXECUTE')
     or has_table_privilege('anon','private.tournament_knockout_test_reset_archive','SELECT')
     or has_table_privilege('authenticated','private.tournament_knockout_test_reset_archive','SELECT')
     or has_table_privilege('service_role','private.tournament_knockout_test_reset_archive','SELECT')
     or not (select relrowsecurity from pg_catalog.pg_class where oid='private.tournament_knockout_test_reset_archive'::regclass) then
    raise exception 'R19 archive/RPC grants are not least-privilege';
  end if;

  perform pg_catalog.set_config('request.jwt.claim.sub',v_manager::text,true);
  begin
    perform public.tournament_knockout_test_reset_status(v_target);
    raise exception 'non-owner manager unexpectedly accessed R19 reset status';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.tournament_knockout_reset_test_draw(v_target,
      'R19_RESET_TEST_DRAW_d0c00d7d-c544-42d7-9bc6-a49163f3d430');
    raise exception 'non-owner reset unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;

  perform pg_catalog.set_config('request.jwt.claim.sub',v_owner::text,true);
  begin
    perform public.tournament_knockout_reset_test_draw(v_other,
      'R19_RESET_TEST_DRAW_d0c00d7d-c544-42d7-9bc6-a49163f3d430');
    raise exception 'wrong tournament ID reset unexpectedly succeeded';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform public.tournament_knockout_reset_test_draw(v_target,'');
    raise exception 'missing explicit confirmation unexpectedly succeeded';
  exception when sqlstate '22023' then null;
  end;
  if (select count(*) from public.tournament_knockout_draws d where d.tournament_id=v_target)<>1
     or (select count(*) from public.tournament_knockout_result_history h where h.tournament_id=v_target)<>25
     or exists(select 1 from private.tournament_knockout_test_reset_archive a where a.tournament_id=v_target) then
    raise exception 'a denied reset changed data';
  end if;

  v_response := public.tournament_knockout_reset_test_draw(v_target,
    'R19_RESET_TEST_DRAW_d0c00d7d-c544-42d7-9bc6-a49163f3d430');
  if v_response->>'draw_removed' is distinct from 'true'
     or v_response->>'history_rows_archived' <> '25'
     or v_response->>'registration_open' is distinct from 'false' then
    raise exception 'R19 reset response did not confirm archive, scoped removal and closed registration';
  end if;
  if exists(select 1 from public.tournament_knockout_draws d where d.tournament_id=v_target)
     or exists(select 1 from public.tournament_knockout_result_history h where h.tournament_id=v_target)
     or exists(select 1 from public.tournament_results r where r.tournament_id=v_target)
     or exists(select 1 from public.matches m where m.tournament_id=v_target) then
    raise exception 'test draw/result/history rows remain after reset';
  end if;
  if (select count(*) from public.registrations r where r.tournament_id=v_target)<>24
     or (select count(*) from public.registrations r where r.tournament_id=v_target and r.status='approved')<>24
     or (select count(*) from auth.users)<>v_auth_count
     or (select coalesce(pg_catalog.jsonb_agg(u.id order by u.id),'[]'::jsonb) from auth.users u) is distinct from v_auth_before
     or (select pg_catalog.to_jsonb(t) from public.tournaments t where t.id=v_target) is distinct from v_tournament_before
     or (select registration_open from public.tournaments t where t.id=v_target) is distinct from false then
    raise exception 'accounts, registrations or closed state changed';
  end if;
  if (select pg_catalog.to_jsonb(s) from public.tournament_settings s where s.tournament_id=v_target)
       is distinct from v_settings_before
     or (select pg_catalog.to_jsonb(c) from public.competition_snapshots c where c.tournament_id=v_target)
       is distinct from v_snapshot_before
     or (select pg_catalog.to_jsonb(d) from public.tournament_knockout_draws d where d.tournament_id=v_other)
       is distinct from v_other_draw_before then
    raise exception 'settings, snapshots or another tournament were changed';
  end if;
  if (select a.draw_row->>'revision' from private.tournament_knockout_test_reset_archive a where a.tournament_id=v_target) <> '26'
     or (select pg_catalog.jsonb_array_length(a.result_history_rows) from private.tournament_knockout_test_reset_archive a where a.tournament_id=v_target) <> 25
     or (select a.draw_row->'draw'->>'entrant_count' from private.tournament_knockout_test_reset_archive a where a.tournament_id=v_target) <> '24'
     or (select a.draw_row->'draw'->'matches' from private.tournament_knockout_test_reset_archive a where a.tournament_id=v_target)
       is distinct from (v_draw_before->'draw'->'matches') then
    raise exception 'private archive did not preserve the full draw and all history rows';
  end if;
  if public.tournament_knockout_test_reset_status(v_target)->>'can_restore_test_draw' is distinct from 'true' then
    raise exception 'owner cannot restore from the unused R19 archive';
  end if;

  begin
    perform public.tournament_knockout_reset_test_draw(v_target,
      'R19_RESET_TEST_DRAW_d0c00d7d-c544-42d7-9bc6-a49163f3d430');
    raise exception 'reset replay unexpectedly succeeded';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform public.tournament_knockout_restore_test_draw(v_target,'');
    raise exception 'restore without confirmation unexpectedly succeeded';
  exception when sqlstate '22023' then null;
  end;

  v_response := public.tournament_knockout_restore_test_draw(v_target,
    'R19_RESTORE_TEST_DRAW_d0c00d7d-c544-42d7-9bc6-a49163f3d430');
  if v_response->>'draw_restored' is distinct from 'true'
     or v_response->>'history_rows_restored' <> '25'
     or v_response->>'registration_open' is distinct from 'false' then
    raise exception 'restore response is incomplete';
  end if;
  if (select pg_catalog.to_jsonb(d) from public.tournament_knockout_draws d where d.tournament_id=v_target)
       is distinct from v_draw_before
     or (select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(h) order by h.created_at,h.id),'[]'::jsonb)
         from public.tournament_knockout_result_history h where h.tournament_id=v_target) is distinct from v_history_before
     or (select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'id',r.id,'player_id',r.player_id,'status',r.status,'is_reserve',r.is_reserve,
          'registration_type',r.registration_type,'display_name',r.display_name,'plato_id',r.plato_id
        ) order by r.id),'[]'::jsonb) from public.registrations r where r.tournament_id=v_target)
       is distinct from v_roster_before then
    raise exception 'restore did not reproduce exact original draw, 25 history rows and roster';
  end if;
  if (select count(*) from private.tournament_knockout_draw_reset_audit a
      where a.tournament_id=v_target and a.action in ('R19_TEST_DRAW_ARCHIVED_RESET','R19_TEST_DRAW_ARCHIVED_RESTORED')) <> 2
     or (select restored_at from private.tournament_knockout_test_reset_archive a where a.tournament_id=v_target) is null then
    raise exception 'reset/restore audit trail missing';
  end if;

  begin
    perform public.tournament_knockout_restore_test_draw(v_target,
      'R19_RESTORE_TEST_DRAW_d0c00d7d-c544-42d7-9bc6-a49163f3d430');
    raise exception 'restore replay unexpectedly succeeded';
  exception when sqlstate '22023' then null;
  end;
END;
$$;

\i supabase/rollback/20261216010000_mench_test_draw_recovery.sql
DO $$
BEGIN
  if has_function_privilege('authenticated','public.tournament_knockout_reset_test_draw(uuid,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.tournament_knockout_restore_test_draw(uuid,text)','EXECUTE')
     or not exists(select 1 from private.tournament_knockout_test_reset_archive
        where tournament_id='d0c00d7d-c544-42d7-9bc6-a49163f3d430') then
    raise exception 'rollback disabled reset but did not preserve the recoverable archive/restore path';
  end if;
  raise notice 'PASS: owner-only scoped archive/reset/restore, confirmation, replay protection, RLS/ACL, roster/settings/other-tournament preservation, rollback recovery path';
END;
$$;
