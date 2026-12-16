\set ON_ERROR_STOP on
\i tests/r19-safe-reset-bootstrap.sql

DO $$
DECLARE
  v_owner uuid := '91000000-0000-4000-8000-000000000022';
  v_target uuid := 'd0c00d7d-c544-42d7-9bc6-a49163f3d430';
  v_response jsonb;
BEGIN
  perform pg_catalog.set_config('request.jwt.claim.sub',v_owner::text,true);
  v_response := public.tournament_knockout_reset_test_draw(v_target,
    'R19_RESET_TEST_DRAW_d0c00d7d-c544-42d7-9bc6-a49163f3d430');
  if v_response->>'draw_removed' is distinct from 'true' then
    raise exception 'synthetic reset did not complete';
  end if;

  -- Verify the normal official draw RPC works after reset while registration stays closed.
  perform public.tournament_knockout_create_draw(v_target);
  if (select count(*) from public.tournament_knockout_draws d where d.tournament_id=v_target)<>1
     or (select registration_open from public.tournaments t where t.id=v_target) is distinct from false
     or (select count(*) from public.registrations r where r.tournament_id=v_target)<>24 then
    raise exception 'official redraw changed the roster/closed state or created duplicate draws';
  end if;
  if public.tournament_knockout_test_reset_status(v_target)->>'can_restore_test_draw' is distinct from 'false' then
    raise exception 'archive restore remained available after a new draw was created';
  end if;
  begin
    perform public.tournament_knockout_restore_test_draw(v_target,
      'R19_RESTORE_TEST_DRAW_d0c00d7d-c544-42d7-9bc6-a49163f3d430');
    raise exception 'restore unexpectedly overwrote a newly created official draw';
  exception when sqlstate '22023' then null;
  end;
  if (select count(*) from public.tournament_knockout_draws d where d.tournament_id=v_target)<>1
     or (select count(*) from public.tournament_knockout_result_history h where h.tournament_id=v_target)<>0 then
    raise exception 'restore conflict changed the post-reset official draw';
  end if;
  raise notice 'PASS: owner can create one normal official draw after the archived reset; restore refuses to overwrite a new draw';
END;
$$;
