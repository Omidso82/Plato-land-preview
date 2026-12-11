begin;

-- Resolve the currently valid first- and second-place qualifiers from the official
-- Series 4 fixtures. A two-player statistical tie uses the recorded head-to-head;
-- unresolved or larger ties retain shared rank and are not silently promoted.
create or replace function public.series4_current_qualifiers()
returns table(group_name text, qualifier_position integer, plato_id text)
language sql stable security definer set search_path=''
as $$
  with roster as (
    select g.value->>'name' as group_name, p.value->>'plato_id' as plato_id
    from public.plato_land_series4_seeding_draws d
    cross join lateral jsonb_array_elements(d.groups_snapshot) g(value)
    cross join lateral jsonb_array_elements(g.value->'players') p(value)
    where d.event_key='series4'
  ), stats as (
    select r.group_name,r.plato_id,
      coalesce(sum(case when f.result_status='completed' and
        ((f.player_a_plato_id=r.plato_id and f.score_a>f.score_b) or
         (f.player_b_plato_id=r.plato_id and f.score_b>f.score_a)) then 3 else 0 end),0)::integer as points,
      coalesce(sum(case when f.result_status='completed' and f.player_a_plato_id=r.plato_id then f.score_a-f.score_b
        when f.result_status='completed' and f.player_b_plato_id=r.plato_id then f.score_b-f.score_a else 0 end),0)::integer as diff,
      coalesce(sum(case when f.result_status='completed' and f.player_a_plato_id=r.plato_id then f.score_a
        when f.result_status='completed' and f.player_b_plato_id=r.plato_id then f.score_b else 0 end),0)::integer as sets_for
    from roster r left join public.plato_land_series4_group_match_results f
      on f.event_key='series4' and f.group_name=r.group_name and r.plato_id in (f.player_a_plato_id,f.player_b_plato_id)
    group by r.group_name,r.plato_id
  ), ranked as (
    select s.*,rank() over(partition by s.group_name order by s.points desc,s.diff desc,s.sets_for desc) as base_rank,
      count(*) over(partition by s.group_name,s.points,s.diff,s.sets_for) as tie_size
    from stats s
  ), tie_resolution as (
    select r.group_name,r.plato_id,
      r.base_rank,r.tie_size,
      exists(
        select 1 from ranked other join public.plato_land_series4_group_match_results f
          on f.event_key='series4' and f.group_name=r.group_name and f.result_status='completed'
          and ((f.player_a_plato_id=r.plato_id and f.player_b_plato_id=other.plato_id and f.score_a>f.score_b)
            or (f.player_b_plato_id=r.plato_id and f.player_a_plato_id=other.plato_id and f.score_b>f.score_a))
        where other.group_name=r.group_name and other.plato_id<>r.plato_id
          and other.points=r.points and other.diff=r.diff and other.sets_for=r.sets_for
      ) as head_to_head_winner
    from ranked r
  )
  select t.group_name,
    case when t.tie_size=2 and t.head_to_head_winner then t.base_rank
      when t.tie_size=2 and exists(
        select 1 from tie_resolution winner where winner.group_name=t.group_name
          and winner.base_rank=t.base_rank and winner.plato_id<>t.plato_id and winner.head_to_head_winner
      ) then t.base_rank+1
      else t.base_rank end::integer,
    t.plato_id
  from tie_resolution t;
$$;
revoke all on function public.series4_current_qualifiers() from public,anon,authenticated;

create or replace function public.series4_owner_save_knockout_slots(p_bracket jsonb)
returns void language plpgsql security definer set search_path=''
as $$
declare
  saved_groups jsonb;
  versions jsonb;
  actual_groups integer;
  seen_slots integer;
