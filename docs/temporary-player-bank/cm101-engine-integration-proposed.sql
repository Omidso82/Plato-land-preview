-- CM101 / Candidate, do not apply without SEC015 and central approval.
-- No writes to canonical tournament, registration, match, Rewards or legacy sources.
begin;
set local search_path = public, pg_catalog;
set local lock_timeout = '5s';

create or replace function private.cm101_bank_sync_engine()
returns void language plpgsql security definer set search_path = '' as $$
declare item record; candidate record; v_player uuid; v_seen uuid[]; v_game text; v_label text; v_event text; v_changed bigint;
begin
  perform pg_catalog.pg_advisory_xact_lock(101, 20261220);
  for item in
    select t.id,t.title,t.game_type
    from public.tournaments t
    where t.status in ('published','ongoing','completed') or exists(select 1 from public.registrations r where r.tournament_id=t.id)
    order by t.id
  loop
    -- Explicit links identify a canonical existing legacy event; never duplicate it.
    if exists(select 1 from private.p02_legacy_tournament_link l where l.tournament_id=item.id) then continue; end if;
    v_event := 'engine:' || item.id::text;
    select g.game_code,g.game_label into v_game,v_label
      from private.p02_league_game g
      where lower(btrim(item.game_type))=lower(btrim(g.game_code))
        or lower(btrim(item.game_type))=lower(btrim(g.game_label))
        or exists(select 1 from unnest(g.game_aliases) a where lower(btrim(a))=lower(btrim(item.game_type)))
      order by g.game_code limit 1;
    v_game:=coalesce(v_game,'engine-game:' || md5(lower(btrim(item.game_type))));
    v_label:=coalesce(v_label,left(btrim(item.game_type),80));
    insert into public.plato_land_temp_game_types(game_key,label,sort_order)
      values(v_game,v_label,100) on conflict(game_key) do nothing;
    insert into public.plato_land_temp_events(event_key,label,game_type_key,sort_order)
      values(v_event,item.title,v_game,100) on conflict(event_key) do update set label=excluded.label
      where plato_land_temp_events.label is distinct from excluded.label;
    select e.game_type_key into v_game from public.plato_land_temp_events e where e.event_key=v_event;
    v_seen := array[]::uuid[];
    for candidate in
      select case when r.registration_type='team' then m.id else r.id end source_id,
        case when r.registration_type='team' then m.plato_id else r.plato_id end plato_id,
        case when r.registration_type='team' then 'registration_members' else 'registrations' end source_table,
        case when r.is_reserve and r.status in ('approved','registered','pending') then r.status || '_reserve' else r.status end status,
        coalesce(m.created_at,r.created_at) registered_at
      from public.registrations r
      left join public.registration_members m on r.registration_type='team' and r.id=m.registration_id and r.tournament_id=m.tournament_id
      where r.tournament_id=item.id
        and length(btrim(case when r.registration_type='team' then m.plato_id else r.plato_id end)) between 2 and 80
      order by case r.status when 'approved' then 0 when 'registered' then 1 when 'pending' then 2 when 'withdrawn' then 3 else 4 end,
        r.is_reserve nulls first,r.created_at,r.id,m.id
    loop
      -- Resolve historical aliases before allowing the established registry helper to create a new identity.
      select h.player_id into v_player from public.plato_land_temp_player_id_history h where h.plato_id_normalized=lower(btrim(candidate.plato_id));
      if v_player is null then v_player := public.plato_land_temp_upsert_player(candidate.plato_id); end if;
      if v_player is null or v_player=any(v_seen) then continue; end if;
      v_seen:=array_append(v_seen,v_player);
      -- The same member source row can be legitimately replaced; retain its former player's entry without claiming it still represents that row.
      update public.plato_land_temp_player_entries
        set registration_id=null,registration_status='source_replaced',updated_at=now()
        where event_key=v_event and registration_id=candidate.source_id and player_id<>v_player;
      insert into public.plato_land_temp_player_entries(player_id,event_key,game_type_key,registration_id,registration_status,registered_at,source_table)
        values(v_player,v_event,v_game,candidate.source_id,candidate.status,candidate.registered_at,candidate.source_table)
      on conflict(event_key,player_id) do update set
        registration_id=excluded.registration_id,registration_status=excluded.registration_status,
        registered_at=least(plato_land_temp_player_entries.registered_at,excluded.registered_at),source_table=excluded.source_table,updated_at=now()
      where (plato_land_temp_player_entries.registration_id,plato_land_temp_player_entries.registration_status,plato_land_temp_player_entries.source_table)
        is distinct from (excluded.registration_id,excluded.registration_status,excluded.source_table);
      get diagnostics v_changed = row_count;
      if v_changed > 0 then update public.plato_land_temp_players set last_seen_at=now() where id=v_player; end if;
    end loop;
    update public.plato_land_temp_player_entries
      set registration_id=null,registration_status='source_unavailable',updated_at=now()
      where event_key=v_event and registration_id is not null and not (player_id=any(v_seen));
    -- Recover former members even if the replacement predated the first bank sync.
    for candidate in
      select h.before_member->>'plato_id' plato_id,(h.before_member->>'created_at')::timestamptz registered_at
      from private.p05_member_history h join public.registrations r on r.id=h.registration_id
      where r.tournament_id=item.id and length(btrim(h.before_member->>'plato_id')) between 2 and 80
      order by h.created_at,h.id
    loop
      select h.player_id into v_player from public.plato_land_temp_player_id_history h where h.plato_id_normalized=lower(btrim(candidate.plato_id));
      if v_player is null then v_player := public.plato_land_temp_upsert_player(candidate.plato_id); end if;
      if v_player is null or v_player=any(v_seen) then continue; end if;
      insert into public.plato_land_temp_player_entries(player_id,event_key,game_type_key,registration_id,registration_status,registered_at,source_table)
        values(v_player,v_event,v_game,null,'source_replaced',candidate.registered_at,'registration_members')
      on conflict(event_key,player_id) do update set registration_status='source_replaced',updated_at=now()
      where plato_land_temp_player_entries.registration_status='source_unavailable';
    end loop;
  end loop;
