-- Disable only the R03 owner-reset capability. Preserve the audit table and every audit row.
-- Roll back the site to the R02 UI before applying this file.
begin;

revoke all on function public.tournament_knockout_reset_draw(uuid,text) from public, anon, authenticated, service_role;

create or replace function public.tournament_knockout_admin_snapshot(p_tournament_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_eligible integer;
  v_draw public.tournament_knockout_draws%rowtype;
begin
  perform private.assert_tournament_knockout_manager(p_tournament_id);
  select count(*)::integer into v_eligible from public.registrations r
  where r.tournament_id=p_tournament_id and r.status in ('approved','registered')
    and coalesce(r.is_reserve,false)=false and r.registration_type='individual'
    and nullif(btrim(r.plato_id),'') is not null;
  select * into v_draw from public.tournament_knockout_draws d where d.tournament_id=p_tournament_id;
  if not found then return jsonb_build_object('eligible_count',v_eligible,'locked',false,'draw',null); end if;
  return jsonb_build_object(
    'eligible_count',v_eligible,'locked',true,'revision',v_draw.revision,'locked_at',v_draw.locked_at,'draw',v_draw.draw,
    'result_history',(
      select coalesce(jsonb_agg(jsonb_build_object(
        'match_key',h.match_key,'previous_result',h.previous_result,'new_result',h.new_result,
        'reason',h.reason,'created_at',h.created_at
      ) order by h.created_at desc),'[]'::jsonb)
      from public.tournament_knockout_result_history h where h.tournament_id=p_tournament_id
    )
  );
end;
$function$;
revoke all on function public.tournament_knockout_admin_snapshot(uuid) from public, anon;
grant execute on function public.tournament_knockout_admin_snapshot(uuid) to authenticated;


commit;
