-- CANDIDATE ONLY; apply after DB tests and approved IR rollout. CM27 owner policy (2026-12-18): next two series, starting at series 1.
-- Independent games: durable identity; existing rules and series are not changed.
begin;
create table private.p02_site_game_link (
  site_game_id uuid primary key references public.site_games(id) on delete restrict,
  game_code text not null unique references private.p02_league_game(game_code) on delete restrict,
  catalog_created boolean not null
);
alter table private.p02_site_game_link enable row level security;
revoke all on private.p02_site_game_link from public, anon, authenticated, service_role, p08_ir_service;

create function private.p02_sync_site_game(p_game_id uuid) returns void
language plpgsql security definer set search_path='' as $$
declare
  g public.site_games%rowtype;
  link private.p02_site_game_link%rowtype;
  code text;
  prior_label text;
  inserted_rows integer;
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('p02-site-game-sync',0));
  select * into g from public.site_games where id=p_game_id for update;
  if not found then raise exception 'Catalog game not found'; end if;
  select * into link from private.p02_site_game_link where site_game_id=g.id for update;
  if found then
    if g.is_mixed then raise exception 'An independent competition game cannot be converted into a mixed game; create a new mixed entry.' using errcode='22023'; end if;
    if link.catalog_created then
      select game_label into prior_label from private.p02_league_game where game_code=link.game_code for update;
      if prior_label is distinct from g.name then
        update private.p02_league_game set game_label=g.name,
          game_aliases=case when lower(btrim(prior_label))=any(game_aliases) then game_aliases
          else array_append(game_aliases,lower(btrim(prior_label))) end
          where game_code=link.game_code;
      end if;
      update public.plato_land_temp_game_types set label=g.name,updated_at=statement_timestamp()
        where game_key=link.game_code and label is distinct from g.name;
    end if;
    return;
  end if;
  if g.is_mixed then return; end if;
  code=replace(g.slug,'-','_');
  if code !~ '^[a-z][a-z0-9_]{0,31}$' then
    code='g_'||substr(replace(g.id::text,'-',''),1,30);
  end if;
  -- The existing official games are the only pre-approved mappings.
  if exists(select from private.p02_league_game where game_code=code)
     and code not in ('backgammon','football','mench','monster','domino') then
    raise exception 'Catalog game identity already exists; reconciliation required' using errcode='23505';
  end if;
  if exists(select from private.p02_site_game_link where game_code=code) then
    raise exception 'Catalog game identity already linked' using errcode='23505';
  end if;
  insert into private.p02_league_game(league_code,game_code,game_label,game_aliases,suspension_source_min,suspension_next_series)
    values('official_'||code,code,g.name,array[lower(g.slug)],1,2)
    on conflict (game_code) do nothing;
  get diagnostics inserted_rows = row_count;
  insert into private.p02_site_game_link(site_game_id,game_code,catalog_created) values(g.id,code,inserted_rows=1);
  insert into public.plato_land_temp_game_types(game_key,label,icon,sort_order,is_active)
    values(code,g.name,'🎮',g.sort_order,true) on conflict (game_key) do nothing;
end;
$$;
revoke all on function private.p02_sync_site_game(uuid) from public, anon, authenticated, service_role, p08_ir_service;
create function private.p02_site_game_sync_trigger() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null or not coalesce(private.has_role(array['owner']::text[]),false) then
    raise exception 'Owner required' using errcode='42501';
  end if;
  perform private.p02_sync_site_game(new.id);
  return new;
end;
$$;
revoke all on function private.p02_site_game_sync_trigger() from public, anon, authenticated, service_role, p08_ir_service;
-- Backfill in the same transaction; rollback on conflict.
do $$ declare g record; begin
 for g in select id from public.site_games where not is_mixed order by id loop
   perform private.p02_sync_site_game(g.id);
 end loop;
end $$;
create trigger p02_site_game_sync after insert or update of name,slug,is_mixed on public.site_games
  for each row execute function private.p02_site_game_sync_trigger();
commit;
