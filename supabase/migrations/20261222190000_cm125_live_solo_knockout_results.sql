-- CM125: an explicitly published solo knockout result view follows the locked
-- authoritative draw. The owner's snapshot/section choices and scoring data
-- are never mutated by public reads. Telegram snapshots remain unchanged.
create or replace function private.p08_live_solo_knockout_results(event uuid, doc jsonb)
returns jsonb language plpgsql stable set search_path to '' as $$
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
$$;
revoke all on function private.p08_live_solo_knockout_results(uuid,jsonb) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION private.p08_read_publication(event_id uuid)
 RETURNS TABLE(id uuid, title text, status text, archived boolean, team boolean, document jsonb, published_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select t.id,p.document->>'title',t.status::text,
    coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed',
    coalesce((p.document->>'team')::boolean,false),
    (case when coalesce(t.platform_settings->>'publicBracket'='true',false)
       then case when event_id is not null then case when t.status in ('ongoing','completed') then private.p08_live_solo_knockout_results(t.id,private.p08_public_knockout_identity(t.id,p.document)) else private.p08_public_knockout_identity(t.id,p.document) end else p.document end else p.document-'bracket'-'knockoutMatches'-'podium' end)
       || jsonb_build_object('status',t.status,'archived',coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed')
       || case when event_id is not null
           and t.id in ('3e8240e1-b35f-448f-9224-1e6d4c85cd0b'::uuid,'1b55621a-a63d-4e98-afa5-ed2942a4b070'::uuid)
           and t.status in ('published','ongoing')
           and coalesce(t.platform_settings->>'p05_archived','false')<>'true'
           and coalesce(t.platform_settings->>'publicBracket','false')<>'true'
           and t.platform_settings->>'participation'='individual'
           and not coalesce((p.document->>'team')::boolean,false)
           and not (p.document ?| array['groups','groupMatches','bracket','knockoutMatches','podium'])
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
 where p.active and private.is_tournament_public(t.id)
   and exists(select from private.p02_registration_config c where c.tournament_id=t.id)
   and (event_id is null or t.id=event_id)
$function$
;
