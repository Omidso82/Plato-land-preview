-- CM72: preserve existing invoker RPC, ACL and all review logic. Change only actor resolution for the restricted IR service role.
CREATE OR REPLACE FUNCTION public.review_tournament_registration(p_registration_id uuid, p_approved boolean)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_user_id uuid;
  v_tournament_id uuid;
  v_was_reserve boolean;
  v_rows integer;
  v_next_id uuid;
begin
  -- P08 has no USAGE on auth; use its existing parsed identity helper without widening grants.
  if current_user = 'p08_ir_service' then
    v_user_id := private.p08_runtime_uid();
  else
    v_user_id := auth.uid();
  end if;
  if v_user_id is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if p_approved is null then
    raise exception 'Review decision is required' using errcode='22023';
  end if;

  select r.tournament_id, r.is_reserve
    into v_tournament_id, v_was_reserve
  from public.registrations r
  where r.id = p_registration_id and r.status = 'pending'
  for update;

  if v_tournament_id is null then
    raise exception 'Pending registration not found' using errcode='P0002';
  end if;

  if not private.can_manage_tournament_section(v_tournament_id,'registrations') then
    raise exception 'Not authorized to review this tournament' using errcode='42501';
  end if;

  update public.registration_evidence
  set reviewer_id = v_user_id,
      reviewed_at = now(),
      extraction_status = 'reviewed'
  where registration_id = p_registration_id;

  update public.registrations
  set status = case when p_approved then 'approved' else 'rejected' end
  where id = p_registration_id and status = 'pending';
  get diagnostics v_rows = row_count;

  if v_rows <> 1 then
    raise exception 'Pending registration changed during review';
  end if;

  if not p_approved and not v_was_reserve then
    select r.id into v_next_id
    from public.registrations r
    where r.tournament_id = v_tournament_id
      and r.is_reserve = true
      and r.status = 'pending'
    order by r.reserve_position nulls last, r.created_at, r.id
    limit 1
    for update;

    if v_next_id is not null then
      update public.registrations
      set is_reserve = false, reserve_position = null
      where id = v_next_id;
    end if;
  end if;
end;
$function$;
