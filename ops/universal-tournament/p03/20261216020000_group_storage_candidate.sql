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

-- This role has no login. Only the migration executor can assume it by default.
-- Before IR enablement grant membership to the verified server login only.
create role p08_match_writer nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant p08_match_writer to current_user;
grant usage on schema public, private to p08_match_writer;

create function private.p03_protect_group_rows()
returns trigger language plpgsql security invoker set search_path = '' as $$
declare
  scoped_id text := current_setting('plato.p08_write_tournament',true);
begin
  if current_user = 'p08_match_writer' then
    if (tg_op <> 'INSERT' and (old.tournament_id::text is distinct from scoped_id or not private.p03_has_group_stage(old.tournament_id)))
      or (tg_op <> 'DELETE' and (new.tournament_id::text is distinct from scoped_id or not private.p03_has_group_stage(new.tournament_id))) then
      raise exception 'Official writer requires the scoped tournament' using errcode = '42501';
    end if;
  elsif (tg_op <> 'INSERT' and private.p03_has_group_stage(old.tournament_id))
     or (tg_op <> 'DELETE' and private.p03_has_group_stage(new.tournament_id)) then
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
grant execute on function private.p03_has_group_stage(uuid) to p08_match_writer;
grant select on public.matches, public.tournament_results to p08_match_writer;
grant insert (id,tournament_id,player_one_id,player_two_id,status,reported_by,p03_group_id,p03_round,p03_revision,p03_playoff)
  on public.matches to p08_match_writer;
grant update (player_one_score,player_two_score,winner_id,status,p03_outcome,p03_revision,reported_by,updated_at,scheduled_at)
  on public.matches to p08_match_writer;
grant insert (tournament_id,player_id,points,wins,losses,score_for,score_against),
  update (points,wins,losses,score_for,score_against) on public.tournament_results to p08_match_writer;
create policy p08_match_writer_scope on public.matches to p08_match_writer
  using (tournament_id::text = current_setting('plato.p08_write_tournament',true))
  with check (tournament_id::text = current_setting('plato.p08_write_tournament',true));
create policy p08_standing_writer_scope on public.tournament_results to p08_match_writer
  using (tournament_id::text = current_setting('plato.p08_write_tournament',true))
  with check (tournament_id::text = current_setting('plato.p08_write_tournament',true));
create trigger p03_protect_match before insert or update or delete on public.matches
for each row execute function private.p03_protect_group_rows();
create trigger p03_protect_standing before insert or update or delete on public.tournament_results
for each row execute function private.p03_protect_group_rows();
commit;
