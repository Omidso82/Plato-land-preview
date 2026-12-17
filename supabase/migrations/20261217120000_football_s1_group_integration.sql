begin;

-- Both paths persist the same official bracket format and reuse its topology.
create function private.build_tournament_knockout_draw(v_roster jsonb[], p_shuffle boolean, p_third_place boolean)
returns jsonb language plpgsql volatile set search_path = ''
as $function$
declare
  v_preliminary_players jsonb[];
  v_byes jsonb[] := array[]::jsonb[];
  v_main_slots jsonb[] := array[]::jsonb[];
  v_next_slots jsonb[];
  v_matches jsonb[] := array[]::jsonb[];
  v_n integer;
  v_power integer := 1;
  v_preliminary integer;
  v_i integer;
  v_match_index integer;
  v_size integer;
  v_stage text;
  v_key text;
begin
  v_n := coalesce(cardinality(v_roster),0);
  if v_n < 2 then raise exception 'برای قرعه‌کشی دست‌کم دو بازیکن تأییدشده لازم است.' using errcode='22023'; end if;
  while v_power * 2 <= v_n loop v_power := v_power * 2; end loop;
  v_preliminary := v_n - v_power;
  v_preliminary_players := v_roster[1:(v_preliminary * 2)];

  for v_i in 1..v_preliminary loop
    v_key := 'PRE-' || v_i::text;
    v_matches := array_append(v_matches,jsonb_build_object(
      'key',v_key,'round',0,'stage','preliminary',
      'slot_one',v_preliminary_players[(v_i * 2) - 1],
      'slot_two',v_preliminary_players[v_i * 2],
      'score_one',null,'score_two',null,'winner_registration_id',null,
      'updated_at',null
    ));
    v_main_slots := array_append(v_main_slots,jsonb_build_object('source_match',v_key));
  end loop;
  if v_preliminary=0 then
    v_main_slots := v_roster;
  elsif v_preliminary * 2 < v_n then
    for v_i in (v_preliminary * 2 + 1)..v_n loop
      v_byes := array_append(v_byes,v_roster[v_i]);
      v_main_slots := array_append(v_main_slots,v_roster[v_i]);
    end loop;
  end if;
  if p_shuffle then
    select array_agg(slot order by gen_random_uuid()) into v_main_slots from unnest(v_main_slots) as slots(slot);
  end if;

  v_size := cardinality(v_main_slots);
  v_match_index := 0;
  while v_size > 1 loop
    v_match_index := v_match_index + 1;
    v_stage := case when v_size = 2 then 'final' else 'R' || v_size::text end;
    v_next_slots := array[]::jsonb[];
    for v_i in 1..(v_size / 2) loop
      v_key := upper(v_stage) || '-' || v_i::text;
      v_matches := array_append(v_matches,jsonb_build_object(
        'key',v_key,'round',v_match_index,'stage',v_stage,
        'slot_one',v_main_slots[(v_i * 2) - 1],'slot_two',v_main_slots[v_i * 2],
        'score_one',null,'score_two',null,'winner_registration_id',null,
        'updated_at',null
      ));
      v_next_slots := array_append(v_next_slots,jsonb_build_object('source_match',v_key));
    end loop;
    v_main_slots := v_next_slots;
    v_size := cardinality(v_main_slots);
  end loop;

  if p_third_place and (select count(*) from unnest(v_matches) as items(match_row) where match_row->>'stage'='R4')=2 then
    v_matches := array_append(v_matches,jsonb_build_object(
      'key','THIRD-PLACE','round',v_match_index,'stage','third_place',
      'slot_one',jsonb_build_object('source_match','R4-1','source_outcome','loser'),
      'slot_two',jsonb_build_object('source_match','R4-2','source_outcome','loser'),
      'score_one',null,'score_two',null,'winner_registration_id',null,
      'updated_at',null
    ));
  end if;

  return jsonb_build_object(
    'entrant_count',v_n,
    'main_round_size',v_power,
    'preliminary_count',v_preliminary,
    'bye_count',case when v_preliminary=0 then 0 else cardinality(v_byes) end,
    'bye_entrants',to_jsonb(v_byes),
    'matches',to_jsonb(v_matches)
  );
