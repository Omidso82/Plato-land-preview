-- Review only. Uses the existing knockout draw and result history.
begin;
create function private.p04_guard_versioned_knockout()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if exists (select 1 from private.p02_registration_config where tournament_id=new.tournament_id)
       and (new.draw->>'p04_revision' is distinct from new.revision::text
         or new.draw->>'p04_rules_revision' is null) then
      raise exception 'Opted-in draw must use the versioned knockout writer' using errcode='42501';
    end if;
    return new;
  end if;
  if old.draw ? 'p04_revision' then
    if tg_op = 'DELETE' then
      raise exception 'Versioned knockout reset is not supported' using errcode='42501';
    end if;
    if new.revision <> old.revision + 1
       or new.draw->>'p04_revision' is distinct from new.revision::text
       or new.draw->>'p04_rules_revision' is distinct from old.draw->>'p04_rules_revision'
       or new.draw->'p04_group_revision' is distinct from old.draw->'p04_group_revision'
       or new.draw->'p04_group_slots' is distinct from old.draw->'p04_group_slots' then
      raise exception 'Versioned knockout must use the versioned result writer' using errcode='42501';
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
revoke all on function private.p04_guard_versioned_knockout() from public, anon, authenticated, service_role;
create trigger p04_guard_versioned_knockout before insert or update or delete on public.tournament_knockout_draws
for each row execute function private.p04_guard_versioned_knockout();
commit;
