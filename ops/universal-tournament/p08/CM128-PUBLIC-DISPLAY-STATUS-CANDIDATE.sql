-- CM128: public status only. No tournament/series lifecycle, result or permission writes.
create function private.cm128_complete_draw(draw jsonb, revision integer, rules jsonb, groups_finalized boolean)
returns boolean language plpgsql immutable set search_path = '' as $$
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
end $$;
revoke all on function private.cm128_complete_draw(jsonb,integer,jsonb,boolean) from public, anon, authenticated, service_role;
create function private.cm128_public_display_status(event_id uuid, official_status text)
returns text language sql stable set search_path = '' as $$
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
$$;
revoke all on function private.cm128_public_display_status(uuid,text) from public, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION private.p08_read_publication(event_id uuid)
 RETURNS TABLE(id uuid, title text, status text, archived boolean, team boolean, document jsonb, published_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select t.id,p.document->>'title',private.cm128_public_display_status(t.id,t.status::text),
    coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed',
    coalesce((p.document->>'team')::boolean,false),
    (case when coalesce(t.platform_settings->>'publicBracket'='true',false)
       then case when event_id is not null then case when t.status in ('ongoing','completed') then private.p08_live_solo_knockout_results(t.id,private.p08_public_knockout_identity(t.id,p.document)) else private.p08_public_knockout_identity(t.id,p.document) end else p.document end else p.document-'bracket'-'knockoutMatches'-'podium' end)
       || jsonb_build_object('status',private.cm128_public_display_status(t.id,t.status::text),'archived',coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed')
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
    'status', private.cm128_public_display_status(t.id,t.status::text),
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
-- Synthetic JSON assertions, no fixture rows in production.
do $$
declare
 rules jsonb:='{"rules_revision":1,"format":"knockout_only","knockout":{"third_place":false}}';
 m jsonb:='{"key":"F","stage":"final","slot_one":{"registration_id":"a"},"slot_two":{"registration_id":"b"},"winner_registration_id":"a","p04_decision":{"kind":"score","scores":[5,0]}}';
 draw jsonb;
begin
 draw:=jsonb_build_object('p04_revision',2,'p04_rules_revision',1,'matches',jsonb_build_array(m));
 if not private.cm128_complete_draw(draw,2,rules,false) then raise exception 'CM128 complete final not recognized'; end if;
 if private.cm128_complete_draw(jsonb_set(draw,'{matches,0,winner_registration_id}','null'::jsonb),2,rules,false) then raise exception 'CM128 pending winner accepted'; end if;
 if private.cm128_complete_draw(jsonb_set(draw,'{matches,0,p04_decision}','{"kind":"review_pending"}'::jsonb),2,rules,false) then raise exception 'CM128 review pending accepted'; end if;
 if private.cm128_complete_draw(draw,3,rules,false) then raise exception 'CM128 stale revision accepted'; end if;
 if private.cm128_complete_draw(draw,2,jsonb_set(rules,'{knockout,third_place}','true'),false) then raise exception 'CM128 missing third place accepted'; end if;
 if not private.cm128_complete_draw(jsonb_set(draw,'{matches}',jsonb_build_array(m,m||'{"key":"T","stage":"third_place","winner_registration_id":"b"}')),2,jsonb_set(rules,'{knockout,third_place}','true'),false) then raise exception 'CM128 complete third place rejected'; end if;
 if private.cm128_complete_draw(draw,2,jsonb_set(rules,'{format}','"groups_knockout"'),false) then raise exception 'CM128 unfinalized groups accepted'; end if;
 if not private.cm128_complete_draw(draw,2,jsonb_set(rules,'{format}','"groups_knockout"'),true) then raise exception 'CM128 finalized groups rejected'; end if;
 if private.cm128_complete_draw(jsonb_set(draw,'{matches,0,winner_registration_id}','"c"'),2,rules,false) then raise exception 'CM128 unknown winner accepted'; end if;
 if private.cm128_complete_draw(jsonb_set(draw,'{matches}',jsonb_build_array(m,m||'{"key":"R4-1","stage":"R4","winner_registration_id":null}')),2,rules,false) then raise exception 'CM128 unfinished round accepted'; end if;
 if private.cm128_public_display_status('00000000-0000-0000-0000-000000000000','ongoing')<>'ongoing' then raise exception 'CM128 missing event accepted'; end if;
 if private.cm128_public_display_status('00000000-0000-0000-0000-000000000000','cancelled')<>'cancelled' then raise exception 'CM128 cancelled changed'; end if;
end $$;
