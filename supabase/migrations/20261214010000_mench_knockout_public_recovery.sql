-- Incremental recovery for the existing general knockout system.
-- No parallel draw storage is introduced; only the locked draw table is authoritative.
begin;

create or replace function private.resolve_tournament_knockout_slot(p_slot jsonb,p_matches jsonb)
returns jsonb language plpgsql immutable security definer set search_path = ''
as $function$
declare
  v_source jsonb;
  v_winner text;
  v_resolved jsonb;
begin
  if p_slot ? 'registration_id' then return p_slot; end if;
  if not (p_slot ? 'source_match') then return null; end if;
  select value into v_source from jsonb_array_elements(p_matches) as items(value)
  where value->>'key'=p_slot->>'source_match';
  if v_source is null then return null; end if;
  v_winner := v_source->>'winner_registration_id';
  if v_winner is null then return null; end if;
  v_resolved := private.resolve_tournament_knockout_slot(v_source->'slot_one',p_matches);
  if p_slot->>'source_outcome'='loser' then
    if v_resolved is not null and v_resolved->>'registration_id'<>v_winner then return v_resolved; end if;
  elsif v_resolved->>'registration_id'=v_winner then return v_resolved;
  end if;
  v_resolved := private.resolve_tournament_knockout_slot(v_source->'slot_two',p_matches);
  if p_slot->>'source_outcome'='loser' then
    if v_resolved is not null and v_resolved->>'registration_id'<>v_winner then return v_resolved; end if;
  elsif v_resolved->>'registration_id'=v_winner then return v_resolved;
  end if;
  return null;
end;
$function$;
revoke all on function private.resolve_tournament_knockout_slot(jsonb,jsonb) from public, anon, authenticated;
grant execute on function private.resolve_tournament_knockout_slot(jsonb,jsonb) to authenticated, service_role;

