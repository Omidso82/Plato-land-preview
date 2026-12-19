-- Review only. Extend the P03 guards to the moment an event opts in.
begin;
create or replace function private.p03_has_group_stage(id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.p02_registration_config where tournament_id = id)
$$;
alter table public.matches add column p05_team_legs jsonb;
grant update (p05_team_legs) on public.matches to p08_match_writer;
create table private.p05_member_change_token (registration_id uuid primary key, tx xid8 not null);
create table private.p05_member_history (
  id uuid primary key default gen_random_uuid(), registration_id uuid not null,
  actor_id uuid not null, before_member jsonb not null, after_member jsonb not null,
  reason text not null, created_at timestamptz not null default clock_timestamp()
);
alter table private.p05_member_change_token enable row level security;
alter table private.p05_member_history enable row level security;
revoke all on private.p05_member_change_token,private.p05_member_history from public,anon,authenticated,service_role;

create or replace function private.p02_registration_member_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  target uuid := case when tg_op = 'DELETE' then old.tournament_id else new.tournament_id end;
  parent uuid := case when tg_op = 'DELETE' then old.registration_id else new.registration_id end;
  parent_tournament uuid;
  config private.p02_registration_config%rowtype;
begin
  if tg_op='UPDATE' and exists (
    select 1 from private.p05_member_change_token m where m.registration_id=old.registration_id and m.tx=pg_current_xact_id()
  ) then return new; end if;
  select tournament_id into parent_tournament from public.registrations where id = parent;
  if tg_op = 'UPDATE' and exists (select 1 from private.p02_registration_config where tournament_id = old.tournament_id) then
    raise exception 'Registration members cannot be edited' using errcode = '55000';
  end if;
  select * into config from private.p02_registration_config where tournament_id in (target,parent_tournament) limit 1;
  if not found then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  perform 1 from public.tournaments where id = target for update nowait;
  select * into config from private.p02_registration_config where tournament_id = target;
  if tg_op <> 'INSERT' or target is distinct from parent_tournament or config.roster_locked_at is not null
     or not exists (select 1 from public.registrations where id = parent and player_id = auth.uid() and status = 'pending') then
    raise exception 'Registration member change denied' using errcode = '42501';
  end if;
  perform private.p02_check_eligible(config.series_id,new.plato_id);
  return new;
end;
$$;

create function private.p05_replace_member(p_tournament uuid,p_registration uuid,p_previous text,p_next text,p_name text,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare
  previous jsonb;
  changed jsonb;
begin
  if auth.uid() is null or not private.has_role(array['owner']) then
    raise exception 'Owner required' using errcode='42501';
  end if;
  if coalesce(btrim(p_next),'') !~ '^[A-Za-z0-9_-]{1,80}$' or length(coalesce(btrim(p_name),'')) not between 1 and 80
     or length(coalesce(btrim(p_reason),'')) not between 1 and 300
     or lower(btrim(p_previous))=lower(btrim(p_next)) then
    raise exception 'Invalid member replacement' using errcode='22023';
  end if;
  perform 1 from public.tournaments t join private.p02_registration_config c on c.tournament_id=t.id
    where t.id=p_tournament and t.status='published' and (t.starts_at is null or t.starts_at>clock_timestamp())
      and c.roster_locked_at is null and exists (select 1 from public.plato_land_league_series where id=c.series_id and lifecycle_status='planned')
      and c.rules#>>'{team,roster_changes}'='replace_member_before_lock'
    for update of t;
  if not found then raise exception 'Member replacement is unavailable' using errcode='55000'; end if;
  perform 1 from public.registrations r where r.id=p_registration and r.tournament_id=p_tournament
    and r.registration_type='team' and r.status in ('pending','approved') for update;
  if not found then raise exception 'Team registration is unavailable' using errcode='55000'; end if;
  select to_jsonb(m) into strict previous from public.registration_members m
    where m.registration_id=p_registration and m.plato_id=p_previous and not m.is_captain;
  insert into private.p05_member_change_token values(p_registration,pg_current_xact_id());
  update public.registration_members m set plato_id=btrim(p_next),display_name=btrim(p_name)
    where m.registration_id=p_registration and m.plato_id=p_previous and not m.is_captain
    returning to_jsonb(m) into strict changed;
  delete from private.p05_member_change_token where registration_id=p_registration;
  perform private.p02_validate_members(p_tournament,p_registration);
  insert into private.p05_member_history(registration_id,actor_id,before_member,after_member,reason)
    values(p_registration,auth.uid(),previous,changed,btrim(p_reason));
end;
$$;
revoke all on function private.p05_replace_member(uuid,uuid,text,text,text,text) from public,anon,authenticated,service_role;
commit;
