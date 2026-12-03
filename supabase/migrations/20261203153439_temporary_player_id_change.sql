-- PLATO LAND Temporary Projects only.
-- Stable player UUIDs, ID aliases, and append-only change history.
begin;

create table public.plato_land_temp_player_id_history (
  id uuid primary key default gen_random_uuid(),
  player_id uuid not null references public.plato_land_temp_players(id) on delete restrict,
  plato_id text not null,
  plato_id_normalized text generated always as (lower(btrim(plato_id))) stored,
  assigned_at timestamptz not null default now(),
  ended_at timestamptz,
  changed_by uuid references auth.users(id) on delete set null,
  constraint plato_land_temp_player_id_history_nonblank check(length(btrim(plato_id)) between 2 and 80),
  constraint plato_land_temp_player_id_history_alias_unique unique(plato_id_normalized)
);
create unique index plato_land_temp_player_id_history_one_current
  on public.plato_land_temp_player_id_history(player_id) where ended_at is null;
create index plato_land_temp_player_id_history_player_idx
  on public.plato_land_temp_player_id_history(player_id,assigned_at,id);

create table public.plato_land_temp_player_id_changes (
  id uuid primary key default gen_random_uuid(),
  player_id uuid not null references public.plato_land_temp_players(id) on delete restrict,
  old_plato_id text not null,
  new_plato_id text not null,
  changed_by uuid references auth.users(id) on delete set null,
  change_source text not null,
  changed_at timestamptz not null default now(),
  constraint plato_land_temp_player_id_changes_nonblank check(
    length(btrim(old_plato_id)) between 2 and 80 and length(btrim(new_plato_id)) between 2 and 80)
);
alter table public.plato_land_temp_player_id_history enable row level security;
alter table public.plato_land_temp_player_id_changes enable row level security;
revoke all on public.plato_land_temp_player_id_history,public.plato_land_temp_player_id_changes
  from public,anon,authenticated;
grant select on public.plato_land_temp_player_id_history to authenticated;
create policy "Temporary player ID history owner read"
  on public.plato_land_temp_player_id_history for select to authenticated
  using(exists(select 1 from public.user_roles u
    where u.user_id=(select auth.uid()) and u.role in ('owner','مالک کل')));

-- Seed one active alias for each existing player without editing registrations or results.
insert into public.plato_land_temp_player_id_history(player_id,plato_id,assigned_at)
select id,plato_id,created_at from public.plato_land_temp_players;