end $$;
revoke all on function private.cm101_bank_sync_engine() from public,anon,authenticated,service_role;

create or replace function public.plato_land_temp_sync_engine()
returns void language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null or not exists(select 1 from public.user_roles u
    where u.user_id=(select auth.uid()) and u.role in ('owner','مالک کل')) then
    raise exception 'owner_required' using errcode='42501';
  end if;
  perform private.cm101_bank_sync_engine();
end $$;
revoke all on function public.plato_land_temp_sync_engine() from public,anon,authenticated,service_role;
grant execute on function public.plato_land_temp_sync_engine() to authenticated;

-- One-time idempotent backfill at controlled installation.
select private.cm101_bank_sync_engine();

-- Match read only: return owner-authorized canonical sources, never copy or recalculate results.
create or replace function public.plato_land_temp_engine_match_results()
returns table(id text,event_key text,game_type_key text,source_match_key text,stage text,group_name text,match_date date,
 player_a_id uuid,player_a_plato_id text,player_b_id uuid,player_b_plato_id text,score_a integer,score_b integer,
 winner_player_id uuid,result_status text,played_at timestamptz)
language sql stable security definer set search_path='' as $$
with authorized as (
 select 1 where (auth.uid() is not null and exists(select 1 from public.user_roles u where u.user_id=(select auth.uid()) and u.role in ('owner','مالک کل')))
 or current_setting('role',true)='service_role' or session_user='service_role'
), engine as (
 select t.id,e.event_key,e.game_type_key from authorized
 cross join public.tournaments t join public.plato_land_temp_events e on e.event_key='engine:'||t.id::text
 where not exists(select 1 from private.p02_legacy_tournament_link l where l.tournament_id=t.id)
), groups as (
 select e.event_key,e.game_type_key,'group:'||m.id::text match_key,
 case when m.p03_playoff then 'cutoff_playoff' else 'group' end stage,m.p03_group_id group_name,
 (m.scheduled_at at time zone 'Asia/Tehran')::date match_date,r1.plato_id plato_a,r2.plato_id plato_b,
 m.player_one_score score_a,m.player_two_score score_b,
 case when m.winner_id=m.player_one_id then 1 when m.winner_id=m.player_two_id then 2 end winner_side,
 case when m.status='completed' and m.p03_outcome='double_no_show' then 'double_no_show'
      when m.status='completed' then 'completed' else 'pending' end result_status,
 case when m.status='completed' then m.updated_at end played_at,
 r1.registration_type='team' is_team,m.p05_team_legs legs
 from engine e join public.matches m on m.tournament_id=e.id
 join public.registrations r1 on r1.tournament_id=e.id and r1.player_id=m.player_one_id
 join public.registrations r2 on r2.tournament_id=e.id and r2.player_id=m.player_two_id
 where (m.p03_group_id is not null or m.p03_playoff)
 and m.status in ('scheduled','in_progress','completed','disputed')
 and r1.registration_type=r2.registration_type
), knocks as (
 select e.event_key,e.game_type_key,'knockout:'||(x.value->>'key') as match_key,
 case x.value->>'stage' when 'R32' then 'round32' when 'R16' then 'round16' when 'R8' then 'quarter' when 'R4' then 'semi' else x.value->>'stage' end stage,
 null::text group_name,((x.value->>'scheduled_at')::timestamptz at time zone 'Asia/Tehran')::date match_date,coalesce(a.slot->>'plato_id',r1.plato_id) plato_a,coalesce(b.slot->>'plato_id',r2.plato_id) plato_b,
 (x.value->>'score_one')::integer score_a,(x.value->>'score_two')::integer score_b,
 case when x.value->>'winner_registration_id'=a.slot->>'registration_id' then 1 when x.value->>'winner_registration_id'=b.slot->>'registration_id' then 2 end winner_side,
 case when x.value#>>'{p04_decision,kind}'='double_no_show' then 'double_no_show'
      when x.value->>'winner_registration_id' in (a.slot->>'registration_id',b.slot->>'registration_id') then 'completed' else 'pending' end result_status,
 case when x.value#>>'{p04_decision,kind}'='double_no_show' or x.value->>'winner_registration_id' in (a.slot->>'registration_id',b.slot->>'registration_id')
      then coalesce(history.recorded_at,(x.value->>'updated_at')::timestamptz) end played_at,
 r1.registration_type='team' is_team,x.value#>'{p04_decision,teamLegs}' legs
 from engine e join public.tournament_knockout_draws d on d.tournament_id=e.id
 cross join lateral jsonb_array_elements(d.draw->'matches') x(value)
 cross join lateral (select private.resolve_tournament_knockout_slot(x.value->'slot_one',d.draw->'matches') slot) a
 cross join lateral (select private.resolve_tournament_knockout_slot(x.value->'slot_two',d.draw->'matches') slot) b
 join public.registrations r1 on r1.tournament_id=e.id and r1.id::text=a.slot->>'registration_id'
 join public.registrations r2 on r2.tournament_id=e.id and r2.id::text=b.slot->>'registration_id'
 left join lateral (select max(h.created_at) recorded_at from public.tournament_knockout_result_history h
   where h.tournament_id=e.id and h.match_key=x.value->>'key') history on true
 where r1.registration_type=r2.registration_type
), canonical as (select * from groups union all select * from knocks), results as (
 select event_key,game_type_key,match_key,stage,group_name,match_date,plato_a,plato_b,score_a,score_b,winner_side,result_status,played_at
 from canonical where not is_team
 union all
 -- Only actual recorded member legs enter individual statistics; never duplicate team aggregates.
 select c.event_key,c.game_type_key,c.match_key||':leg:'||md5(lower(btrim(leg.value->>'first'))||':'||lower(btrim(leg.value->>'second'))),
 c.stage,c.group_name,c.match_date,leg.value->>'first',leg.value->>'second',
 (leg.value#>>'{scores,0}')::integer,(leg.value#>>'{scores,1}')::integer,
 case when leg.value->>'forfeitWinner'='0' then 1 when leg.value->>'forfeitWinner'='1' then 2
      when (leg.value#>>'{scores,0}')::integer>(leg.value#>>'{scores,1}')::integer then 1
      when (leg.value#>>'{scores,1}')::integer>(leg.value#>>'{scores,0}')::integer then 2 end,
 'completed',c.played_at
 from canonical c cross join lateral jsonb_array_elements(case when jsonb_typeof(c.legs)='array' then c.legs else '[]'::jsonb end) leg(value)
 where c.is_team and c.result_status='completed'
)
select r.event_key||':'||r.match_key,r.event_key,r.game_type_key,r.match_key,r.stage,r.group_name,r.match_date,
 a.player_id,r.plato_a,b.player_id,r.plato_b,r.score_a,r.score_b,
 case when r.result_status='completed' then case r.winner_side when 1 then a.player_id when 2 then b.player_id end end,
 r.result_status,r.played_at
from results r
join public.plato_land_temp_player_id_history a on a.plato_id_normalized=lower(btrim(r.plato_a))
join public.plato_land_temp_player_id_history b on b.plato_id_normalized=lower(btrim(r.plato_b))
where a.player_id<>b.player_id
$$;
revoke all on function public.plato_land_temp_engine_match_results() from public,anon,authenticated,service_role;
grant execute on function public.plato_land_temp_engine_match_results() to authenticated, service_role;
-- Keep existing legacy feed byte-for-byte, append disjoint UUID namespaced engine results.
create or replace view public.plato_land_temp_player_match_feed with (security_invoker=true) as
WITH source_results AS (
         SELECT 'series4'::text AS event_key,
            ('group:'::text || r.match_id) AS match_key,
            'group'::text AS stage,
            r.group_name,
            r.match_date,
            r.player_a_plato_id AS plato_a,
            r.player_b_plato_id AS plato_b,
            (r.score_a)::integer AS points_a,
            (r.score_b)::integer AS points_b,
            r.result_status,
            r.updated_at AS played_at
           FROM plato_land_series4_group_match_results r
          WHERE (r.event_key = 'series4'::text)
        UNION ALL
         SELECT 'series4'::text,
            ('knockout:'::text || k.match_key),
            k.stage,
            NULL::text AS text,
            NULL::date AS date,
            k.plato_a,
            k.plato_b,
            k.points_a,
            k.points_b,
                CASE
                    WHEN (k.points_a IS NULL) THEN 'pending'::text
                    ELSE 'completed'::text
                END AS "case",
            h.saved_at
           FROM ((plato_land_temp_series4_knockout_results() k(match_key, stage, plato_a, plato_b, points_a, points_b)
             LEFT JOIN plato_land_series4_knockout_scores s ON ((s.match_id = k.match_key)))
             LEFT JOIN plato_land_series4_knockout_score_history h ON (((h.match_id = s.match_id) AND (h.version = s.version))))
        UNION ALL
         SELECT 'series4'::text,
            'cutoff:1'::text,
            'cutoff_playoff'::text,
            NULL::text AS text,
            NULL::date AS date,
            p.player_a,
            p.player_b,
            p.score_a,
            p.score_b,
            'completed'::text,
            p.saved_at
           FROM plato_land_series4_cutoff_playoff p
        UNION ALL
         SELECT 'series3'::text,
            ('knockout:'::text || r.match_id),
                CASE r.stage_key
                    WHEN 'quarterfinals'::text THEN 'quarter'::text
                    WHEN 'semifinals'::text THEN 'semi'::text
                    WHEN 'thirdPlace'::text THEN 'third_place'::text
                    ELSE r.stage_key
                END AS stage_key,
            NULL::text AS text,
            NULL::date AS date,
            r.player_a_plato_id,
            r.player_b_plato_id,
            (r.score_a)::integer AS score_a,
            (r.score_b)::integer AS score_b,
            r.result_status,
            r.updated_at
           FROM plato_land_series3_knockout_match_results r
          WHERE (r.event_key = 'series3'::text)
        UNION ALL
         SELECT 'series3'::text,
            'cutoff:1'::text,
            'cutoff_playoff'::text,
            NULL::text AS text,
            NULL::date AS date,
            p.player_a_plato_id,
            p.player_b_plato_id,
            p.score_a,
            p.score_b,
            p.result_status,
            p.updated_at
           FROM plato_land_series3_third_place_playoff p
          WHERE (p.event_key = 'series3'::text)
        UNION ALL
         SELECT plato_land_temp_friday_individual_results.event_key,
            plato_land_temp_friday_individual_results.match_key,
            plato_land_temp_friday_individual_results.stage,
            plato_land_temp_friday_individual_results.group_name,
            plato_land_temp_friday_individual_results.match_date,
            plato_land_temp_friday_individual_results.plato_a,
            plato_land_temp_friday_individual_results.plato_b,
            plato_land_temp_friday_individual_results.points_a,
            plato_land_temp_friday_individual_results.points_b,
            plato_land_temp_friday_individual_results.result_status,
            plato_land_temp_friday_individual_results.played_at
           FROM plato_land_temp_friday_individual_results() plato_land_temp_friday_individual_results(event_key, match_key, stage, group_name, match_date, plato_a, plato_b, points_a, points_b, result_status, played_at)
        )
 SELECT (plato_land_temp_player_matches.id)::text AS id,
    plato_land_temp_player_matches.event_key,
    plato_land_temp_player_matches.game_type_key,
    plato_land_temp_player_matches.source_match_key,
    plato_land_temp_player_matches.stage,
    plato_land_temp_player_matches.group_name,
    plato_land_temp_player_matches.match_date,
    plato_land_temp_player_matches.player_a_id,
    plato_land_temp_player_matches.player_a_plato_id,
    plato_land_temp_player_matches.player_b_id,
    plato_land_temp_player_matches.player_b_plato_id,
    plato_land_temp_player_matches.score_a,
    plato_land_temp_player_matches.score_b,
    plato_land_temp_player_matches.winner_player_id,
    plato_land_temp_player_matches.result_status,
    plato_land_temp_player_matches.played_at
   FROM plato_land_temp_player_matches
  WHERE ((plato_land_temp_player_matches.event_key <> ALL (ARRAY['series4'::text, 'black_friday'::text])) AND (NOT (EXISTS ( SELECT 1
           FROM source_results r
          WHERE ((r.event_key = plato_land_temp_player_matches.event_key) AND ((r.match_key = plato_land_temp_player_matches.source_match_key) OR ((r.match_key = ('knockout:'::text || plato_land_temp_player_matches.source_match_key)) AND (r.stage = plato_land_temp_player_matches.stage))))))))
UNION ALL
 SELECT ((r.event_key || ':'::text) || r.match_key) AS id,
    r.event_key,
    e.game_type_key,
    r.match_key AS source_match_key,
    r.stage,
    r.group_name,
    r.match_date,
    a.player_id AS player_a_id,
    r.plato_a AS player_a_plato_id,
    b.player_id AS player_b_id,
    r.plato_b AS player_b_plato_id,
    r.points_a AS score_a,
    r.points_b AS score_b,
        CASE
            WHEN ((r.result_status = 'completed'::text) AND (r.points_a > r.points_b)) THEN a.player_id
            WHEN ((r.result_status = 'completed'::text) AND (r.points_b > r.points_a)) THEN b.player_id
            ELSE NULL::uuid
        END AS winner_player_id,
    r.result_status,
        CASE
            WHEN (r.result_status <> 'pending'::text) THEN r.played_at
            ELSE NULL::timestamp with time zone
        END AS played_at
   FROM (((source_results r
     JOIN plato_land_temp_events e USING (event_key))
     JOIN plato_land_temp_player_id_history a ON ((a.plato_id_normalized = lower(btrim(r.plato_a)))))
     JOIN plato_land_temp_player_id_history b ON ((b.plato_id_normalized = lower(btrim(r.plato_b)))))
union all select * from public.plato_land_temp_engine_match_results();

-- Stats are computed from the same authoritative feed used by the UI.
create or replace view public.plato_land_temp_player_event_stats with (security_invoker=true) as
select p.id player_id,p.plato_id,p.plato_id_normalized,e.event_key,
 count(m.id) filter(where m.result_status in ('completed','double_no_show')) games_played,
 count(m.id) filter(where m.result_status='completed' and m.winner_player_id=p.id) games_won,
 count(m.id) filter(where m.result_status='completed' and m.winner_player_id<>p.id) games_lost,
 count(m.id) filter(where m.result_status='pending') pending_matches,e.game_type_key
from public.plato_land_temp_players p join public.plato_land_temp_player_entries e on e.player_id=p.id
left join public.plato_land_temp_player_match_feed m on m.event_key=e.event_key and m.game_type_key=e.game_type_key and p.id in (m.player_a_id,m.player_b_id)
group by p.id,p.plato_id,p.plato_id_normalized,e.event_key,e.game_type_key;
commit;
