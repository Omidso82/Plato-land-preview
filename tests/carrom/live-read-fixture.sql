-- Test-only copy of read functions inspected in Production 2026-12-26; no live data or credentials.
create table private.p06_publication(tournament_id uuid primary key, revision integer not null, document jsonb not null, active boolean default true, published_at timestamptz default now());
-- The original P04 fixture predates the unrelated football seeding feature.
create table if not exists private.p09_group_seeding(tournament_id uuid,revision integer,stats jsonb,ordered_player_ids uuid[],metric text);
set check_function_bodies=off;
CREATE OR REPLACE FUNCTION private.resolve_tournament_knockout_slot(p_slot jsonb, p_matches jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
$function$
;

CREATE OR REPLACE FUNCTION private.is_tournament_public(p_tournament_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT EXISTS (
 SELECT 1 FROM public.tournaments t
 WHERE t.id=p_tournament_id
 AND t.status IN ('published','ongoing','completed','cancelled')
 AND (
 regexp_replace(translate(lower(btrim(coalesce(t.series_name,''))), 'يىك‌','ییک '), '\\s+', ' ', 'g') NOT IN ('سری اول','series 1','series one')
 OR (t.status IN ('published','ongoing','completed','cancelled') AND coalesce(btrim(t.game_type),'') <> '' AND regexp_replace(translate(lower(btrim(t.game_type)), 'يىك‌','ییک '), '[[:space:]_-]+','','g') !~ '(تخته.*نرد|backgammon)')
 )
 );
$function$
;

CREATE OR REPLACE FUNCTION private.p08_attach_visible_plato_ids(value jsonb, identities jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare answer jsonb; k text; v jsonb; item jsonb; identity jsonb;
begin
  if jsonb_typeof(value)='object' then
    answer := '{}'::jsonb;
    for k,v in select key,val from jsonb_each(value) as j(key,val) loop
      answer := answer || jsonb_build_object(k,private.p08_attach_visible_plato_ids(v,identities));
    end loop;
    identity := identities->(value->>'publicId');
    if identity is not null and identity->>'displayName'=value->>'displayName' then
      answer := answer || jsonb_build_object('platoId',identity->>'platoId');
    end if;
    return answer;
  elsif jsonb_typeof(value)='array' then
    answer := '[]'::jsonb;
    for item in select val from jsonb_array_elements(value) as j(val) loop
      answer := answer || jsonb_build_array(private.p08_attach_visible_plato_ids(item,identities));
    end loop;
    return answer;
  end if;
  return value;
end;
$function$
;

CREATE OR REPLACE FUNCTION private.p08_public_knockout_identity(event uuid, doc jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare locked_draw jsonb; ids jsonb; total integer; verified integer; distinct_ids integer;
begin
  if doc->>'format' is distinct from 'knockout_only'
    or doc->>'team' is distinct from 'false'
    or jsonb_typeof(doc->'knockoutMatches') is distinct from 'array'
    or jsonb_typeof(doc->'bracket') is distinct from 'object' then
    return doc;
  end if;
  select d.draw into locked_draw from public.tournament_knockout_draws d
    where d.tournament_id=event and d.locked_at is not null;
  if locked_draw is null or jsonb_typeof(locked_draw->'matches') is distinct from 'array' then
    return doc;
  end if;
  -- E identifiers were allocated by registration UUID order in projectPublication.
  -- Reconstruct that order exclusively from the locked draw, and independently
  -- verify each direct entrant, match key, slot index, name and registered handle.
  with direct as (
    select m.value->>'key' as match_key, (slot.ordinality-1)::int as slot_index,
      slot.value->>'registration_id' as registration_id,slot.value->>'plato_id' as plato_id
    from jsonb_array_elements(locked_draw->'matches') m
    cross join lateral jsonb_array_elements(jsonb_build_array(m.value->'slot_one',m.value->'slot_two'))
      with ordinality as slot(value,ordinality)
    where slot.value ? 'registration_id'
  ), ordered as (
    select direct.*, 'E'||row_number() over(order by registration_id)::text public_id
    from direct
  ), checked as (
    select o.*, r.plato_id as registered_plato_id,
      left(btrim(regexp_replace(coalesce(r.display_name,''),U&'[\0001-\001F\007F\202A-\202E\2066-\2069]','','g')),120) as safe_name,
      published.value->'slots'->o.slot_index->'entrant' as entrant
    from ordered o
    left join public.registrations r on r.id::text=o.registration_id and r.tournament_id=event
    left join lateral (
      select value from jsonb_array_elements(doc->'knockoutMatches') where value->>'matchId'=o.match_key
    ) published on true
  ), verified_rows as (
    select *, (registered_plato_id=plato_id and plato_id ~ '^[A-Za-z0-9_.-]{1,80}$'
      and safe_name<>'' and entrant->>'publicId'=public_id and entrant->>'displayName'=safe_name) as valid
    from checked
  )
  select count(*)::int, count(distinct registration_id)::int,
    count(*) filter(where valid)::int,
    jsonb_object_agg(public_id,jsonb_build_object('displayName',safe_name,'platoId',plato_id)) filter(where valid)
  into total,distinct_ids,verified,ids from verified_rows;
  if total=0 or total<>distinct_ids or verified<>total
    or total::text is distinct from locked_draw->>'entrant_count'
    or total::text is distinct from doc->'bracket'->>'entrantCount'
    then return doc;
  end if;
  return private.p08_attach_visible_plato_ids(doc,ids);
end;
$function$
;

CREATE OR REPLACE FUNCTION private.p08_live_solo_knockout_results(event uuid, doc jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  draw jsonb; raw_matches jsonb; old_matches jsonb; old_bracket jsonb;
  m jsonb; old_m jsonb; raw_slot jsonb; slot jsonb; participant jsonb;
  entrants jsonb; new_slots jsonb; updated jsonb := '{}'::jsonb;
  winners jsonb := '{}'::jsonb; losers jsonb := '{}'::jsonb;
  win jsonb; lose jsonb; result jsonb; new_m jsonb; kind text;
  key text; feeder text; outcome text; i int; direct_count int := 0;
  ids jsonb := '{}'::jsonb; known_count int; podium jsonb := '[]'::jsonb;
  final_key text; third_key text; placement int := 3; stage_name text; stage_losers jsonb;
  new_matches jsonb; new_bracket jsonb;
begin
  if doc->>'format' is distinct from 'knockout_only'
    or doc->>'team' is distinct from 'false'
    or jsonb_typeof(doc->'podium') is distinct from 'array'
    or jsonb_typeof(doc->'knockoutMatches') is distinct from 'array'
    or jsonb_typeof(doc->'bracket'->'matches') is distinct from 'array'
  then return doc; end if;
  select d.draw into draw from public.tournament_knockout_draws d
    where d.tournament_id=event and d.locked_at is not null;
  raw_matches := draw->'matches';
  old_matches := doc->'knockoutMatches'; old_bracket := doc->'bracket'->'matches';
  if jsonb_typeof(raw_matches) is distinct from 'array' or draw->>'p04_revision' is null
    or jsonb_array_length(raw_matches)<>jsonb_array_length(old_matches)
    or jsonb_array_length(raw_matches)<>jsonb_array_length(old_bracket)
    or jsonb_array_length(raw_matches)>255
  then return doc; end if;
  -- Use the published topology and CM124's independently validated identities.
  -- Resolve only the saved winner/loser of an earlier locked match.
  for m in select value from jsonb_array_elements(raw_matches) with ordinality
    order by (value->>'round')::int, ordinality loop
    key := m->>'key';
    if key is null or updated ? key then return doc; end if;
    select value into old_m from jsonb_array_elements(old_matches) where value->>'matchId'=key;
    if old_m is null or old_m->>'stage' is distinct from m->>'stage'
      or old_m->>'round' is distinct from m->>'round'
      or jsonb_array_length(old_m->'slots')<>2
    then return doc; end if;
    new_slots := '[]'::jsonb; entrants := '[]'::jsonb;
    for i in 0..1 loop
      raw_slot := m->(case when i=0 then 'slot_one' else 'slot_two' end);
      slot := old_m->'slots'->i;
      participant := null;
      if raw_slot ? 'registration_id' then
        if slot->>'kind' not in ('entrant','bye')
          or slot->'entrant'->>'publicId' is null
          or slot->'entrant'->>'platoId' is distinct from raw_slot->>'plato_id'
          or raw_slot->>'registration_id' is null
          or ids ? (raw_slot->>'registration_id')
        then return doc; end if;
        participant := jsonb_build_object('registrationId',raw_slot->>'registration_id','entrant',slot->'entrant');
        ids := ids || jsonb_build_object(raw_slot->>'registration_id',participant);
        direct_count := direct_count+1;
      else
        feeder := raw_slot->>'source_match'; outcome := coalesce(raw_slot->>'source_outcome','winner');
        if feeder is null or not updated ? feeder or outcome not in ('winner','loser')
          or slot->>'kind' is distinct from outcome or slot->>'matchId' is distinct from feeder
        then return doc; end if;
        participant := case when outcome='winner' then winners->feeder else losers->feeder end;
        if participant='null'::jsonb then participant := null; end if;
      end if;
      slot := slot-'entrant';
      if participant is not null then slot := slot || jsonb_build_object('entrant',participant->'entrant'); end if;
      new_slots := new_slots || jsonb_build_array(slot);
      entrants := entrants || jsonb_build_array(participant);
    end loop;
    kind := m->'p04_decision'->>'kind';
    win := null; lose := null; result := null;
    if kind in ('score','forfeit','double_no_show') then
      if entrants->0='null'::jsonb or entrants->1='null'::jsonb then return doc; end if;
      if kind<>'double_no_show' then
        if entrants->0->>'registrationId'=m->>'winner_registration_id' then
          win := entrants->0; lose := entrants->1;
        elsif entrants->1->>'registrationId'=m->>'winner_registration_id' then
          win := entrants->1; lose := entrants->0;
        else return doc; end if;
      elsif m->>'winner_registration_id' is not null then return doc;
      end if;
      result := jsonb_build_object('scores',jsonb_build_array(m->'score_one',m->'score_two'));
      if win is not null then result := result || jsonb_build_object('winnerPublicId',win->'entrant'->>'publicId'); end if;
      if kind='score' then
        result := result || jsonb_build_object('decision',case when jsonb_typeof(m->'p04_decision'->'tiebreak')='array'
          then jsonb_build_object('method','tiebreak','scores',m->'p04_decision'->'tiebreak')
          else jsonb_build_object('method','score') end);
      elsif kind='forfeit' then
        result := result || jsonb_build_object('decision',jsonb_build_object('method','forfeit'));
      end if;
    end if;
    winners := winners || jsonb_build_object(key,win);
    losers := losers || jsonb_build_object(key,lose);
    new_m := (old_m-'result') || jsonb_build_object('slots',new_slots,'status',case when result is null then 'scheduled' else 'completed' end);
    if result is not null then new_m := new_m || jsonb_build_object('result',result); end if;
    updated := updated || jsonb_build_object(key,new_m);
  end loop;
  if direct_count::text is distinct from draw->>'entrant_count'
    or direct_count::text is distinct from doc->'bracket'->>'entrantCount'
  then return doc; end if;
  select jsonb_agg(updated->(value->>'matchId') order by ordinality) into new_matches
    from jsonb_array_elements(old_matches) with ordinality;
  select jsonb_agg(updated->(value->>'matchId') order by ordinality) into new_bracket
    from jsonb_array_elements(old_bracket) with ordinality;
  if new_matches is null or new_bracket is null or new_bracket @> '[null]'::jsonb
  then return doc; end if;
  -- Match existing projectPublication ranking semantics (only placements <=4).
  select value->>'key' into final_key from jsonb_array_elements(raw_matches) where value->>'stage'='final';
  select value->>'key' into third_key from jsonb_array_elements(raw_matches) where value->>'stage'='third_place';
  if winners->final_key is not null and winners->final_key<>'null'::jsonb then
    podium := jsonb_build_array(
      jsonb_build_object('placement',1,'entrants',jsonb_build_array(winners->final_key->'entrant')),
      jsonb_build_object('placement',2,'entrants',jsonb_build_array(losers->final_key->'entrant')));
    if third_key is not null and winners->third_key<>'null'::jsonb then
      podium := podium || jsonb_build_array(
        jsonb_build_object('placement',3,'entrants',jsonb_build_array(winners->third_key->'entrant')),
        jsonb_build_object('placement',4,'entrants',jsonb_build_array(losers->third_key->'entrant')));
      placement := 5;
    end if;
    for stage_name in select stage from (select distinct value->>'stage' stage from jsonb_array_elements(raw_matches)
      where value->>'stage' not in ('final','third_place') and not (value->>'stage'='R4' and third_key is not null)) stages
      order by case when stage ~ '^R[0-9]+$' then substring(stage from 2)::int else 2147483647 end loop
      exit when placement>4;
      select jsonb_agg(losers->(value->>'key')->'entrant' order by ordinality) into stage_losers
        from jsonb_array_elements(raw_matches) with ordinality
        where value->>'stage'=stage_name and losers->(value->>'key')<>'null'::jsonb;
      if stage_losers is not null then
        podium := podium || jsonb_build_array(jsonb_build_object('placement',placement,'entrants',stage_losers));
        placement := placement+jsonb_array_length(stage_losers);
      end if;
    end loop;
  end if;
  return doc || jsonb_build_object('knockoutMatches',new_matches,
    'bracket',jsonb_set(doc->'bracket','{matches}',new_bracket),'podium',podium);
end;
$function$
;

CREATE OR REPLACE FUNCTION private.cm134_build_public_knockout(event uuid, doc jsonb, draw jsonb, roster jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  seen jsonb:='{}'; direct_seen jsonb:='{}'; raw jsonb; raw_slot jsonb; slot jsonb; slots jsonb; entrant jsonb; m jsonb;
  key text; feeder text; outcome text; reg_id text; ids_visible boolean; matches jsonb:='[]'; direct_count int:=0; i int; group_ok boolean;
begin
  -- Group qualification identity remains hidden until group results were explicitly published.
  group_ok:=false;
  if doc->>'format'='groups_knockout' and jsonb_typeof(doc->'groups')='array'
    and draw->>'p04_group_revision' is not null and jsonb_typeof(draw->'p04_group_slots')='array' then
    select count(*)>0 and bool_and(jsonb_typeof(g->'standings')='array' and jsonb_typeof(g->'qualifiers')='array')
      into group_ok from jsonb_array_elements(doc->'groups') g;
  end if;
  ids_visible:=doc->>'format'='knockout_only' or coalesce(group_ok,false);

  for raw in select value from jsonb_array_elements(draw->'matches') with ordinality
    order by (value->>'round')::int,ordinality loop
    key:=raw->>'key';
    if key is null or key !~ '^[A-Za-z0-9_-]{1,40}$' or seen ? key
      or jsonb_typeof(raw->'round') is distinct from 'number'
      or coalesce(raw->>'stage','') !~ '^(preliminary|R[0-9]+|final|third_place)$'
    then return doc; end if;
    slots:='[]'::jsonb;
    for i in 0..1 loop
      raw_slot:=raw->(case when i=0 then 'slot_one' else 'slot_two' end);
      if jsonb_typeof(raw_slot) is distinct from 'object' then return doc; end if;
      if raw_slot ? 'registration_id' then
        reg_id:=raw_slot->>'registration_id';
        entrant:=roster->reg_id;
        if reg_id is null or direct_seen ? reg_id or entrant is null
          or entrant->>'plato_id' is distinct from raw_slot->>'plato_id'
        then return doc; end if;
        direct_seen:=direct_seen||jsonb_build_object(reg_id,true); direct_count:=direct_count+1;
        if ids_visible then
          -- A grouped snapshot may only name an actually published official qualifier.
          if doc->>'format'='groups_knockout' and not exists(
            select 1 from jsonb_array_elements(doc->'groups') g
            cross join lateral jsonb_array_elements(g->'qualifiers') q
            where q->>'publicId'=entrant->'public'->>'publicId'
              and q->>'displayName'=entrant->'public'->>'displayName'
          ) then return doc; end if;
          slot:=jsonb_build_object('kind',case when exists(
            select 1 from jsonb_array_elements(draw->'bye_entrants') b where b->>'registration_id'=reg_id
          ) then 'bye' else 'entrant' end,'entrant',entrant->'public');
        else slot:=jsonb_build_object('kind','unknown'); end if;
      else
        feeder:=raw_slot->>'source_match'; outcome:=coalesce(raw_slot->>'source_outcome','winner');
        if feeder is null or not seen ? feeder or outcome not in ('winner','loser') then return doc; end if;
        slot:=jsonb_build_object('kind',outcome,'matchId',feeder);
      end if;
      slots:=slots||jsonb_build_array(slot);
    end loop;
    m:=jsonb_build_object('matchId',key,'stage',raw->>'stage','round',raw->'round','slots',slots,'status','scheduled');
    if jsonb_typeof(raw->'scheduled_at')='string' then m:=m||jsonb_build_object('scheduledAt',raw->'scheduled_at'); end if;
    seen:=seen||jsonb_build_object(key,m);
  end loop;
  if direct_count::text is distinct from draw->>'entrant_count'
    or jsonb_array_length(draw->'bye_entrants')::text is distinct from draw->>'bye_count'
    or (doc->>'format'='groups_knockout' and (
      jsonb_typeof(draw->'p04_group_slots') is distinct from 'array'
      or jsonb_array_length(draw->'p04_group_slots')<>direct_count
      or exists(select 1 from jsonb_array_elements_text(draw->'p04_group_slots') a where not direct_seen ? a)
    ))
  then return doc; end if;
  select jsonb_agg(seen->(value->>'key') order by ordinality) into matches
    from jsonb_array_elements(draw->'matches') with ordinality;
  if matches is null or matches @> '[null]'::jsonb then return doc; end if;
  return doc||jsonb_build_object('knockoutMatches',matches,'bracket',jsonb_build_object(
    'tournamentId',event,'sourceRevision',doc->'revision','entrantCount',draw->'entrant_count',
    'mainRoundSize',draw->'main_round_size','preliminaryCount',draw->'preliminary_count',
    'byeCount',draw->'bye_count','matches',matches));

exception when data_exception then return doc;
end
$function$
;

CREATE OR REPLACE FUNCTION private.cm134_project_missing_public_knockout(event uuid, doc jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  draw jsonb; rules jsonb; rev int; roster jsonb; seen jsonb:='{}'; direct_seen jsonb:='{}';
  raw jsonb; raw_slot jsonb; slot jsonb; slots jsonb; entrant jsonb; m jsonb;
  key text; feeder text; outcome text; reg_id text; is_team boolean; ids_visible boolean;
  matches jsonb:='[]'; rendered jsonb; direct_count int:=0; i int; group_ok boolean;
begin
  if doc->>'id' is distinct from event::text
    or doc ?| array['bracket','knockoutMatches','podium']
    or doc->>'format' not in ('knockout_only','groups_knockout')
    or jsonb_typeof(doc->'team') is distinct from 'boolean'
    or jsonb_typeof(doc->'revision') is distinct from 'number'
  then return doc; end if;
  select d.draw::jsonb,c.rules::jsonb,d.revision into draw,rules,rev
    from public.tournaments t join private.p02_registration_config c on c.tournament_id=t.id
    join public.tournament_knockout_draws d on d.tournament_id=t.id
    where t.id=event and t.status in ('published','ongoing','completed')
      and private.is_tournament_public(t.id) and not t.registration_open
      and t.platform_settings->>'publicBracket'='true'
      and c.roster_locked_at is not null and d.locked_at is not null
      and exists (select 1 from private.p06_publication p where p.tournament_id=t.id and p.active);
  if draw is null or rules->>'format' is distinct from doc->>'format'
    or draw->>'p04_revision' is distinct from rev::text
    or draw->>'p04_rules_revision' is distinct from rules->>'rules_revision'
    or jsonb_typeof(draw->'matches') is distinct from 'array'
    or jsonb_typeof(draw->'bye_entrants') is distinct from 'array'
    or jsonb_array_length(draw->'matches') not between 1 and 255
    or jsonb_typeof(draw->'entrant_count') is distinct from 'number'
    or jsonb_typeof(draw->'main_round_size') is distinct from 'number'
    or jsonb_typeof(draw->'preliminary_count') is distinct from 'number'
    or jsonb_typeof(draw->'bye_count') is distinct from 'number'
  then return doc; end if;
  is_team:=jsonb_typeof(rules->'team')='object';
  is_team:=coalesce(is_team,false);
  if is_team is distinct from (doc->>'team')::boolean then return doc; end if;
  -- Match the public projector's deterministic registration order and name sanitation.
  -- Internal UUIDs and handles are used only for validation; never returned here.
  select jsonb_object_agg(x.id::text,jsonb_build_object('plato_id',x.plato_id,
    'public',jsonb_build_object('publicId','E'||x.rn::text,'displayName',
      coalesce(nullif(x.safe_name,''),'شرکت‌کننده '||translate(x.rn::text,'0123456789','۰۱۲۳۴۵۶۷۸۹'))))) into roster
  from (
    select r.id,r.plato_id,row_number() over(order by r.id) rn,
      left(btrim(regexp_replace(coalesce(case when is_team then to_jsonb(r)->>'team_name' else r.display_name end,''),U&'[\0001-\001F\007F\202A-\202E\2066-\2069]','','g')),120) safe_name
    from public.registrations r where r.tournament_id=event and r.status in ('approved','registered') and not r.is_reserve
  ) x;
  if roster is null then return doc; end if;
  return private.cm134_build_public_knockout(event,doc,draw,roster);
exception when data_exception then return doc;
end
$function$
;

CREATE OR REPLACE FUNCTION private.cm128_complete_draw(draw jsonb, revision integer, rules jsonb, groups_finalized boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare matches jsonb; m jsonb; a jsonb; b jsonb;
begin
  matches:=draw->'matches';
  if revision is null or draw->>'p04_revision' is distinct from revision::text
    or rules->>'rules_revision' is null or draw->>'p04_rules_revision' is distinct from rules->>'rules_revision'
    or coalesce(rules->>'format','') not in ('knockout_only','groups_knockout')
    or (rules->>'format'='groups_knockout' and groups_finalized is distinct from true)
    or jsonb_typeof(matches) is distinct from 'array' then return false; end if;
  if jsonb_array_length(matches) not between 1 and 255 then return false; end if;
  if (select count(*) from jsonb_array_elements(matches) j(value) where j.value->>'stage'='final')<>1
    or (select count(*) from jsonb_array_elements(matches) j(value) where j.value->>'stage'='third_place')
      <>(case when rules->'knockout'->>'third_place'='true' then 1 else 0 end)
    or (select count(distinct value->>'key') from jsonb_array_elements(matches))<>jsonb_array_length(matches)
  then return false; end if;
  for m in select value from jsonb_array_elements(matches) loop
    if nullif(m->>'winner_registration_id','') is null
       or coalesce(m->'p04_decision'->>'kind','') not in ('score','forfeit')
       then return false; end if;
    a:=private.resolve_tournament_knockout_slot(m->'slot_one',matches);
    b:=private.resolve_tournament_knockout_slot(m->'slot_two',matches);
    if a->>'registration_id' is null or b->>'registration_id' is null
       or a->>'registration_id'=b->>'registration_id'
       or m->>'winner_registration_id' not in (a->>'registration_id',b->>'registration_id')
       then return false; end if;
  end loop;
  return true;
end $function$
;

CREATE OR REPLACE FUNCTION private.cm128_public_display_status(event_id uuid, official_status text)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select case when official_status='ongoing' and exists(
   select 1 from public.tournaments t
   join private.p02_registration_config c on c.tournament_id=t.id
   join public.tournament_knockout_draws d on d.tournament_id=t.id
   join private.p06_publication p on p.tournament_id=t.id and p.active
   where t.id=event_id and t.status='ongoing' and not t.registration_open
     and c.roster_locked_at is not null and d.locked_at is not null
     and private.is_tournament_public(t.id)
     and t.platform_settings->>'publicBracket'='true'
     and jsonb_typeof(p.document->'podium')='array'
     and jsonb_typeof(p.document->'knockoutMatches')='array'
     and jsonb_typeof(p.document->'bracket'->'matches')='array'
     and private.cm128_complete_draw(d.draw,d.revision,c.rules,
         exists(select 1 from private.p03_group_stage g where g.tournament_id=t.id and g.finalized))
 ) then 'completed' else official_status end
$function$
;

CREATE OR REPLACE FUNCTION private.cm143_live_grouped_knockout(event uuid, doc jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE identities jsonb; projected jsonb; n int;
BEGIN
 IF doc->>'format' IS DISTINCT FROM 'groups_knockout' OR doc->>'team' IS DISTINCT FROM 'false'
 OR doc->>'groupFinalized' IS DISTINCT FROM 'true' OR NOT (doc ? 'seeding')
 OR jsonb_typeof(doc->'bracket'->'matches') IS DISTINCT FROM 'array'
 OR jsonb_typeof(doc->'knockoutMatches') IS DISTINCT FROM 'array' THEN RETURN doc; END IF;
 SELECT count(DISTINCT q->>'publicId'),jsonb_object_agg(q->>'publicId',q)
 INTO n,identities FROM jsonb_array_elements(doc->'groups') g CROSS JOIN LATERAL jsonb_array_elements(g->'qualifiers') q;
 IF n<>16 THEN RETURN doc; END IF;
 -- The grouped bracket constructor has independently checked direct registration IDs
 -- against the actual locked draw and the published official qualifiers.
 projected:=private.p08_attach_visible_plato_ids(doc,identities);
 -- Reuse the already audited individual-match progression reader. Only its
 -- internal input contract is adapted; the public format remains grouped.
 RETURN private.p08_live_solo_knockout_results(event,projected||jsonb_build_object('format','knockout_only','podium','[]'::jsonb))
 ||jsonb_build_object('format','groups_knockout');
END $function$
;

CREATE OR REPLACE FUNCTION private.cm145_football_rank_plan()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
WITH pairs(n,a,b) AS (VALUES (1,'E','C'),(2,'G','D'),(3,'A','B'),(4,'D','F'),(5,'F','G'),(6,'H','A'),(7,'C','H'),(8,'B','E')),
first_round AS (
 SELECT n ord,'R16-'||n match_id,'R16' stage,1 round,
 jsonb_build_array(jsonb_build_object('kind','group_rank','groupId',a,'rank',1),
 jsonb_build_object('kind','group_rank','groupId',b,'rank',2)) slots FROM pairs
), feeders(ord,match_id,stage,round,a,b,outcome) AS (
 VALUES (9,'R8-1','R8',2,'R16-1','R16-2','winner'),(10,'R8-2','R8',2,'R16-3','R16-4','winner'),
 (11,'R8-3','R8',2,'R16-5','R16-6','winner'),(12,'R8-4','R8',2,'R16-7','R16-8','winner'),
 (13,'R4-1','R4',3,'R8-1','R8-2','winner'),(14,'R4-2','R4',3,'R8-3','R8-4','winner'),
 (15,'THIRD-PLACE','third_place',4,'R4-1','R4-2','loser'),(16,'FINAL-1','final',4,'R4-1','R4-2','winner')
), all_matches AS (
 SELECT * FROM first_round UNION ALL SELECT ord,match_id,stage,round,
 jsonb_build_array(jsonb_build_object('kind',outcome,'matchId',a),jsonb_build_object('kind',outcome,'matchId',b)) FROM feeders
)
SELECT jsonb_agg(jsonb_build_object('matchId',match_id,'stage',stage,'round',round,'slots',slots,'status','scheduled') ORDER BY ord) FROM all_matches
$function$
;

CREATE OR REPLACE FUNCTION private.cm145_football_pending_bracket(event uuid, doc jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE plan jsonb; diagram jsonb;
BEGIN
 IF event IS DISTINCT FROM '3e8240e1-b35f-448f-9224-1e6d4c85cd0b'::uuid OR doc->>'id' IS DISTINCT FROM event::text
 OR doc->>'gameCode' IS DISTINCT FROM 'football' OR doc->>'groupFinalized' IS DISTINCT FROM 'false'
 OR doc->>'format' IS DISTINCT FROM 'groups_knockout' OR doc->>'team' IS DISTINCT FROM 'false'
 OR NOT (doc ? 'seeding') OR jsonb_typeof(doc->'groups') IS DISTINCT FROM 'array'
 OR jsonb_array_length(doc->'groups')<>8 OR NOT EXISTS(
 SELECT 1 FROM private.p03_group_stage s JOIN private.p02_registration_config c USING(tournament_id)
 WHERE s.tournament_id=event AND NOT s.finalized AND md5(s.groups::text)='53d9562ee37f6b87cb12c8b87e41230d'
 AND c.rules->>'rules_revision'='2' AND c.rules#>>'{knockout,third_place}'='true'
 ) OR EXISTS(SELECT 1 FROM public.tournament_knockout_draws WHERE tournament_id=event)
 THEN RETURN doc; END IF;
 plan:=private.cm145_football_rank_plan();
 -- Diagram's legacy adapter uses displayName for labels. Only the diagram
 -- gets a description of a rank slot, with no identity or Plato ID.
 SELECT jsonb_agg(jsonb_set(m,'{slots}',(
   SELECT jsonb_agg(CASE WHEN slot->>'kind'='group_rank' THEN slot||jsonb_build_object('entrant',jsonb_build_object('displayName',
     (CASE slot->>'rank' WHEN '1' THEN 'نفر اول گروه ' ELSE 'نفر دوم گروه ' END)||(slot->>'groupId')))
     ELSE slot END ORDER BY pos)
   FROM jsonb_array_elements(m->'slots') WITH ORDINALITY t(slot,pos)
 )) ORDER BY ord) INTO diagram FROM jsonb_array_elements(plan) WITH ORDINALITY t(m,ord);
 RETURN doc||jsonb_build_object('knockoutMatches',plan,'bracket',jsonb_build_object(
 'tournamentId',event,'sourceRevision',doc->'revision','entrantCount',16,'mainRoundSize',16,'preliminaryCount',0,'byeCount',0,'matches',diagram));
END
$function$
;

CREATE OR REPLACE FUNCTION private.cm143_live_football_groups(event uuid, doc jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
WITH stage AS MATERIALIZED (
  SELECT t.id,s.groups,s.finalized,(c.rules#>>'{group,points,draw}')::int AS draw_points,(c.rules#>>'{group,score,allow_draw}')::boolean AS draw_allowed FROM public.tournaments t
  JOIN private.p02_registration_config c ON c.tournament_id=t.id
  JOIN private.p03_group_stage s ON s.tournament_id=t.id
  WHERE t.id=event AND doc->>'id'=event::text
    AND (doc->>'liveGroupStage'='true' OR (t.id='3e8240e1-b35f-448f-9224-1e6d4c85cd0b'::uuid
      AND c.rules#>>'{group,score,allow_draw}'='false'
      AND jsonb_typeof(doc->'groups')='array' AND jsonb_array_length(doc->'groups')=8
      AND jsonb_typeof(doc->'groupMatches')='array' AND jsonb_array_length(doc->'groupMatches')=48))
    AND doc->>'format'='groups_knockout' AND doc->>'team'='false'
    AND t.status IN ('ongoing','published','completed') AND NOT t.registration_open
    AND private.is_tournament_public(t.id) AND c.roster_locked_at IS NOT NULL
    AND c.rules->>'game_code'='football' AND c.rules->>'format'='groups_knockout'
    AND c.rules->>'seeding'='ranked' AND c.rules->>'capacity_unit'='players'
    AND NOT (c.rules ? 'team') AND ((c.rules->'group'->'points'='{"win":3,"draw":1,"loss":0}'::jsonb AND c.rules#>>'{group,score,allow_draw}'='true') OR (c.rules->'group'->'points'='{"win":3,"draw":0,"loss":0}'::jsonb AND c.rules#>>'{group,score,allow_draw}'='false'))
    AND c.rules->'group'->'tie_breakers'='["score_difference","score_for","head_to_head"]'::jsonb
    AND c.rules->'group'->>'size'='4' AND c.rules->'group'->>'qualifiers'='2'
    AND c.rules->'group'->>'legs'='1' AND c.rules->'group'->>'unresolved_tie'='hold'
    AND jsonb_typeof(s.groups)='array' AND jsonb_array_length(s.groups)=8
    AND EXISTS(SELECT FROM private.p06_publication p WHERE p.tournament_id=t.id AND p.active)
), roster AS MATERIALIZED (
 SELECT r.player_id,r.id,row_number() OVER(ORDER BY r.id) rn,
 left(btrim(regexp_replace(coalesce(r.display_name,''),U&'[\0001-\001F\007F\202A-\202E\2066-\2069]','','g')),120) safe_name,
 left(btrim(regexp_replace(coalesce(r.plato_id,''),U&'[\0001-\001F\007F\202A-\202E\2066-\2069]','','g')),100) safe_handle
 FROM public.registrations r JOIN stage s ON r.tournament_id=s.id
 WHERE r.status IN ('approved','registered') AND NOT r.is_reserve
), identity AS MATERIALIZED (
 SELECT player_id,id,rn,jsonb_build_object('publicId','E'||rn::text,'displayName',
 coalesce(nullif(safe_name,''),'شرکت‌کننده '||translate(rn::text,'0123456789','۰۱۲۳۴۵۶۷۸۹')),
 'platoId',safe_handle) AS entrant FROM roster
), entrants AS MATERIALIZED (
 SELECT g.value->>'id' internal_group,chr(64+substring(g.value->>'id',2)::int) group_id,
  g.ordinality group_order,e.ordinality entrant_order,i.player_id,i.entrant
 FROM stage s CROSS JOIN LATERAL jsonb_array_elements(s.groups) WITH ORDINALITY g
 CROSS JOIN LATERAL jsonb_array_elements(g.value->'entrants') WITH ORDINALITY e
 JOIN identity i ON i.player_id::text=e.value->>'playerId'
 WHERE g.value->>'id' ~ '^G[1-8]$'
), fixtures AS MATERIALIZED (
 SELECT m.id,m.p03_group_id internal_group,a.group_id,m.p03_round round,m.status,m.p03_outcome outcome,
 m.player_one_id a_id,m.player_two_id b_id,m.winner_id,m.player_one_score score_a,m.player_two_score score_b,m.scheduled_at,
 a.entrant a_entrant,b.entrant b_entrant,w.entrant winner
 FROM public.matches m JOIN stage s ON s.id=m.tournament_id
 JOIN entrants a ON a.player_id=m.player_one_id AND a.internal_group=m.p03_group_id
 JOIN entrants b ON b.player_id=m.player_two_id AND b.internal_group=m.p03_group_id
 LEFT JOIN identity w ON w.player_id=m.winner_id
 WHERE m.p03_group_id IS NOT NULL AND NOT coalesce(m.p03_playoff,false)
), sides AS (
 SELECT internal_group,a_id id,b_id opponent,status,outcome,winner_id,score_a gf,score_b ga FROM fixtures
 UNION ALL SELECT internal_group,b_id,a_id,status,outcome,winner_id,score_b,score_a FROM fixtures
), totals AS (
 SELECT e.internal_group,e.group_id,e.group_order,e.entrant_order,e.player_id,e.entrant,
 count(x.id) FILTER(WHERE x.status='completed')::int played,
 count(x.id) FILTER(WHERE x.status='completed' AND x.outcome IS DISTINCT FROM 'double_no_show' AND x.winner_id=e.player_id)::int wins,
 count(x.id) FILTER(WHERE x.status='completed' AND x.outcome IS DISTINCT FROM 'double_no_show' AND x.winner_id IS NULL)::int draws,
 count(x.id) FILTER(WHERE x.status='completed' AND x.outcome IS DISTINCT FROM 'double_no_show' AND x.winner_id IS NOT NULL AND x.winner_id<>e.player_id)::int losses,
 coalesce(sum(CASE WHEN x.status='completed' AND x.outcome IS DISTINCT FROM 'double_no_show' AND x.gf IS NOT NULL AND x.ga IS NOT NULL THEN x.gf ELSE 0 END),0)::int gf,
 coalesce(sum(CASE WHEN x.status='completed' AND x.outcome IS DISTINCT FROM 'double_no_show' AND x.gf IS NOT NULL AND x.ga IS NOT NULL THEN x.ga ELSE 0 END),0)::int ga,
 coalesce(sum(CASE WHEN x.status='completed' AND x.outcome IS DISTINCT FROM 'double_no_show' THEN CASE WHEN x.winner_id=e.player_id THEN 3 WHEN x.winner_id IS NULL THEN (SELECT draw_points FROM stage) ELSE 0 END ELSE 0 END),0)::int points
 FROM entrants e LEFT JOIN sides x ON x.id=e.player_id AND x.internal_group=e.internal_group
 GROUP BY e.internal_group,e.group_id,e.group_order,e.entrant_order,e.player_id,e.entrant
), h2h AS (
 SELECT a.*, CASE WHEN EXISTS(
 SELECT FROM fixtures f JOIN totals t1 ON t1.player_id=f.a_id JOIN totals t2 ON t2.player_id=f.b_id
 WHERE f.internal_group=a.internal_group AND f.status<>'completed'
 AND (t1.points,t1.gf-t1.ga,t1.gf)=(a.points,a.gf-a.ga,a.gf)
 AND (t2.points,t2.gf-t2.ga,t2.gf)=(a.points,a.gf-a.ga,a.gf)
 ) THEN 0 ELSE coalesce((SELECT sum(CASE WHEN x.status='completed' AND x.outcome IS DISTINCT FROM 'double_no_show' THEN CASE WHEN x.winner_id=a.player_id THEN 3 WHEN x.winner_id IS NULL THEN (SELECT draw_points FROM stage) ELSE 0 END ELSE 0 END)
 FROM sides x JOIN totals o ON o.player_id=x.opponent AND o.internal_group=a.internal_group
 WHERE x.id=a.player_id AND x.internal_group=a.internal_group AND (o.points,o.gf-o.ga,o.gf)=(a.points,a.gf-a.ga,a.gf)),0) END AS head_points FROM totals a
), ranked AS (
 SELECT *,rank() OVER(PARTITION BY internal_group ORDER BY points DESC,gf-ga DESC,gf DESC,head_points DESC) rank
 FROM h2h
), grouping AS (
 SELECT internal_group,group_id,group_order,
 jsonb_agg(entrant ORDER BY entrant_order) entrants,
 jsonb_agg(jsonb_build_object('entrant',entrant,'groupId',group_id,'rank',rank,'played',played,'points',points,'wins',wins,'draws',draws,'losses',losses,'scoreFor',gf,'scoreAgainst',ga,'scoreDifference',gf-ga) ORDER BY rank,entrant_order) standings,
 coalesce(jsonb_agg(entrant ORDER BY rank,entrant_order) FILTER(WHERE rank<=2 AND (SELECT finalized FROM stage)), '[]'::jsonb) qualifiers
 FROM ranked GROUP BY internal_group,group_id,group_order
), match_docs AS (
 SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('matchId',id,'stage','group','groupId',group_id,'round',round,'status',status,'scheduledAt',scheduled_at,
 'slots',jsonb_build_array(jsonb_build_object('kind','entrant','entrant',a_entrant),jsonb_build_object('kind','entrant','entrant',b_entrant)),
 'result',CASE WHEN status='completed' THEN jsonb_build_object('scores',jsonb_build_array(score_a,score_b),'winnerPublicId',winner->>'publicId',
 'decision',CASE WHEN outcome IN ('score','forfeit','tiebreak') THEN jsonb_build_object('method',outcome) END) END
 )) ORDER BY group_id,round,id) AS matches FROM fixtures
), seed AS (
 SELECT s.stats,s.ordered_player_ids,s.metric FROM private.p09_group_seeding s JOIN stage t ON t.id=s.tournament_id ORDER BY s.revision DESC LIMIT 1
), seed_entries AS (
 SELECT o.ordinality AS rank, i.entrant, (o.ordinality-1)/8+1 pot, (a.value->>'games_played')::int games, (a.value->>'games_won')::int wins
 FROM seed s CROSS JOIN LATERAL jsonb_array_elements_text(s.ordered_player_ids) WITH ORDINALITY o
 JOIN identity i ON i.player_id::text=o.value
 CROSS JOIN LATERAL jsonb_array_elements(s.stats) a WHERE a.value->>'player_id'=o.value
), seed_doc AS (
 SELECT jsonb_agg(jsonb_build_object('rank',rank,'pot',pot,'entrant',entrant,'gamesPlayed',games,'gamesWon',wins,'winRate',CASE WHEN games>0 THEN round(100.0*wins/games,2) END) ORDER BY rank) entries,
 jsonb_agg(entrant ORDER BY rank) roster FROM seed_entries HAVING count(*)=32 AND count(DISTINCT rank)=32 AND count(DISTINCT entrant->>'publicId')=32
), valid AS (
 SELECT 1 FROM stage WHERE (SELECT count(*) FROM identity)=32 AND (SELECT count(*) FROM entrants)=32
 AND (SELECT count(DISTINCT player_id) FROM entrants)=32 AND (SELECT count(*) FROM grouping)=8
 AND NOT EXISTS(SELECT FROM grouping WHERE jsonb_array_length(entrants)<>4)
 AND (SELECT count(*) FROM fixtures)=48
 AND (SELECT count(*) FROM public.matches WHERE tournament_id=event AND p03_group_id IS NOT NULL)=48
 AND NOT EXISTS(SELECT FROM fixtures WHERE a_id=b_id OR status NOT IN ('scheduled','completed') OR (winner_id IS NOT NULL AND winner_id NOT IN(a_id,b_id)))
)
SELECT CASE WHEN EXISTS(SELECT FROM valid) THEN
 (doc-'liveGroupStage')||jsonb_build_object('groups',(SELECT jsonb_agg(jsonb_build_object('id',group_id,'entrants',entrants,'standings',standings,'qualifiers',qualifiers) ORDER BY group_order) FROM grouping),
 'groupMatches',(SELECT matches FROM match_docs),'groupFinalized',(SELECT finalized FROM stage),'gameCode','football','groupDrawAllowed',(SELECT draw_allowed FROM stage))
 ||coalesce((SELECT jsonb_build_object('seeding',jsonb_build_object('metric',(SELECT metric FROM seed),'entries',entries),'roster',roster) FROM seed_doc),'{}'::jsonb)
 ELSE doc-'liveGroupStage' END
$function$
;

CREATE OR REPLACE FUNCTION private.p08_read_publication(event_id uuid)
 RETURNS TABLE(id uuid, title text, status text, archived boolean, team boolean, document jsonb, published_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select t.id,live.document->>'title',private.cm128_public_display_status(t.id,t.status::text),
    coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed',
    coalesce((live.document->>'team')::boolean,false),
    (case when coalesce(t.platform_settings->>'publicBracket'='true',false)
       then case when event_id='3e8240e1-b35f-448f-9224-1e6d4c85cd0b'::uuid and live.document->>'groupFinalized'='false'
       then private.cm145_football_pending_bracket(t.id,live.document)
       when event_id is not null and live.document->>'groupFinalized'='true' and live.document ? 'seeding'
       then private.cm143_live_grouped_knockout(t.id,private.cm134_project_missing_public_knockout(t.id,live.document))
       when event_id is not null then case when t.status in ('ongoing','completed') then private.p08_live_solo_knockout_results(t.id,private.p08_public_knockout_identity(t.id,private.cm134_project_missing_public_knockout(t.id,live.document))) else private.p08_public_knockout_identity(t.id,private.cm134_project_missing_public_knockout(t.id,live.document)) end else live.document end else live.document-'bracket'-'knockoutMatches'-'podium' end)
       || jsonb_build_object('status',private.cm128_public_display_status(t.id,t.status::text),'archived',coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed')
       || case when event_id is not null
           and t.id in ('3e8240e1-b35f-448f-9224-1e6d4c85cd0b'::uuid,'1b55621a-a63d-4e98-afa5-ed2942a4b070'::uuid)
           and t.status in ('published','ongoing')
           and coalesce(t.platform_settings->>'p05_archived','false')<>'true'
           and coalesce(t.platform_settings->>'publicBracket','false')<>'true'
           and t.platform_settings->>'participation'='individual'
           and not coalesce((live.document->>'team')::boolean,false)
           and not (live.document ?| array['groups','groupMatches','bracket','knockoutMatches','podium'])
           then jsonb_build_object('roster',coalesce((
             select jsonb_agg(jsonb_build_object(
               'publicId','E'||r.rn::text,
               'displayName',coalesce(nullif(r.safe_name,''),'شرکت‌کننده '||translate(r.rn::text,'0123456789','۰۱۲۳۴۵۶۷۸۹'))
             ) order by r.rn)
             from (
               select row_number() over (order by registration.id) as rn,
                 left(btrim(regexp_replace(coalesce(registration.display_name,''),U&'[\0001-\001F\007F\202A-\202E\2066-\2069]','','g')),120) as safe_name
               from public.registrations registration
               where registration.tournament_id=t.id
                 and registration.status in ('approved','registered')
                 and not registration.is_reserve
             ) r
           ),'[]'::jsonb))
           else '{}'::jsonb end,
    p.published_at
 from private.p06_publication p join public.tournaments t on t.id=p.tournament_id
 cross join lateral (select case when event_id is not null then private.cm143_live_football_groups(t.id,p.document) else p.document end as document offset 0) live
 where p.active and private.is_tournament_public(t.id)
   and exists(select from private.p02_registration_config c where c.tournament_id=t.id)
   and (event_id is null or t.id=event_id)
$function$
;

set check_function_bodies=on;
