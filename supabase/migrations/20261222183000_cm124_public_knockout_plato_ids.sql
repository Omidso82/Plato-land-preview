-- CM124: add the public game handle only to identities already visible in a
-- published individual knockout snapshot. Never change reference IDs, results,
-- stored snapshots, the draw, or registration records.
create or replace function private.p08_attach_visible_plato_ids(value jsonb, identities jsonb)
returns jsonb language plpgsql immutable set search_path to '' as $$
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
$$;
revoke all on function private.p08_attach_visible_plato_ids(jsonb,jsonb) from public,anon,authenticated;

create or replace function private.p08_public_knockout_identity(event uuid, doc jsonb)
returns jsonb language plpgsql stable set search_path to '' as $$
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
$$;
revoke all on function private.p08_public_knockout_identity(uuid,jsonb) from public,anon,authenticated;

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
       then case when event_id is not null then private.p08_public_knockout_identity(t.id,p.document) else p.document end else p.document-'bracket'-'knockoutMatches'-'podium' end)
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
