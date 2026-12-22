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
CREATE OR REPLACE FUNCTION public.tournament_public_experience(p_tournament_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'title', t.title,
    'game', t.game_type,
    'description', t.description,
    'rules', t.rules,
    'capacity', t.capacity,
    'prize', coalesce(t.prize_details->>'text', t.prize_details->>'display'),
    'starts_at', t.starts_at,
    'registration_starts_at', t.registration_starts_at,
    'status', t.status,
    'registration_available', coalesce(
      t.status = 'published' and t.registration_open
      and (t.registration_starts_at is null or t.registration_starts_at <= now())
      and (t.registration_ends_at is null or t.registration_ends_at > now())
      and (t.starts_at is null or t.starts_at > now())
      and d.locked_at is null, false),
    'registration_upcoming', coalesce(
      t.status = 'published' and t.registration_open and t.registration_starts_at > now()
      and (t.registration_ends_at is null or t.registration_ends_at > now())
      and (t.starts_at is null or t.starts_at > now())
      and d.locked_at is null, false),
    'bracket', case when projection.bracket is not null then
      jsonb_set(projection.bracket, '{matches}', (
        select coalesce(jsonb_agg(public_match.value || jsonb_build_object(
          'feeders', jsonb_build_array(
            case when stored.value->'slot_one' ? 'source_match' then jsonb_build_object(
              'match_key', stored.value->'slot_one'->>'source_match',
              'outcome', coalesce(stored.value->'slot_one'->>'source_outcome', 'winner')
            ) end,
            case when stored.value->'slot_two' ? 'source_match' then jsonb_build_object(
              'match_key', stored.value->'slot_two'->>'source_match',
              'outcome', coalesce(stored.value->'slot_two'->>'source_outcome', 'winner')
            ) end
          )
        ) order by public_match.ordinality), '[]'::jsonb)
        from jsonb_array_elements(projection.bracket->'matches') with ordinality as public_match(value, ordinality)
        left join lateral (
          select item.value from jsonb_array_elements(d.draw->'matches') as item(value)
          where item.value->>'key' = public_match.value->>'key'
          limit 1
        ) stored on true
      )) end
  )
  from public.tournaments t
  left join public.tournament_knockout_draws d on d.tournament_id = t.id
  cross join lateral (select public.tournament_knockout_public_bracket(t.id) as bracket) projection
  where t.id = p_tournament_id
    and t.status in ('published', 'ongoing', 'completed', 'cancelled')
    and private.is_tournament_public(t.id);
$function$
;
drop function private.cm128_public_display_status(uuid,text);
drop function private.cm128_complete_draw(jsonb,integer,jsonb,boolean);
