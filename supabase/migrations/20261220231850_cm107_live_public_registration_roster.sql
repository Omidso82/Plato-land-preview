-- CM107: render current approved non-reserve registration roster for the two
-- owner-approved individual events on the restricted public detail route only.
-- Leave immutable publication, delivery, official match and archive snapshots unchanged.
-- No new grants or public RPC, and no writes to tournament data.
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
       then p.document else p.document-'bracket'-'knockoutMatches'-'podium' end)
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
$function$;