create or replace function public.tournament_knockout_create_draw(p_tournament_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_tournament public.tournaments%rowtype;
  v_roster jsonb[];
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
  v_draw jsonb;
  v_mench boolean;
begin
  perform private.assert_tournament_knockout_manager(p_tournament_id);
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
  select array_agg(slot order by gen_random_uuid()) into v_main_slots from unnest(v_main_slots) as slots(slot);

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

  if v_mench and (select count(*) from unnest(v_matches) as items(match_row) where match_row->>'stage'='R4')=2 then
    v_matches := array_append(v_matches,jsonb_build_object(
      'key','THIRD-PLACE','round',v_match_index,'stage','third_place',
      'slot_one',jsonb_build_object('source_match','R4-1','source_outcome','loser'),
      'slot_two',jsonb_build_object('source_match','R4-2','source_outcome','loser'),
      'score_one',null,'score_two',null,'winner_registration_id',null,
      'updated_at',null
    ));
  end if;

  v_draw := jsonb_build_object(
    'entrant_count',v_n,
    'main_round_size',v_power,
    'preliminary_count',v_preliminary,
    'bye_count',case when v_preliminary=0 then 0 else cardinality(v_byes) end,
    'bye_entrants',to_jsonb(v_byes),
    'matches',to_jsonb(v_matches)
  );
  insert into public.tournament_knockout_draws(tournament_id,draw,locked_by)
  values(p_tournament_id,v_draw,auth.uid());
  return jsonb_build_object('locked',true,'revision',1,'draw',v_draw);
end;
$function$;
revoke all on function public.tournament_knockout_create_draw(uuid) from public, anon;
grant execute on function public.tournament_knockout_create_draw(uuid) to authenticated;

create or replace function public.tournament_knockout_save_result(
  p_tournament_id uuid,p_match_key text,p_score_one integer,p_score_two integer,p_reason text default ''
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_draw public.tournament_knockout_draws%rowtype;
  v_match jsonb;
  v_one jsonb;
  v_two jsonb;
  v_winner text;
  v_old_winner text;
  v_old_result jsonb;
  v_matches jsonb;
  v_reason text := btrim(coalesce(p_reason,''));
  v_game_type text;
  v_target_score integer;
begin
  perform private.assert_tournament_knockout_manager(p_tournament_id);
  if p_match_key is null or length(p_match_key)>40 then raise exception 'شناسهٔ مسابقه معتبر نیست.' using errcode='22023'; end if;
  if p_score_one is null or p_score_two is null or p_score_one<0 or p_score_two<0 or p_score_one>999 or p_score_two>999 or p_score_one=p_score_two then
    raise exception 'نتیجه باید دو امتیاز صحیح متفاوت بین صفر تا ۹۹۹ داشته باشد.' using errcode='22023';
  end if;
  select * into v_draw from public.tournament_knockout_draws where tournament_id=p_tournament_id for update;
  if not found then raise exception 'ابتدا قرعهٔ این مسابقه را بساز و قفل کن.' using errcode='P0002'; end if;
  select value into v_match from jsonb_array_elements(v_draw.draw->'matches') as items(value)
  where value->>'key'=p_match_key;
  if v_match is null then raise exception 'مسابقهٔ موردنظر در قرعه پیدا نشد.' using errcode='P0002'; end if;
  select game_type into v_game_type from public.tournaments where id=p_tournament_id;
  if (lower(btrim(coalesce(v_game_type,''))) like '%منچ%' or lower(coalesce(v_game_type,'')) ~ '(mench|ludo)') then
    v_target_score := case when v_match->>'stage' in ('final','third_place') then 4 else 2 end;
    if greatest(p_score_one,p_score_two)<>v_target_score or least(p_score_one,p_score_two)>=v_target_score then
      raise exception 'در منچ، برنده باید دقیقاً % امتیاز بگیرد و امتیاز حریف کمتر باشد.',v_target_score using errcode='22023';
    end if;
  end if;
  v_one := private.resolve_tournament_knockout_slot(v_match->'slot_one',v_draw.draw->'matches');
  v_two := private.resolve_tournament_knockout_slot(v_match->'slot_two',v_draw.draw->'matches');
  if v_one is null or v_two is null then raise exception 'بازیکنان این مرحله هنوز از مسابقات قبلی صعود نکرده‌اند.' using errcode='22023'; end if;
  if v_one->>'registration_id'=v_two->>'registration_id' then raise exception 'یک بازیکن نمی‌تواند با خودش مسابقه دهد.' using errcode='22023'; end if;
  v_winner := case when p_score_one>p_score_two then v_one->>'registration_id' else v_two->>'registration_id' end;
  v_old_winner := v_match->>'winner_registration_id';
  v_old_result := case when v_match->'score_one'='null'::jsonb then null else jsonb_build_object(
    'score_one',v_match->'score_one','score_two',v_match->'score_two','winner_registration_id',v_match->'winner_registration_id'
  ) end;
  if v_old_result is not null and v_reason='' then raise exception 'برای اصلاح نتیجه دلیل کوتاهی ثبت کن.' using errcode='22023'; end if;
  if v_old_result=jsonb_build_object('score_one',p_score_one,'score_two',p_score_two,'winner_registration_id',v_winner) then
    raise exception 'نتیجه با مقدار فعلی یکسان است.' using errcode='22023';
  end if;
  if v_old_result is not null and (v_match->>'winner_registration_id') is distinct from v_winner then
    if exists (
      with recursive descendants(match_key) as (
        select p_match_key
        union all
        select item.value->>'key'
        from descendants d
        cross join jsonb_array_elements(v_draw.draw->'matches') as item(value)
        where item.value->'slot_one'->>'source_match'=d.match_key
           or item.value->'slot_two'->>'source_match'=d.match_key
      )
      select 1 from descendants d
      cross join jsonb_array_elements(v_draw.draw->'matches') as item(value)
      where d.match_key<>p_match_key and item.value->>'key'=d.match_key
        and item.value->'score_one'<>'null'::jsonb
    ) then raise exception 'ابتدا نتایج مراحل بعدی را اصلاح یا حذف کن؛ این اصلاح مسیر صعود را تغییر می‌دهد.' using errcode='22023'; end if;
  end if;
  v_matches := (
    select jsonb_agg(case when item.value->>'key'=p_match_key then item.value||jsonb_build_object(
      'score_one',p_score_one,'score_two',p_score_two,'winner_registration_id',v_winner,
      'updated_at',pg_catalog.now(),'updated_by',auth.uid()
    ) else item.value end order by item.ordinality)
    from jsonb_array_elements(v_draw.draw->'matches') with ordinality as item(value,ordinality)
  );
  insert into public.tournament_knockout_result_history(tournament_id,match_key,previous_result,new_result,reason,recorded_by)
  values(p_tournament_id,p_match_key,v_old_result,jsonb_build_object(
    'score_one',p_score_one,'score_two',p_score_two,'winner_registration_id',v_winner
  ),case when v_old_result is null then 'ثبت نتیجه اولیه' else v_reason end,auth.uid());
  v_draw.draw := jsonb_set(v_draw.draw,'{matches}',coalesce(v_matches,'[]'::jsonb),false);
  v_draw.revision := v_draw.revision + 1;
  v_draw.updated_at := pg_catalog.now();
  update public.tournament_knockout_draws set draw=v_draw.draw,revision=v_draw.revision,updated_at=v_draw.updated_at
  where tournament_id=p_tournament_id;
  return jsonb_build_object('revision',v_draw.revision,'draw',v_draw.draw);
end;
$function$;
revoke all on function public.tournament_knockout_save_result(uuid,text,integer,integer,text) from public, anon;
grant execute on function public.tournament_knockout_save_result(uuid,text,integer,integer,text) to authenticated;

create or replace function public.tournament_knockout_public_index()
returns jsonb language sql stable security definer set search_path = ''
as $function$
  select coalesce(jsonb_agg(d.tournament_id order by t.starts_at nulls last,t.created_at desc),'[]'::jsonb)
  from public.tournament_knockout_draws d
  join public.tournaments t on t.id=d.tournament_id
  where t.status in ('published','ongoing','completed')
    and d.locked_at is not null
    and t.platform_settings->>'publicBracket' is distinct from 'false'
    and not (
      regexp_replace(translate(lower(btrim(coalesce(t.series_name,''))), 'يىك‌','ییک '), '[[:space:]]+', ' ', 'g') in ('سری اول','series 1','series one')
      and lower(coalesce(t.game_type,'')) ~ '(backgammon|تخته.?نرد)'
    );
$function$;
revoke all on function public.tournament_knockout_public_index() from public;
grant execute on function public.tournament_knockout_public_index() to anon, authenticated;

create or replace function public.tournament_knockout_public_bracket(p_tournament_id uuid)
returns jsonb language sql stable security definer set search_path = ''
as $function$
  select case when t.id is null or t.status not in ('published','ongoing','completed') or d.locked_at is null or t.platform_settings->>'publicBracket'='false' then null
    else jsonb_build_object(
      'entrant_count',d.draw->'entrant_count',
      'main_round_size',d.draw->'main_round_size',
      'preliminary_count',d.draw->'preliminary_count',
      'bye_count',d.draw->'bye_count',
      'bye_entrants',(
        select coalesce(jsonb_agg(jsonb_build_object('display_name',entrant->>'display_name','plato_id',entrant->>'plato_id')),'[]'::jsonb)
        from jsonb_array_elements(d.draw->'bye_entrants') as byes(entrant)
      ),
      'matches',(
        select coalesce(jsonb_agg(jsonb_build_object(
          'key',m.value->>'key','round',m.value->'round','stage',m.value->>'stage',
          'player_one',jsonb_build_object('display_name',private.resolve_tournament_knockout_slot(m.value->'slot_one',d.draw->'matches')->>'display_name','plato_id',private.resolve_tournament_knockout_slot(m.value->'slot_one',d.draw->'matches')->>'plato_id'),
          'player_two',jsonb_build_object('display_name',private.resolve_tournament_knockout_slot(m.value->'slot_two',d.draw->'matches')->>'display_name','plato_id',private.resolve_tournament_knockout_slot(m.value->'slot_two',d.draw->'matches')->>'plato_id'),
          'score_one',m.value->'score_one','score_two',m.value->'score_two',
          'winner_plato_id',case
            when m.value->>'winner_registration_id' is null then null
            when m.value->>'winner_registration_id'=private.resolve_tournament_knockout_slot(m.value->'slot_one',d.draw->'matches')->>'registration_id'
              then private.resolve_tournament_knockout_slot(m.value->'slot_one',d.draw->'matches')->>'plato_id'
            when m.value->>'winner_registration_id'=private.resolve_tournament_knockout_slot(m.value->'slot_two',d.draw->'matches')->>'registration_id'
              then private.resolve_tournament_knockout_slot(m.value->'slot_two',d.draw->'matches')->>'plato_id'
            else null end
        ) order by (m.value->>'round')::integer,m.ordinality),'[]'::jsonb)
        from jsonb_array_elements(d.draw->'matches') with ordinality as m(value,ordinality)
      )
    ) end
  from public.tournaments t
  left join public.tournament_knockout_draws d on d.tournament_id=t.id
  where t.id=p_tournament_id;
$function$;
revoke all on function public.tournament_knockout_public_bracket(uuid) from public;
grant execute on function public.tournament_knockout_public_bracket(uuid) to anon, authenticated;

commit;
