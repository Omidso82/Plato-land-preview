begin;
-- CM67: only the new engine's published public-facing rules may be amended.
alter table public.user_notifications drop constraint user_notifications_notification_type_check;
alter table public.user_notifications add constraint user_notifications_notification_type_check
  check (notification_type in ('registration_pending','registration_approved','registration_rejected','reserve_added','reserve_promoted','registration_withdrawn','tournament_rules_changed'));
-- Existing general notification insert policy must not let clients forge rule-change notices.
create policy p11_rules_notification_no_client_insert on public.user_notifications as restrictive for insert to authenticated
  with check (notification_type <> 'tournament_rules_changed');

create function private.p11_read_public_rules(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare t public.tournaments%rowtype; history jsonb;
begin
  if auth.uid() is null or private.has_role(array['owner']) is distinct from true then
    raise exception 'Owner permission required' using errcode='42501';
  end if;
  select a.* into t from public.tournaments a join private.p02_registration_config c on c.tournament_id=a.id where a.id=p_id;
  if not found then raise exception 'Managed tournament required' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('revision',(details->>'revision')::int,
    'before',details->>'before','after',details->>'after','reason',details->>'reason',
    'changedAt',created_at,'notified',(details->>'notified')::int) order by (details->>'revision')::int desc),'[]'::jsonb)
    into history from public.audit_logs where entity_type='tournaments' and entity_id=p_id::text and action='p11_public_rules_edited';
  return jsonb_build_object('text',coalesce(t.rules,''),'revision',jsonb_array_length(history),
    'canEdit',t.status='published' and coalesce(t.platform_settings->>'p05_archived','false')<>'true','history',history);
end $$;
revoke all on function private.p11_read_public_rules(uuid) from public,anon,authenticated,service_role;
grant execute on function private.p11_read_public_rules(uuid) to p08_ir_service;

create function private.p11_edit_public_rules(p_id uuid,p_revision integer,p_text text,p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare t public.tournaments%rowtype; state jsonb; revision integer; notified integer;
begin
  if auth.uid() is null or private.has_role(array['owner']) is distinct from true then
    raise exception 'Owner permission required' using errcode='42501';
  end if;
  select a.* into t from public.tournaments a join private.p02_registration_config c on c.tournament_id=a.id
    where a.id=p_id for update of a;
  if not found then raise exception 'Managed tournament required' using errcode='42501'; end if;
  if t.status<>'published' or coalesce(t.platform_settings->>'p05_archived','false')='true' then
    raise exception 'P11_RULES_NOT_EDITABLE' using errcode='55000';
  end if;
  if p_revision is null or p_revision<0 or p_text is null or length(p_text)>8000 or btrim(p_text)=''
     or p_reason is null or length(p_reason)>500 or btrim(p_reason)='' then
    raise exception 'P11_RULES_INVALID' using errcode='22023';
  end if;
  state:=private.p11_read_public_rules(p_id);
  revision:=(state->>'revision')::int;
  if revision<>p_revision then raise exception 'P11_RULES_STALE' using errcode='40001'; end if;
  if coalesce(t.rules,'')=btrim(p_text) then raise exception 'P11_RULES_NO_CHANGE' using errcode='22023'; end if;
  update public.tournaments set rules=btrim(p_text) where id=p_id;
  -- Registration guard serializes roster changes with the same tournament row.
  -- Notify the account that registered, plus linked team-member accounts, not cancelled entries.
  insert into public.user_notifications(user_id,tournament_id,notification_type,title,body)
    select distinct u.id,p_id,'tournament_rules_changed','قوانین مسابقه تغییر کرد',
      'مسابقه: '||t.title||' — اصلاحیه '||(revision+1)::text||' — دلیل: '||btrim(p_reason)||' — متن جدید را در صفحه مسابقه مطالعه کنید.'
    from public.registrations r
    join auth.users u on u.id=r.player_id or exists (
      select 1 from public.registration_members m join public.profiles p on p.plato_id=m.plato_id
      where m.registration_id=r.id and m.tournament_id=p_id and p.id=u.id
    )
    where r.tournament_id=p_id and r.status in ('pending','registered','approved');
  get diagnostics notified=row_count;
  insert into public.audit_logs(actor_id,action,entity_type,entity_id,details,created_at)
    values(auth.uid(),'p11_public_rules_edited','tournaments',p_id::text,
      jsonb_build_object('tournament_id',p_id,'revision',revision+1,'before',coalesce(t.rules,''),
        'after',btrim(p_text),'reason',btrim(p_reason),'notified',notified),clock_timestamp());
end $$;
revoke all on function private.p11_edit_public_rules(uuid,integer,text,text) from public,anon,authenticated,service_role;
grant execute on function private.p11_edit_public_rules(uuid,integer,text,text) to p08_ir_service;
commit;