end;
$function$;
revoke all on function private.build_tournament_knockout_draw(jsonb[],boolean,boolean) from public, anon, authenticated;

create or replace function public.tournament_knockout_create_draw(p_tournament_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_tournament public.tournaments%rowtype;
  v_roster jsonb[];
  v_draw jsonb;
  v_mench boolean;
begin
  perform private.assert_tournament_knockout_manager(p_tournament_id);
  if p_tournament_id='a20caa80-e075-47e1-8441-a06778f49f70' then
    raise exception 'براکت فوتبال فقط از صعودکنندگان گروه ساخته می‌شود.' using errcode='22023';
  end if;
  select * into v_tournament from public.tournaments where id=p_tournament_id for update;
  if not found then raise exception 'مسابقه پیدا نشد.' using errcode='P0002'; end if;
  v_mench := (lower(btrim(coalesce(v_tournament.game_type,''))) like '%منچ%' or lower(coalesce(v_tournament.game_type,'')) ~ '(mench|ludo)');
  if v_tournament.status not in ('published','ongoing','completed') then
    raise exception 'قرعه‌کشی فقط برای مسابقهٔ منتشرشده یا در حال برگزاری مجاز است.' using errcode='22023';
  end if;
  if coalesce(v_tournament.registration_open,false)
     and (v_tournament.registration_ends_at is null or v_tournament.registration_ends_at > pg_catalog.now()) then
    raise exception 'تا بسته‌شدن ثبت‌نام، قرعه‌کشی مجاز نیست.' using errcode='22023';
  end if;
  if exists(select 1 from public.tournament_knockout_draws where tournament_id=p_tournament_id) then
    raise exception 'قرعهٔ قفل‌شده وجود دارد و قابل قرعه‌کشی مجدد نیست.' using errcode='23505';
  end if;

  select array_agg(jsonb_build_object(
    'registration_id',r.id,
    'display_name',coalesce(nullif(btrim(r.display_name),''),'بازیکن'),
    'plato_id',btrim(r.plato_id)
  ) order by gen_random_uuid())
  into v_roster
  from public.registrations r
  where r.tournament_id=p_tournament_id
    and r.status in ('approved','registered')
    and coalesce(r.is_reserve,false)=false
    and r.registration_type='individual'
    and nullif(btrim(r.plato_id),'') is not null;

  v_draw := private.build_tournament_knockout_draw(v_roster,true,v_mench);
  insert into public.tournament_knockout_draws(tournament_id,draw,locked_by)
  values(p_tournament_id,v_draw,auth.uid());
  return jsonb_build_object('locked',true,'revision',1,'draw',v_draw);
end;
$function$;
revoke all on function public.tournament_knockout_create_draw(uuid) from public, anon;
grant execute on function public.tournament_knockout_create_draw(uuid) to authenticated;

-- These restrictive policies combine with the existing permissive policies and
-- leave table grants and all other tournament IDs intact.
create policy football_s1_registration_insert on public.registrations
as restrictive for insert to authenticated with check (
  tournament_id <> 'a20caa80-e075-47e1-8441-a06778f49f70'
  or (status='pending' and registration_type='individual' and slot_count=1 and team_name is null)
);

create policy football_s1_snapshot_insert on public.competition_snapshots
as restrictive for insert to authenticated with check (tournament_id <> 'a20caa80-e075-47e1-8441-a06778f49f70');
create policy football_s1_snapshot_update on public.competition_snapshots
as restrictive for update to authenticated using (tournament_id <> 'a20caa80-e075-47e1-8441-a06778f49f70')
with check (tournament_id <> 'a20caa80-e075-47e1-8441-a06778f49f70');
create policy football_s1_snapshot_delete on public.competition_snapshots
as restrictive for delete to authenticated using (tournament_id <> 'a20caa80-e075-47e1-8441-a06778f49f70');

create function private.football_s1_fixtures(p_groups jsonb)
returns table(group_no bigint, home text, away text, match_key text)
language sql immutable set search_path=''
as $$
  select g.n, a.player->>'id', b.player->>'id',
    replace(jsonb_build_array(a.player->>'id', b.player->>'id')::text, ', ', ',')
  from jsonb_array_elements(p_groups) with ordinality as g(group_row,n)
  cross join lateral jsonb_array_elements(g.group_row->'players') with ordinality as a(player,n)
  cross join lateral jsonb_array_elements(g.group_row->'players') with ordinality as b(player,n)
  where a.n < b.n;
$$;
revoke all on function private.football_s1_fixtures(jsonb) from public, anon, authenticated;

-- The client projection and this authoritative check use the same criteria.
create function private.football_s1_rank(p_groups jsonb, p_results jsonb)
returns table(group_no bigint, player_id text, standing_rank bigint, played integer, won integer, lost integer, points integer)
language sql stable set search_path=''
as $$
  with fixtures as (
    select f.*, (p_results->f.match_key->>'home')::integer as goals_home,
      (p_results->f.match_key->>'away')::integer as goals_away
    from private.football_s1_fixtures(p_groups) f where p_results ? f.match_key
  ), sides as (
    select f.group_no, s.id, s.opponent, s.goals, s.conceded,
      case when s.goals>s.conceded then 3 when s.goals=s.conceded then 1 else 0 end as points
    from fixtures f cross join lateral (values
      (f.home,f.away,f.goals_home,f.goals_away),(f.away,f.home,f.goals_away,f.goals_home)
    ) s(id,opponent,goals,conceded)
  ), totals as (
    select g.n, player->>'id' as id,
      count(s.id)::integer as played, count(*) filter (where s.goals>s.conceded)::integer as won,
      count(*) filter (where s.goals<s.conceded)::integer as lost,
      coalesce(sum(s.points),0)::integer as points, coalesce(sum(s.goals),0) as goals,
      coalesce(sum(s.goals::bigint-s.conceded),0) as difference
    from jsonb_array_elements(p_groups) with ordinality g(group_row,n)
    cross join lateral jsonb_array_elements(g.group_row->'players') player
    left join sides s on s.group_no=g.n and s.id=player->>'id'
    group by g.n, player->>'id'
  ), with_head as (
    select a.*, coalesce((
      select sum(s.points) from sides s join totals b on b.n=a.n and b.id=s.opponent
      where s.group_no=a.n and s.id=a.id and (a.points,a.difference,a.goals)=(b.points,b.difference,b.goals)
    ),0) as head
    from totals a
  )
  select n,id,rank() over (partition by n order by points desc,difference desc,goals desc,head desc),
    played,won,lost,points from with_head;
$$;
revoke all on function private.football_s1_rank(jsonb,jsonb) from public, anon, authenticated;

create function public.football_s1_manage(
  p_action text, p_version timestamptz, p_payload jsonb default '{}'::jsonb
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_id constant uuid := 'a20caa80-e075-47e1-8441-a06778f49f70';
  v_t public.tournaments%rowtype;
  v_row public.competition_snapshots%rowtype;
  v_snapshot jsonb;
  v_groups jsonb;
  v_results jsonb;
  v_key text;
  v_roster jsonb[];
  v_eligible jsonb;
  v_group_count integer;
  v_now timestamptz;
begin
  if auth.uid() is null or not coalesce(private.can_manage_tournament_section(v_id,'groups'),false) then
    raise exception 'اجازه مدیریت گروه‌های فوتبال را ندارید.' using errcode='42501';
  end if;
  if p_action='bracket' then perform private.assert_tournament_knockout_manager(v_id); end if;
  select * into v_t from public.tournaments where id=v_id for update;
  if not found or v_t.status not in ('published','ongoing')
      or (v_t.registration_open and (v_t.registration_ends_at is null or v_t.registration_ends_at>clock_timestamp())) then
    raise exception 'ثبت‌نام باید بسته باشد.' using errcode='22023';
  end if;
  select * into v_row from public.competition_snapshots where tournament_id=v_id for update;
  if v_row.updated_at is distinct from p_version then
    raise exception 'نسخه قرعه تغییر کرده است. صفحه را تازه‌سازی کنید.' using errcode='40001';
  end if;
  if exists (select 1 from public.tournament_knockout_draws where tournament_id=v_id) then
    raise exception 'براکت رسمی فوتبال قفل شده است.' using errcode='22023';
  end if;
  v_snapshot := coalesce(v_row.snapshot,'{}');
  v_groups := coalesce(v_snapshot->'groups','[]');
  v_results := coalesce(v_snapshot->'footballResults','{}');
  if (not (v_snapshot ? 'footballResults') and coalesce(v_snapshot->'scores','{}') <> '{}'::jsonb)
      or coalesce(v_snapshot->'knockoutRounds','[]') <> '[]'::jsonb then
    raise exception 'ابتدا نتایج قدیمی فوتبال باید تطبیق داده شوند.' using errcode='22023';
  end if;

  if p_action in ('draw','bracket') and exists (
    select 1 from public.tournament_results where tournament_id=v_id
  ) then
    raise exception 'مسابقه نتیجه ثبت‌شده دارد.' using errcode='22023';
  end if;
  if p_action='draw' then
    if v_results <> '{}'::jsonb then
      raise exception 'قرعه دارای نتیجه قابل بازنویسی نیست.' using errcode='22023';
    end if;
    -- The tournament lock is also taken by the registration insertion guard.
    perform 1 from public.registrations where tournament_id=v_id for share;
    select coalesce(jsonb_object_agg(id::text,jsonb_build_object('id',id,'name',display_name,'platoId',plato_id)), '{}')
    into v_eligible from public.registrations where tournament_id=v_id and status in ('approved','registered')
      and not coalesce(is_reserve,false) and registration_type='individual' and nullif(btrim(plato_id),'') is not null;
    v_groups := p_payload->'groups';
    if jsonb_typeof(v_groups) is distinct from 'array' or jsonb_array_length(v_groups)=0 then
      raise exception 'گروه‌های قرعه معتبر نیستند.' using errcode='22023';
    end if;
    if exists (select 1 from jsonb_array_elements(v_groups) g
      where jsonb_typeof(g->'players') is distinct from 'array'
        or jsonb_array_length(g->'players') not between 2 and 4)
      or (select count(distinct g->>'name') from jsonb_array_elements(v_groups) g) <> jsonb_array_length(v_groups)
      or exists (
        select 1 from jsonb_array_elements(v_groups) g cross join lateral jsonb_array_elements(g->'players') p
        group by p->>'id' having p->>'id' is null or count(*)<>1 or not (v_eligible ? (p->>'id'))
      ) or (select count(*) from jsonb_each(v_eligible)) <> (
        select sum(jsonb_array_length(g->'players')) from jsonb_array_elements(v_groups) g
      ) then
      raise exception 'فهرست یا گروه‌بندی قرعه معتبر نیست.' using errcode='22023';
    end if;
    if jsonb_array_length(v_groups) <> (select (count(*)+3)/4 from jsonb_each(v_eligible))
      or (select max(n)-min(n) from (
        select jsonb_array_length(g->'players') as n from jsonb_array_elements(v_groups) g
      ) sizes)>1 then
      raise exception 'اندازه گروه‌ها متوازن نیست.' using errcode='22023';
    end if;
    select jsonb_agg(jsonb_build_object('name',g.value->>'name','players',(
      select jsonb_agg(v_eligible->(p.value->>'id') order by p.n)
      from jsonb_array_elements(g.value->'players') with ordinality p(value,n)
    )) order by g.n) into v_groups from jsonb_array_elements(v_groups) with ordinality g(value,n);
    v_snapshot := v_snapshot || jsonb_build_object('groups',v_groups,'drawReady',true,
      'footballResults','{}'::jsonb,'footballSeeds',coalesce(p_payload->'footballSeeds','{}'));
  elsif p_action='result' then
    v_key := p_payload->>'matchKey';
    if not exists (select 1 from private.football_s1_fixtures(v_groups) f where f.match_key=v_key)
       or coalesce(p_payload->>'home','') !~ '^[0-9]{1,9}$'
       or coalesce(p_payload->>'away','') !~ '^[0-9]{1,9}$' then
      raise exception 'بازی یا نتیجه معتبر نیست.' using errcode='22023';
    end if;
    v_results := v_results || jsonb_build_object(v_key,jsonb_build_object(
      'home',(p_payload->>'home')::integer,'away',(p_payload->>'away')::integer));
    v_snapshot := v_snapshot || jsonb_build_object('footballResults',v_results,'scores',(
      select jsonb_object_agg(player_id,jsonb_build_object('played',played,'won',won,'lost',lost,'points',points))
      from private.football_s1_rank(v_groups,v_results)
    ));
  elsif p_action='bracket' then
    v_group_count := jsonb_array_length(v_groups);
    if v_group_count=0 or exists (
      select 1 from private.football_s1_fixtures(v_groups) f where not (v_results ? f.match_key)
    ) or exists (
      select 1 from private.football_s1_rank(v_groups,v_results) r where r.standing_rank<=2
      group by r.group_no having count(*)<>2 or count(*) filter (where r.standing_rank=1)<>1
    ) then
      raise exception 'نتایج کامل یا دو صعودکننده قطعی هر گروه در دسترس نیستند.' using errcode='22023';
    end if;
    perform 1 from public.registrations where tournament_id=v_id for share;
    with qualified as (
      select r.*, row_number() over (partition by group_no order by standing_rank) as seed
      from private.football_s1_rank(v_groups,v_results) r where standing_rank<=2
    )
    select array_agg(jsonb_build_object('registration_id',a.id,'display_name',a.display_name,'plato_id',a.plato_id)
      order by case q.seed when 1 then 2*q.group_no-1 else 2*((q.group_no+v_group_count-2)%v_group_count+1) end)
    into v_roster from qualified q join public.registrations a on a.id::text=q.player_id
    where a.tournament_id=v_id and a.status in ('approved','registered') and not coalesce(a.is_reserve,false)
      and a.registration_type='individual' and nullif(btrim(a.plato_id),'') is not null;
    if coalesce(cardinality(v_roster),0)<>2*v_group_count then
      raise exception 'صلاحیت صعودکنندگان تغییر کرده است.' using errcode='22023';
    end if;
    insert into public.tournament_knockout_draws(tournament_id,draw,locked_by)
    values (v_id,private.build_tournament_knockout_draw(v_roster,false,true),auth.uid());
    v_snapshot := v_snapshot || '{"footballBracketLocked":true}'::jsonb;
  else
    raise exception 'عملیات فوتبال معتبر نیست.' using errcode='22023';
  end if;

  v_now := greatest(clock_timestamp(),v_row.updated_at+interval '1 microsecond');
  insert into public.competition_snapshots(tournament_id,snapshot,updated_by,updated_at)
  values(v_id,v_snapshot,auth.uid(),v_now)
  on conflict(tournament_id) do update set snapshot=excluded.snapshot,updated_by=excluded.updated_by,updated_at=excluded.updated_at
  returning updated_at into v_now;
  return jsonb_build_object('snapshot',v_snapshot,'updated_at',v_now);
end;
$$;
revoke all on function public.football_s1_manage(text,timestamptz,jsonb) from public, anon, authenticated;
grant execute on function public.football_s1_manage(text,timestamptz,jsonb) to authenticated;

commit;