begin
  perform public.series4_assert_registration_owner();
  select groups_snapshot into strict saved_groups
  from public.plato_land_series4_seeding_draws where event_key='series4' for share;
  if jsonb_array_length(saved_groups)<>8 or exists(
    select 1 from jsonb_array_elements(saved_groups) g
    where g.value->>'name' not in ('A','B','C','D','E','F','G','H')
      or jsonb_array_length(g.value->'players')<>4
  ) then raise exception 'Series 4 requires exactly groups A-H with four players each'; end if;
  select count(distinct group_name) into actual_groups
  from public.plato_land_series4_group_match_results where group_name in ('A','B','C','D','E','F','G','H');
  if actual_groups<>8 or (select count(*) from public.plato_land_series4_group_match_results)<>48
     or exists(select 1 from public.plato_land_series4_group_match_results where group_name not in ('A','B','C','D','E','F','G','H'))
     or exists(select 1 from public.plato_land_series4_group_match_results group by group_name having count(*)<>6) then
    raise exception 'The official 48-match group schedule is not ready';
  end if;
  if p_bracket->>'mode' is distinct from 'pre_draw_slots'
     or jsonb_typeof(p_bracket->'firstRound') is distinct from 'array'
     or jsonb_array_length(p_bracket->'firstRound')<>8
     or jsonb_typeof(p_bracket->'laterRounds') is distinct from 'array'
     or jsonb_array_length(p_bracket->'laterRounds')<>3
     or jsonb_typeof(p_bracket->'thirdPlace') is distinct from 'object' then
    raise exception 'Invalid 16-player Series 4 bracket shape';
  end if;
  select count(distinct slot->>'plato_id') into seen_slots
  from jsonb_array_elements(p_bracket->'firstRound') m
  cross join lateral (values(m.value->'a'),(m.value->'b')) e(slot);
  if seen_slots<>16 or exists(
    select 1 from jsonb_array_elements(p_bracket->'firstRound') with ordinality m(value,n)
    where m.value->>'id' is distinct from format('R16-%s',m.n)
      or m.value->'a'->>'group' is null or m.value->'b'->>'group' is null
      or m.value->'a'->>'rank' not in ('1','2') or m.value->'b'->>'rank' not in ('1','2')
      or m.value->'a'->>'plato_id' is distinct from (m.value->'a'->>'group')||(m.value->'a'->>'rank')
      or m.value->'b'->>'plato_id' is distinct from (m.value->'b'->>'group')||(m.value->'b'->>'rank')
      or m.value->'a'->>'label' is null or m.value->'b'->>'label' is null
      or m.value->'a'->>'group'=m.value->'b'->>'group'
      or m.value->'a'->>'group' not in ('A','B','C','D','E','F','G','H')
      or m.value->'b'->>'group' not in ('A','B','C','D','E','F','G','H')
  ) or exists(
    select 1 from (select slot->>'group' g,slot->>'rank' r,count(*) n
      from jsonb_array_elements(p_bracket->'firstRound') m
      cross join lateral (values(m.value->'a'),(m.value->'b')) e(slot)
      group by slot->>'group',slot->>'rank') c
    where c.n<>1
  ) then raise exception 'Invalid or repeated group placement slots'; end if;
  if jsonb_array_length(p_bracket->'laterRounds'->0)<>4
     or jsonb_array_length(p_bracket->'laterRounds'->1)<>2
     or jsonb_array_length(p_bracket->'laterRounds'->2)<>1
     or exists(
       select 1 from jsonb_array_elements(p_bracket->'laterRounds') with ordinality s(value,round_no)
       cross join lateral jsonb_array_elements(s.value) with ordinality m(value,n)
       where m.value->>'id' is distinct from format('R%s-%s',8/(1 << (s.round_no::integer-1)),m.n)
         or m.value->>'fromA' is distinct from format('R%s-%s',16/(1 << (s.round_no::integer-1)),m.n*2-1)
         or m.value->>'fromB' is distinct from format('R%s-%s',16/(1 << (s.round_no::integer-1)),m.n*2)
     ) or p_bracket->'thirdPlace' is distinct from jsonb_build_object('id','THIRD-1','fromA','R4-1','fromB','R4-2') then
    raise exception 'Invalid 15-match path';
  end if;
  select coalesce(jsonb_object_agg(match_id,version),'{}'::jsonb) into versions
  from public.plato_land_series4_group_match_results;
  insert into public.plato_land_series4_knockout_draw(bracket,group_versions,created_by)
  values(p_bracket,versions,auth.uid());
end;
$$;
revoke all on function public.series4_owner_save_knockout_slots(jsonb) from public,anon,authenticated;
grant execute on function public.series4_owner_save_knockout_slots(jsonb) to authenticated;

-- The first knockout score snapshots the now-final qualifier mapping and group
-- versions. Before that moment, correction of group results automatically changes
-- who occupies each pre-drawn slot without changing the bracket path.
create or replace function public.series4_owner_score_knockout_slots(
  p_match_id text,p_score_a integer,p_score_b integer,p_version integer
) returns integer language plpgsql security definer set search_path='' as $$
declare
  draw public.plato_land_series4_knockout_draw%rowtype;
  previous public.plato_land_series4_knockout_scores%rowtype;
  match jsonb;
  resolved jsonb;
  current_versions jsonb;
  resolved_count integer;
  next_version integer;
