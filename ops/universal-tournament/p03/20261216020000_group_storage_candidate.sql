-- Review only. Apply after the P02 candidate in an isolated database.
begin;
create table private.p03_group_stage (
  tournament_id uuid primary key references private.p02_registration_config(tournament_id),
  revision integer not null default 0,
  finalized boolean not null default false,
  groups jsonb not null
);
alter table public.matches
  add column p03_group_id text,
  add column p03_round integer,
  add column p03_revision integer,
  add column p03_outcome text,
  add column p03_playoff boolean;
create table private.p03_group_audit (
  tournament_id uuid not null references private.p03_group_stage(tournament_id),
  stage_revision integer not null,
  actor_id uuid not null,
  change jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key (tournament_id, stage_revision)
);
alter table private.p03_group_stage enable row level security;
alter table private.p03_group_audit enable row level security;
revoke all on private.p03_group_stage, private.p03_group_audit from public, anon, authenticated, service_role;

-- The trusted server uses a dedicated connection. Existing browser writers
-- cannot edit matches or derived standings once the group stage is installed.
create function private.p03_protect_group_rows()
returns trigger language plpgsql security invoker set search_path = '' as $$
begin
  if current_user <> 'postgres' and (
      (tg_op <> 'INSERT' and private.p03_has_group_stage(old.tournament_id))
      or (tg_op <> 'DELETE' and private.p03_has_group_stage(new.tournament_id))) then
    raise exception 'Official group stage writes require the trusted writer' using errcode = '42501';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
create function private.p03_has_group_stage(id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.p03_group_stage where tournament_id = id)
$$;
revoke all on function private.p03_has_group_stage(uuid) from public, anon;
grant execute on function private.p03_has_group_stage(uuid) to authenticated, service_role;
create trigger p03_protect_match before insert or update or delete on public.matches
for each row execute function private.p03_protect_group_rows();
create trigger p03_protect_standing before insert or update or delete on public.tournament_results
for each row execute function private.p03_protect_group_rows();
commit;
