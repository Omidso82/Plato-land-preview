DO $guard$ BEGIN
 IF pg_get_functiondef('private.p08_read_publication(uuid)'::regprocedure) IS DISTINCT FROM $old$CREATE OR REPLACE FUNCTION private.p08_read_publication(event_id uuid)
 RETURNS TABLE(id uuid, title text, status text, archived boolean, team boolean, document jsonb, published_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select t.id,p.document->>'title',private.cm128_public_display_status(t.id,t.status::text),
    coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed',
    coalesce((p.document->>'team')::boolean,false),
    (case when coalesce(t.platform_settings->>'publicBracket'='true',false)
       then case when event_id is not null then case when t.status in ('ongoing','completed') then private.p08_live_solo_knockout_results(t.id,private.p08_public_knockout_identity(t.id,private.cm134_project_missing_public_knockout(t.id,p.document))) else private.p08_public_knockout_identity(t.id,private.cm134_project_missing_public_knockout(t.id,p.document)) end else p.document end else p.document-'bracket'-'knockoutMatches'-'podium' end)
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
$old$ THEN
 RAISE EXCEPTION 'Public read baseline changed'; END IF;
END $guard$;
CREATE FUNCTION private.cm143_live_football_groups(event uuid, doc jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $fn$
WITH stage AS MATERIALIZED (
  SELECT t.id,s.groups,s.finalized FROM public.tournaments t
  JOIN private.p02_registration_config c ON c.tournament_id=t.id
  JOIN private.p03_group_stage s ON s.tournament_id=t.id
  WHERE t.id=event AND doc->>'liveGroupStage'='true' AND doc->>'id'=event::text
    AND doc->>'format'='groups_knockout' AND doc->>'team'='false'
    AND t.status IN ('ongoing','published','completed') AND NOT t.registration_open
    AND private.is_tournament_public(t.id) AND c.roster_locked_at IS NOT NULL
    AND c.rules->>'game_code'='football' AND c.rules->>'format'='groups_knockout'
    AND c.rules->>'seeding'='ranked' AND c.rules->>'capacity_unit'='players'
    AND NOT (c.rules ? 'team') AND c.rules->'group'->'points'='{"win":3,"draw":1,"loss":0}'::jsonb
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
 coalesce(sum(CASE WHEN x.status='completed' AND x.outcome IS DISTINCT FROM 'double_no_show' THEN CASE WHEN x.winner_id=e.player_id THEN 3 WHEN x.winner_id IS NULL THEN 1 ELSE 0 END ELSE 0 END),0)::int points
 FROM entrants e LEFT JOIN sides x ON x.id=e.player_id AND x.internal_group=e.internal_group
 GROUP BY e.internal_group,e.group_id,e.group_order,e.entrant_order,e.player_id,e.entrant
), h2h AS (
 SELECT a.*, CASE WHEN EXISTS(
 SELECT FROM fixtures f JOIN totals t1 ON t1.player_id=f.a_id JOIN totals t2 ON t2.player_id=f.b_id
 WHERE f.internal_group=a.internal_group AND f.status<>'completed'
 AND (t1.points,t1.gf-t1.ga,t1.gf)=(a.points,a.gf-a.ga,a.gf)
 AND (t2.points,t2.gf-t2.ga,t2.gf)=(a.points,a.gf-a.ga,a.gf)
 ) THEN 0 ELSE coalesce((SELECT sum(CASE WHEN x.status='completed' AND x.outcome IS DISTINCT FROM 'double_no_show' THEN CASE WHEN x.winner_id=a.player_id THEN 3 WHEN x.winner_id IS NULL THEN 1 ELSE 0 END ELSE 0 END)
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
 'groupMatches',(SELECT matches FROM match_docs),'groupFinalized',(SELECT finalized FROM stage))
 ||coalesce((SELECT jsonb_build_object('seeding',jsonb_build_object('metric',(SELECT metric FROM seed),'entries',entries),'roster',roster) FROM seed_doc),'{}'::jsonb)
 ELSE doc-'liveGroupStage' END
$fn$;
REVOKE ALL ON FUNCTION private.cm143_live_football_groups(uuid,jsonb) FROM PUBLIC,anon,authenticated,p08_ir_service;
CREATE FUNCTION private.cm143_live_grouped_knockout(event uuid, doc jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $fn$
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
END $fn$;
REVOKE ALL ON FUNCTION private.cm143_live_grouped_knockout(uuid,jsonb) FROM PUBLIC,anon,authenticated,p08_ir_service;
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
       then case when event_id is not null and live.document->>'groupFinalized'='true' and live.document ? 'seeding'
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