begin
  perform public.series4_assert_registration_owner();
  if p_score_a is null or p_score_b is null or p_score_a<0 or p_score_b<0 or greatest(p_score_a,p_score_b)<>5 or p_score_a=p_score_b then
    raise exception 'Knockout result must be a five-point win';
  end if;
  select * into strict draw from public.plato_land_series4_knockout_draw where singleton for update;
  if draw.bracket->>'mode' is distinct from 'pre_draw_slots' then raise exception 'Saved bracket is not a slot bracket'; end if;
  lock table public.plato_land_series4_group_match_results in share mode;
  if (select count(*) from public.plato_land_series4_group_match_results where event_key='series4')<>48
     or exists(select 1 from public.plato_land_series4_group_match_results where event_key='series4' and result_status='pending') then
    raise exception 'The group stage is not complete';
  end if;
  select coalesce(jsonb_object_agg(match_id,version),'{}'::jsonb) into current_versions
    from public.plato_land_series4_group_match_results where event_key='series4';
  resolved:=draw.bracket->'resolvedSlots';
  if resolved is null then
    select jsonb_object_agg(group_name||qualifier_position::text,plato_id),count(*) into resolved,resolved_count
      from public.series4_current_qualifiers() where qualifier_position in (1,2);
    if resolved_count<>16 or (select count(distinct key) from jsonb_each(resolved))<>16 then
      raise exception 'Group ranks 1 and 2 are unresolved';
    end if;
    update public.plato_land_series4_knockout_draw
      set bracket=jsonb_set(bracket,'{resolvedSlots}',resolved),group_versions=current_versions
      where singleton returning * into draw;
  elsif draw.group_versions is distinct from current_versions then
    raise exception 'Group results changed after knockout scoring began';
  end if;

  select item into match from jsonb_array_elements(draw.bracket->'firstRound') item where item->>'id'=p_match_id;
  if not found then
    select item into match from (
      select jsonb_array_elements(stage) as item from jsonb_array_elements(draw.bracket->'laterRounds') stage
    ) m where item->>'id'=p_match_id;
    if not found or (select count(*) from public.plato_land_series4_knockout_scores
      where match_id in (match->>'fromA',match->>'fromB'))<>2 then
      raise exception 'Both preceding matches must be scored';
    end if;
  end if;
  select * into previous from public.plato_land_series4_knockout_scores where match_id=p_match_id;
  if p_version is distinct from coalesce(previous.version,0) then raise exception 'Score version changed'; end if;
  if previous.version is not null and (previous.score_a>previous.score_b)<>(p_score_a>p_score_b)
     and exists(
       select 1 from (select jsonb_array_elements(stage) as item from jsonb_array_elements(draw.bracket->'laterRounds') stage) m
       join public.plato_land_series4_knockout_scores s on s.match_id=item->>'id'
       where p_match_id in (item->>'fromA',item->>'fromB')
     ) then raise exception 'A downstream result already depends on this winner'; end if;
  next_version:=coalesce(previous.version,0)+1;
  insert into public.plato_land_series4_knockout_scores(match_id,score_a,score_b,version)
    values(p_match_id,p_score_a,p_score_b,next_version)
    on conflict(match_id) do update set score_a=excluded.score_a,score_b=excluded.score_b,version=excluded.version;
  insert into public.plato_land_series4_knockout_score_history(match_id,version,score_a,score_b,saved_by)
    values(p_match_id,next_version,p_score_a,p_score_b,auth.uid());
  return next_version;
end;
$$;
revoke all on function public.series4_owner_score_knockout_slots(text,integer,integer,integer) from public,anon,authenticated;
grant execute on function public.series4_owner_score_knockout_slots(text,integer,integer,integer) to authenticated;

-- Pre-drawn 16-slot path has four rounds and exactly 15 matches, with no third-place stage.
create or replace function public.series4_owner_save_knockout_schedule(p_dates jsonb,p_version integer)
returns integer language plpgsql security definer set search_path='' as $$
declare
  allowed text[];
  stage text;
  stage_date date;
  previous_date date;
  current_version integer;
  draw public.plato_land_series4_knockout_draw%rowtype;