create function public.plato_land_temp_change_player_id_internal(
  p_player_id uuid,p_new_plato_id text,p_actor_id uuid,p_change_source text
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_new text:=btrim(coalesce(p_new_plato_id,''));
  v_normalized text;
  v_old text;
  v_existing_player uuid;
  v_existing_alias_id uuid;
begin
  if length(v_new)<2 or length(v_new)>80 then
    raise exception 'invalid_plato_id' using errcode='22023';
  end if;
  v_normalized:=lower(v_new);
  select p.plato_id into v_old from public.plato_land_temp_players p
    where p.id=p_player_id for update;
  if not found then raise exception 'player_not_found' using errcode='P0002'; end if;
  if lower(btrim(v_old))=v_normalized then
    return jsonb_build_object('player_id',p_player_id,'old_plato_id',v_old,'new_plato_id',v_old,'changed',false);
  end if;
  select h.player_id,h.id into v_existing_player,v_existing_alias_id
    from public.plato_land_temp_player_id_history h where h.plato_id_normalized=v_normalized for update;
  if found and v_existing_player<>p_player_id then
    raise exception 'plato_id_already_linked' using errcode='23505';
  end if;

  update public.plato_land_temp_player_id_history set ended_at=now()
    where player_id=p_player_id and ended_at is null;
  if v_existing_alias_id is not null then
    update public.plato_land_temp_player_id_history
      set ended_at=null,changed_by=p_actor_id where id=v_existing_alias_id;
  else
    insert into public.plato_land_temp_player_id_history(player_id,plato_id,changed_by)
      values(p_player_id,v_new,p_actor_id);
  end if;
  update public.plato_land_temp_players set plato_id=v_new,updated_at=now() where id=p_player_id;
  insert into public.plato_land_temp_player_id_changes(player_id,old_plato_id,new_plato_id,changed_by,change_source)
    values(p_player_id,v_old,v_new,p_actor_id,p_change_source);
  return jsonb_build_object('player_id',p_player_id,'old_plato_id',v_old,'new_plato_id',v_new,'changed',true);
end;
$$;
revoke all on function public.plato_land_temp_change_player_id_internal(uuid,text,uuid,text)
  from public,anon,authenticated;

create function public.plato_land_temp_change_player_id(p_player_id uuid,p_new_plato_id text)
returns jsonb language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not exists(select 1 from public.user_roles u
    where u.user_id=(select auth.uid()) and u.role in ('owner','مالک کل')) then
    raise exception 'owner_required' using errcode='42501';
  end if;
  return public.plato_land_temp_change_player_id_internal(
    p_player_id,p_new_plato_id,auth.uid(),'owner_panel');
end;
$$;
revoke all on function public.plato_land_temp_change_player_id(uuid,text) from public,anon,authenticated;
grant execute on function public.plato_land_temp_change_player_id(uuid,text) to authenticated;

create function public.plato_land_temp_search_players(
  p_query text default null,p_offset integer default 0,p_limit integer default 25
) returns table(id uuid,plato_id text,plato_id_normalized text,
  first_seen_at timestamptz,last_seen_at timestamptz,total_count bigint)
language plpgsql stable security definer set search_path=''
as $$
declare v_query text:=lower(btrim(coalesce(p_query,'')));
begin
  if auth.uid() is null or not exists(select 1 from public.user_roles u
    where u.user_id=(select auth.uid()) and u.role in ('owner','مالک کل')) then
    raise exception 'owner_required' using errcode='42501';
  end if;
  if p_offset<0 or p_limit<1 or p_limit>100 then
    raise exception 'invalid_page' using errcode='22023';
  end if;
  return query
    select p.id,p.plato_id,p.plato_id_normalized,p.first_seen_at,p.last_seen_at,count(*) over()::bigint
    from public.plato_land_temp_players p
    where v_query='' or exists(select 1 from public.plato_land_temp_player_id_history h
      where h.player_id=p.id and position(v_query in h.plato_id_normalized)>0)
    order by p.plato_id_normalized limit p_limit offset p_offset;
end;
$$;
revoke all on function public.plato_land_temp_search_players(text,integer,integer) from public,anon,authenticated;
grant execute on function public.plato_land_temp_search_players(text,integer,integer) to authenticated;

-- Keep future registration writes under either an old or current alias on the same UUID.
create or replace function public.plato_land_temp_upsert_player(p_plato_id text)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid; v_plato text:=btrim(coalesce(p_plato_id,'')); v_normalized text;
begin
  if length(v_plato)<2 or length(v_plato)>80 then return null; end if;
  v_normalized:=lower(v_plato);
  select h.player_id into v_id from public.plato_land_temp_player_id_history h
    where h.plato_id_normalized=v_normalized;
  if found then
    update public.plato_land_temp_players set last_seen_at=now(),updated_at=now() where id=v_id;
    return v_id;
  end if;
  insert into public.plato_land_temp_players(plato_id) values(v_plato)
    on conflict(plato_id_normalized) do update set last_seen_at=now(),updated_at=now()
    returning id into v_id;
  insert into public.plato_land_temp_player_id_history(player_id,plato_id) values(v_id,v_plato)
    on conflict(plato_id_normalized) do nothing;
  if not exists(select 1 from public.plato_land_temp_player_id_history h
      where h.plato_id_normalized=v_normalized and h.player_id=v_id) then
    raise exception 'plato_id_already_linked' using errcode='23505';
  end if;
  return v_id;
end;
$$;
revoke all on function public.plato_land_temp_upsert_player(text) from public,anon,authenticated;

-- Resolve historic match IDs and future results through the alias table.
create or replace view public.plato_land_temp_player_match_feed
with (security_invoker=true) as
with source_results as (
  select 'series4'::text event_key,'group:'||r.match_id match_key,'group'::text stage,r.group_name,r.match_date,
    r.player_a_plato_id plato_a,r.player_b_plato_id plato_b,r.score_a::integer points_a,r.score_b::integer points_b,
    r.result_status,r.updated_at played_at
  from public.plato_land_series4_group_match_results r where r.event_key='series4'
  union all
  select 'series4','knockout:'||k.match_key,k.stage,null::text,null::date,k.plato_a,k.plato_b,k.points_a,k.points_b,
    case when k.points_a is null then 'pending' else 'completed' end,h.saved_at
  from public.plato_land_temp_series4_knockout_results() k
  left join public.plato_land_series4_knockout_scores s on s.match_id=k.match_key
  left join public.plato_land_series4_knockout_score_history h on (h.match_id,h.version)=(s.match_id,s.version)
  union all
  select 'series4','cutoff:1','cutoff_playoff',null::text,null::date,p.player_a,p.player_b,p.score_a,p.score_b,'completed',p.saved_at
  from public.plato_land_series4_cutoff_playoff p
  union all
  select 'series3','knockout:'||r.match_id,
    case r.stage_key when 'quarterfinals' then 'quarter' when 'semifinals' then 'semi'
      when 'thirdPlace' then 'third_place' else r.stage_key end,
    null::text,null::date,r.player_a_plato_id,r.player_b_plato_id,r.score_a::integer,r.score_b::integer,
    r.result_status,r.updated_at
  from public.plato_land_series3_knockout_match_results r where r.event_key='series3'
  union all
  select 'series3','cutoff:1','cutoff_playoff',null::text,null::date,p.player_a_plato_id,p.player_b_plato_id,
    p.score_a,p.score_b,p.result_status,p.updated_at
  from public.plato_land_series3_third_place_playoff p where p.event_key='series3'
  union all
  select * from public.plato_land_temp_friday_individual_results()
)
select id::text id,event_key,game_type_key,source_match_key,stage,group_name,match_date,
  player_a_id,player_a_plato_id,player_b_id,player_b_plato_id,score_a,score_b,winner_player_id,result_status,played_at
from public.plato_land_temp_player_matches
where event_key not in ('series4','black_friday') and not exists(
  select 1 from source_results r where r.event_key=plato_land_temp_player_matches.event_key
  and (r.match_key=plato_land_temp_player_matches.source_match_key or
    (r.match_key='knockout:'||plato_land_temp_player_matches.source_match_key and r.stage=plato_land_temp_player_matches.stage)))
union all
select r.event_key||':'||r.match_key,r.event_key,e.game_type_key,r.match_key,r.stage,r.group_name,r.match_date,
  a.player_id,r.plato_a,b.player_id,r.plato_b,r.points_a,r.points_b,
  case when r.result_status='completed' and r.points_a>r.points_b then a.player_id
    when r.result_status='completed' and r.points_b>r.points_a then b.player_id end,
  r.result_status,case when r.result_status<>'pending' then r.played_at end
from source_results r
join public.plato_land_temp_events e using(event_key)
join public.plato_land_temp_player_id_history a on a.plato_id_normalized=lower(btrim(r.plato_a))
join public.plato_land_temp_player_id_history b on b.plato_id_normalized=lower(btrim(r.plato_b));
revoke all on public.plato_land_temp_player_match_feed from public,anon,authenticated;
grant select on public.plato_land_temp_player_match_feed to authenticated;

create or replace function public.plato_land_temp_player_team_results(p_player_id uuid)
returns table(event_key text,game_type_key text,slot integer,team_name text,opponent_name text,result text)
language sql stable security definer set search_path='' as $$
select e.event_key,e.game_type_key,m.slot,t.name team_name,o.name opponent_name,
  case when m.winner=t.id then 'won' when m.winner=o.id then 'lost' else 'pending' end result
from public.plato_land_black_friday_matches m
cross join lateral(values(m.team_a,m.team_b),(m.team_b,m.team_a)) sides(team_id,opponent_id)
join public.plato_land_black_friday_teams t on t.id=sides.team_id
join public.plato_land_black_friday_teams o on o.id=sides.opponent_id
cross join lateral(values(t.player_a),(t.player_b)) members(registration_id)
join public.plato_land_black_friday_registration_requests r on r.id=members.registration_id
join public.plato_land_temp_player_id_history h on h.plato_id_normalized=r.plato_id_normalized
join public.plato_land_temp_players p on p.id=h.player_id
join public.plato_land_temp_events e on e.event_key='black_friday'
where p.id=p_player_id and exists(select 1 from public.user_roles u
  where u.user_id=(select auth.uid()) and u.role in ('owner','مالک کل'));
$$;
revoke all on function public.plato_land_temp_player_team_results(uuid) from public,anon,authenticated;
grant execute on function public.plato_land_temp_player_team_results(uuid) to authenticated;

-- Preserve suspension history associated with any ID the player has used.
create or replace function public.plato_land_temp_player_suspension_history(p_player_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare history jsonb;
begin
  if auth.uid() is null or not exists(select 1 from public.user_roles u
    where u.user_id=(select auth.uid()) and u.role in ('owner','مالک کل')) then
    raise exception 'owner_required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',r.id,'plato_id',r.plato_id,'reason',r.reason,'created_at',r.created_at,
    'source_name',origin.series_name,
    'status',case when r.record_status='lifted' then 'lifted'
      when cardinality(effective.ids)=2 and not exists(select 1 from public.plato_land_league_series s
        where s.id=any(effective.ids) and s.lifecycle_status not in ('completed','archived')) then 'completed'
      else r.record_status end,
    'issued_targets',array(select s.series_name from public.plato_land_suspension_target_assignments a
      join public.plato_land_league_series s on s.id=a.target_series_id
      where a.suspension_record_id=r.id order by a.target_position),
    'current_targets',array(select s.series_name from unnest(effective.ids) with ordinality target(id,position)
      join public.plato_land_league_series s on s.id=target.id order by target.position),
    'events',coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'type',e.event_type,
      'reason',e.reason,'occurred_at',e.occurred_at) order by e.occurred_at,e.id)
      from public.plato_land_suspension_events e where e.suspension_record_id=r.id),'[]'::jsonb)
  ) order by r.created_at desc,r.id desc),'[]'::jsonb)
  into history
  from public.plato_land_temp_players p
  join public.plato_land_temp_player_id_history h on h.player_id=p.id
  join public.plato_land_suspension_records r on r.plato_id_normalized=h.plato_id_normalized
  left join public.plato_land_league_series origin on origin.id=r.source_series_id
  cross join lateral(select case when r.record_status='active'
    then private.plato_land_suspension_targets(r.source_series_id) else '{}'::uuid[] end as ids) effective
  where p.id=p_player_id;
  return history;
end;
$$;
revoke all on function public.plato_land_temp_player_suspension_history(uuid) from public,anon,authenticated;
grant execute on function public.plato_land_temp_player_suspension_history(uuid) to authenticated;

-- Apply the exact, user-approved identity changes; no registration or result rows are rewritten.
do $$
declare v_player_id uuid;
begin
  select id into strict v_player_id from public.plato_land_temp_players where plato_id_normalized='lleiila';
  perform public.plato_land_temp_change_player_id_internal(
    v_player_id,'LEiL4',null,'PLATO-PLAYER-ID-CHANGE-20261203');
  select id into strict v_player_id from public.plato_land_temp_players where plato_id_normalized='0sahraa0';
  -- Keep the exact approved historical spelling even though the original bank row was lowercase.
  update public.plato_land_temp_player_id_history set plato_id='0Sahraa0'
    where player_id=v_player_id and plato_id_normalized='0sahraa0';
  update public.plato_land_temp_players set plato_id='0Sahraa0' where id=v_player_id;
  perform public.plato_land_temp_change_player_id_internal(
    v_player_id,'Shey60',null,'PLATO-PLAYER-ID-CHANGE-20261203');
end;
$$;

commit;

