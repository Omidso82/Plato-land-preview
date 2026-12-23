-- CM135: assign existing accounts as Scanner-only operators; no role or upload changes.
create function public.scanner_owner_set_operator_access(p_user_id uuid,p_status text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_email text;
  v_status text;
begin
  if v_actor is null or not coalesce(private.has_role(array['owner']::text[]),false) then
    raise exception 'Scanner owner required' using errcode='42501';
  end if;
  if p_user_id is null or p_user_id=v_actor or p_status is null or p_status not in ('approved','disabled','rejected') then
    raise exception 'Invalid scanner operator decision' using errcode='22023';
  end if;
  if p_status='approved' then
    select u.email into v_email
    from auth.users u
    where u.id=p_user_id and u.email_confirmed_at is not null
      and nullif(btrim(u.email),'') is not null
      and not exists(select 1 from public.user_roles r where r.user_id=u.id and r.role='owner');
    if not found then
      raise exception 'Verified non-owner account required' using errcode='42501';
    end if;
    insert into public.plato_id_scanner_access(user_id,email,status,reviewed_by,reviewed_at)
      values(p_user_id,v_email,p_status,v_actor,now())
      on conflict (user_id) do update set email=excluded.email,status=excluded.status,
        reviewed_by=excluded.reviewed_by,reviewed_at=excluded.reviewed_at
      returning status into v_status;
  else
    update public.plato_id_scanner_access set status=p_status,reviewed_by=v_actor,reviewed_at=now()
      where user_id=p_user_id returning status into v_status;
    if not found then raise exception 'Scanner operator not found' using errcode='22023'; end if;
  end if;
  return v_status;
end;
$$;
revoke all on function public.scanner_owner_set_operator_access(uuid,text) from public,anon,authenticated;
grant execute on function public.scanner_owner_set_operator_access(uuid,text) to authenticated;
comment on function public.scanner_owner_set_operator_access(uuid,text) is 'CM135: verified existing account; scanner-only decision by owner; original request timestamp preserved.';
