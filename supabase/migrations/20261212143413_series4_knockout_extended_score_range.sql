-- R02: Series 4 knockout scores follow the approved 5–7 vs 0–4 rule.
-- Draft migration only; do not apply to a live database without separate approval.
begin;
alter table public.plato_land_series4_knockout_scores
  drop constraint if exists plato_land_series4_knockout_scores_check;
alter table public.plato_land_series4_knockout_scores
  add constraint series4_knockout_scores_valid_result check (
    (score_a between 5 and 7 and score_b between 0 and 4)
    or (score_b between 5 and 7 and score_a between 0 and 4)
  );
alter table public.plato_land_series4_knockout_score_history
  add constraint series4_knockout_score_history_valid_result check (
    (score_a between 5 and 7 and score_b between 0 and 4)
    or (score_b between 5 and 7 and score_a between 0 and 4)
  );

create or replace function public.series4_owner_score_knockout(p_match_id text,p_score_a integer,p_score_b integer,p_version integer)
returns integer language plpgsql security definer set search_path='' as $$
declare
  draw public.plato_land_series4_knockout_draw%rowtype;
  previous public.plato_land_series4_knockout_scores%rowtype;
  match jsonb;
  next_version integer;
begin
  perform public.series4_assert_registration_owner();
  if p_score_a is null or p_score_b is null
     or not ((p_score_a between 5 and 7 and p_score_b between 0 and 4)
          or (p_score_b between 5 and 7 and p_score_a between 0 and 4)) then
    raise exception 'Knockout result must have a winner score of 5-7 and a loser score of 0-4' using errcode='22023';
  end if;
  select * into strict draw from public.plato_land_series4_knockout_draw where singleton for update;
  lock table public.plato_land_series4_group_match_results in share mode;
  if draw.group_versions is distinct from (
    select jsonb_object_agg(match_id,version) from public.plato_land_series4_group_match_results
  ) then raise exception 'Group results changed after the knockout draw'; end if;

  select item into match
  from jsonb_array_elements(draw.bracket->'firstRound') item where item->>'id'=p_match_id;
  if not found then
    select item into match from (
      select jsonb_array_elements(stage) as item from jsonb_array_elements(draw.bracket->'laterRounds') stage
      union all select draw.bracket->'thirdPlace'
    ) m where item->>'id'=p_match_id;
    if not found or (select count(*) from public.plato_land_series4_knockout_scores
      where match_id in (match->>'fromA',match->>'fromB'))<>2 then
      raise exception 'Both preceding matches must be scored';
    end if;
  end if;
  select * into previous from public.plato_land_series4_knockout_scores where match_id=p_match_id;
  if p_version is distinct from coalesce(previous.version,0) then raise exception 'Score version changed'; end if;
  if previous.version is not null and (previous.score_a>previous.score_b) <> (p_score_a>p_score_b)
     and exists (
       select 1 from (
         select jsonb_array_elements(stage) as item from jsonb_array_elements(draw.bracket->'laterRounds') stage
         union all select draw.bracket->'thirdPlace'
       ) m join public.plato_land_series4_knockout_scores s on s.match_id=item->>'id'
       where p_match_id in (item->>'fromA',item->>'fromB')
     ) then raise exception 'A downstream result already depends on this winner'; end if;

  next_version := coalesce(previous.version,0)+1;
  insert into public.plato_land_series4_knockout_scores(match_id,score_a,score_b,version)
  values(p_match_id,p_score_a,p_score_b,next_version)
  on conflict(match_id) do update set score_a=excluded.score_a,score_b=excluded.score_b,version=excluded.version;
  insert into public.plato_land_series4_knockout_score_history(match_id,version,score_a,score_b,saved_by)
  values(p_match_id,next_version,p_score_a,p_score_b,auth.uid());
  return next_version;
end;
$$;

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
  if p_score_a is null or p_score_b is null
     or not ((p_score_a between 5 and 7 and p_score_b between 0 and 4)
          or (p_score_b between 5 and 7 and p_score_a between 0 and 4)) then
    raise exception 'Knockout result must have a winner score of 5-7 and a loser score of 0-4' using errcode='22023';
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
revoke all on function public.series4_owner_score_knockout(text,integer,integer,integer) from public,anon,authenticated;
grant execute on function public.series4_owner_score_knockout(text,integer,integer,integer) to authenticated;
commit;
