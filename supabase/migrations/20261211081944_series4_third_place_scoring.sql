-- Series 4 retains its saved 15-match route and adds scoring for the existing
-- THIRD-1 record, whose participants are the two semifinal losers. No tables,
-- stored draw pairings, match IDs, or tournament rows are changed here.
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
  if p_score_a is null or p_score_b is null or p_score_a<0 or p_score_b<0
     or greatest(p_score_a,p_score_b)<>5 or p_score_a=p_score_b then
    raise exception 'Knockout result must be a five-point win';
  end if;
  select * into strict draw from public.plato_land_series4_knockout_draw where singleton for update;
  if draw.bracket->>'mode' is distinct from 'pre_draw_slots' then
    raise exception 'Saved bracket is not a slot bracket';
  end if;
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
      union all select draw.bracket->'thirdPlace' as item
    ) m where item->>'id'=p_match_id;
    if not found then raise exception 'Unknown knockout match'; end if;
    if (select count(*) from public.plato_land_series4_knockout_scores
      where match_id in (match->>'fromA',match->>'fromB'))<>2 then
      raise exception 'Both preceding matches must be scored';
    end if;
  end if;

  select * into previous from public.plato_land_series4_knockout_scores where match_id=p_match_id;
  if p_version is distinct from coalesce(previous.version,0) then raise exception 'Score version changed'; end if;
  if previous.version is not null and (previous.score_a>previous.score_b)<>(p_score_a>p_score_b)
     and (
       exists(
         select 1 from (select jsonb_array_elements(stage) as item from jsonb_array_elements(draw.bracket->'laterRounds') stage) m
         join public.plato_land_series4_knockout_scores s on s.match_id=item->>'id'
         where p_match_id in (item->>'fromA',item->>'fromB')
       )
       or (p_match_id in (draw.bracket->'thirdPlace'->>'fromA',draw.bracket->'thirdPlace'->>'fromB')
         and exists(select 1 from public.plato_land_series4_knockout_scores where match_id=draw.bracket->'thirdPlace'->>'id'))
     ) then
    raise exception 'A downstream result already depends on this winner';
  end if;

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
  if draw.bracket->>'mode'='pre_draw_slots' then allowed:=array['R16','R8','R4','THIRD','R2'];
  else allowed:=array['R32','R16','R8','R4','THIRD','R2']; end if;
  if jsonb_typeof(p_dates) is distinct from 'object'
     or exists(select 1 from jsonb_object_keys(p_dates) k where not(k=any(allowed))) then
    raise exception 'Invalid knockout stages';
  end if;
  foreach stage in array allowed loop
    if not (p_dates ? stage) then continue; end if;
    if coalesce(p_dates->>stage,'') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Invalid knockout date'; end if;
    stage_date:=(p_dates->>stage)::date;
    if previous_date is not null and stage_date<previous_date then raise exception 'Knockout stages must follow chronological order'; end if;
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
