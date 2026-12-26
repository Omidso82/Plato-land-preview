-- Candidate only, never automatically applied. Preserves active publication and owner-controlled publicBracket.
-- For a reconstructed solo knockout only, initialize the previously missing podium so live results can be resolved.
-- Complete-display status accepts the same validated fallback; no lifecycle or data mutation.
begin;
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
    'byeCount',draw->'bye_count','matches',matches))
    || case when doc->>'format'='knockout_only' and doc->>'team'='false'
       then jsonb_build_object('podium','[]'::jsonb) else '{}'::jsonb end;

exception when data_exception then return doc;
end
$function$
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
     and (
       (jsonb_typeof(p.document->'podium')='array'
        and jsonb_typeof(p.document->'knockoutMatches')='array'
        and jsonb_typeof(p.document->'bracket'->'matches')='array')
       or (c.rules->>'format'='knockout_only' and not (c.rules ? 'team')
         and not (p.document ?| array['podium','knockoutMatches','bracket'])
         and jsonb_typeof(private.cm134_project_missing_public_knockout(t.id,p.document)->'podium')='array')
     )
     and private.cm128_complete_draw(d.draw,d.revision,c.rules,
         exists(select 1 from private.p03_group_stage g where g.tournament_id=t.id and g.finalized))
 ) then 'completed' else official_status end
$function$
;
commit;