begin
  perform public.series4_assert_registration_owner();
  select * into strict draw from public.plato_land_series4_knockout_draw where singleton for share;
  if draw.bracket->>'mode'='pre_draw_slots' then allowed:=array['R16','R8','R4','R2'];
  else allowed:=array['R32','R16','R8','R4','R2','THIRD']; end if;
  if jsonb_typeof(p_dates) is distinct from 'object'
     or exists(select 1 from jsonb_object_keys(p_dates) k where not(k=any(allowed))) then
    raise exception 'Invalid knockout stages';
  end if;
  foreach stage in array allowed loop
    if not (p_dates ? stage) then continue; end if;
    if coalesce(p_dates->>stage,'') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Invalid knockout date'; end if;
    stage_date:=(p_dates->>stage)::date;
    if stage_date<previous_date then raise exception 'Knockout stages must follow chronological order'; end if;
    previous_date:=stage_date;
  end loop;
  select version into current_version from public.plato_land_series4_knockout_schedule where singleton;
  if p_version is distinct from coalesce(current_version,0) then raise exception 'Schedule version changed'; end if;
  insert into public.plato_land_series4_knockout_schedule(dates,version) values(p_dates,p_version+1)
  on conflict(singleton) do update set dates=excluded.dates,version=excluded.version
  returning version into current_version;
  return current_version;
end;
$$;
revoke all on function public.series4_owner_save_knockout_schedule(jsonb,integer) from public,anon,authenticated;
grant execute on function public.series4_owner_save_knockout_schedule(jsonb,integer) to authenticated;

-- Lock group result corrections only after a knockout score exists. Corrections
-- before scoring automatically change the qualifier-to-slot projection without redrawing.
create or replace function public.series4_group_result_before_update()
returns trigger language plpgsql set search_path=''
as $$
begin
  if exists(select 1 from public.plato_land_series4_knockout_scores) then
    raise exception 'Group results cannot change after knockout scoring begins';
  end if;
  if new.match_id<>old.match_id or new.event_key<>old.event_key or new.match_date<>old.match_date
    or new.round_no<>old.round_no or new.group_name<>old.group_name or new.match_no<>old.match_no
    or new.player_a_registration_id<>old.player_a_registration_id or new.player_a_plato_id<>old.player_a_plato_id
    or new.player_b_registration_id<>old.player_b_registration_id or new.player_b_plato_id<>old.player_b_plato_id then
    raise exception 'Fixture identity and participants are immutable';
  end if;
  new.version:=old.version+1;new.updated_at:=now();new.updated_by:=auth.uid();
  return new;
end;
$$;

-- Public-safe snapshot: exposes only the started event, group Plato IDs,
-- fixtures, the saved path, scores, and schedule. Private registration fields stay hidden.
create or replace function public.plato_temp_public_series4_active()
returns jsonb language sql stable security definer set search_path=''
as $$
  select jsonb_build_object(
    'active',true,
    'groups',(select coalesce(jsonb_agg(jsonb_build_object(
      'name',g.value->>'name',
      'players',(select coalesce(jsonb_agg(jsonb_build_object('plato_id',p.value->>'plato_id') order by p.ordinality),'[]'::jsonb)
        from jsonb_array_elements(g.value->'players') with ordinality p(value,ordinality))
    ) order by g.ordinality),'[]'::jsonb)
      from public.plato_land_series4_seeding_draws d
      cross join lateral jsonb_array_elements(d.groups_snapshot) with ordinality g(value,ordinality)
      where d.event_key='series4'),
    'fixtures',(select coalesce(jsonb_agg(jsonb_build_object(
      'match_id',f.match_id,'match_date',f.match_date,'round_no',f.round_no,'group_name',f.group_name,'match_no',f.match_no,
      'player_a_plato_id',f.player_a_plato_id,'player_b_plato_id',f.player_b_plato_id,
      'result_status',f.result_status,'score_a',f.score_a,'score_b',f.score_b,'updated_at',f.updated_at
    ) order by f.match_date,f.group_name,f.match_no),'[]'::jsonb)
      from public.plato_land_series4_group_match_results f where f.event_key='series4'),
    'bracket',(select d.bracket from public.plato_land_series4_knockout_draw d where d.singleton),
    'scores',(select coalesce(jsonb_agg(jsonb_build_object('match_id',s.match_id,'score_a',s.score_a,'score_b',s.score_b) order by s.match_id),'[]'::jsonb)
      from public.plato_land_series4_knockout_scores s),
    'schedule',(select case when s.singleton then jsonb_build_object('dates',s.dates) end from public.plato_land_series4_knockout_schedule s where s.singleton)
  )
  where exists(select 1 from public.plato_land_league_series s
    join public.plato_land_series4_registration_settings r on r.singleton
    where s.series_number=4 and s.league_code='official_backgammon'
      and s.lifecycle_status='started' and r.public_enabled);
$$;
revoke all on function public.plato_temp_public_series4_active() from public;
grant execute on function public.plato_temp_public_series4_active() to anon,authenticated;

commit;
