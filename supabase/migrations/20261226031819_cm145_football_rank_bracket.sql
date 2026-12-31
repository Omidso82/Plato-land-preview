-- CM145: Football S1 only. Persist a one-time rank-slot draw without creating phantom entrants.
-- Group draw checksum: 53d9562ee37f6b87cb12c8b87e41230d.
CREATE FUNCTION private.cm145_football_rank_plan()
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path TO '' AS $plan$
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
$plan$;
REVOKE ALL ON FUNCTION private.cm145_football_rank_plan() FROM PUBLIC,anon,authenticated,service_role;

-- Read-only public extension, called solely by the existing restricted publication reader.
CREATE FUNCTION private.cm145_football_pending_bracket(event uuid, doc jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO '' AS $pending$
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
$pending$;
REVOKE ALL ON FUNCTION private.cm145_football_pending_bracket(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Same ranking contract as readGroupStage: points, differential, goals, tied-set head-to-head.
-- Independent of public publication controls. Only finalized, complete locked roster qualifies.
CREATE FUNCTION private.cm145_football_qualifiers(event uuid, group_doc jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SET search_path TO '' AS $qual$
WITH entrants AS MATERIALIZED (
 SELECT g.value->>'id' internal_group,chr(64+substring(g.value->>'id',2)::int) group_id,g.ordinality group_order,
 r.player_id, jsonb_build_object('registration_id',r.id,'plato_id',r.plato_id,
 'display_name',coalesce(nullif(btrim(to_jsonb(r)->>'team_name'),''),nullif(btrim(r.display_name),''),r.plato_id)) entrant
 FROM jsonb_array_elements(group_doc) WITH ORDINALITY g
 CROSS JOIN LATERAL jsonb_array_elements(g.value->'entrants') e
 JOIN public.registrations r ON r.player_id::text=e.value->>'playerId' AND r.tournament_id=event
 WHERE g.value->>'id' ~ '^G[1-8]$' AND r.status IN ('approved','registered') AND NOT r.is_reserve
), fixtures AS MATERIALIZED (
 SELECT m.p03_group_id internal_group,m.status,m.p03_outcome outcome,m.player_one_id a_id,m.player_two_id b_id,m.winner_id,
 m.player_one_score score_a,m.player_two_score score_b
 FROM public.matches m JOIN entrants a ON a.player_id=m.player_one_id AND a.internal_group=m.p03_group_id
 JOIN entrants b ON b.player_id=m.player_two_id AND b.internal_group=m.p03_group_id
 WHERE m.tournament_id=event AND m.p03_group_id IS NOT NULL AND NOT coalesce(m.p03_playoff,false)
), sides AS (
 SELECT internal_group,a_id id,b_id opponent,status,outcome,winner_id,score_a gf,score_b ga FROM fixtures
 UNION ALL SELECT internal_group,b_id,a_id,status,outcome,winner_id,score_b,score_a FROM fixtures
), totals AS (
 SELECT e.internal_group,e.group_id,e.group_order,e.player_id,e.entrant,count(x.id)::int played,
 coalesce(sum(CASE WHEN x.outcome IS DISTINCT FROM 'double_no_show' AND x.gf IS NOT NULL AND x.ga IS NOT NULL THEN x.gf ELSE 0 END),0)::int gf,
 coalesce(sum(CASE WHEN x.outcome IS DISTINCT FROM 'double_no_show' AND x.gf IS NOT NULL AND x.ga IS NOT NULL THEN x.ga ELSE 0 END),0)::int ga,
 count(x.id) FILTER(WHERE x.outcome IS DISTINCT FROM 'double_no_show' AND x.winner_id=e.player_id)::int*3 points
 FROM entrants e LEFT JOIN sides x ON x.id=e.player_id AND x.internal_group=e.internal_group
 GROUP BY e.internal_group,e.group_id,e.group_order,e.player_id,e.entrant
), h2h AS (
 SELECT a.*, (SELECT count(*)*3 FROM sides x JOIN totals o ON o.player_id=x.opponent AND o.internal_group=a.internal_group
 WHERE x.id=a.player_id AND x.internal_group=a.internal_group AND x.outcome IS DISTINCT FROM 'double_no_show' AND x.winner_id=a.player_id
 AND (o.points,o.gf-o.ga,o.gf)=(a.points,a.gf-a.ga,a.gf)) head_points FROM totals a
), ranked AS (
 SELECT *,rank() OVER(PARTITION BY internal_group ORDER BY points DESC,gf-ga DESC,gf DESC,head_points DESC) rank FROM h2h
), valid AS (
 SELECT 1 WHERE event='3e8240e1-b35f-448f-9224-1e6d4c85cd0b'::uuid
 AND (SELECT count(*) FROM entrants)=32 AND (SELECT count(DISTINCT player_id) FROM entrants)=32
 AND (SELECT count(DISTINCT internal_group) FROM entrants)=8
 AND NOT EXISTS(SELECT 1 FROM entrants GROUP BY internal_group HAVING count(*)<>4)
 AND (SELECT count(*) FROM fixtures)=48
 AND (SELECT count(*) FROM public.matches WHERE tournament_id=event AND p03_group_id IS NOT NULL)=48
 AND NOT EXISTS(SELECT 1 FROM fixtures WHERE status IS DISTINCT FROM 'completed' OR a_id=b_id
 OR (outcome IS DISTINCT FROM 'double_no_show' AND (winner_id IS NULL OR winner_id NOT IN(a_id,b_id))))
 AND NOT EXISTS(SELECT 1 FROM totals WHERE played<>3)
 AND (SELECT count(*) FROM ranked WHERE rank IN (1,2))=16
 AND NOT EXISTS(SELECT 1 FROM ranked WHERE rank IN (1,2) GROUP BY internal_group,rank HAVING count(*)<>1)
)
SELECT CASE WHEN EXISTS(SELECT 1 FROM valid) THEN jsonb_object_agg(group_id||rank::text,entrant) END FROM ranked WHERE rank IN (1,2)
$qual$;
REVOKE ALL ON FUNCTION private.cm145_football_qualifiers(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Pure conversion; real names are inserted only after official qualification.
CREATE FUNCTION private.cm145_football_materialize(qualifiers jsonb, group_revision int)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path TO '' AS $build$
DECLARE plan jsonb:=private.cm145_football_rank_plan(); raw jsonb; s jsonb; slots jsonb; matches jsonb:='[]'; ids jsonb; n int; group_key text;
BEGIN
 IF jsonb_typeof(qualifiers) IS DISTINCT FROM 'object' OR group_revision<1 THEN RAISE EXCEPTION 'CM145 qualification incomplete'; END IF;
 SELECT count(DISTINCT value->>'registration_id') INTO n FROM jsonb_each(qualifiers);
 IF n<>16 OR (SELECT count(*) FROM jsonb_each(qualifiers))<>16 THEN RAISE EXCEPTION 'CM145 qualification incomplete'; END IF;
 SELECT jsonb_agg(qualifiers->(chr(64+g)||r::text)->>'registration_id' ORDER BY g,r) INTO ids
 FROM generate_series(1,8) g CROSS JOIN generate_series(1,2) r;
 IF ids @> '[null]'::jsonb THEN RAISE EXCEPTION 'CM145 missing rank'; END IF;
 FOR raw IN SELECT value FROM jsonb_array_elements(plan) LOOP
   slots:='[]';
   FOR s IN SELECT value FROM jsonb_array_elements(raw->'slots') LOOP
     IF s->>'kind'='group_rank' THEN
       group_key:=(s->>'groupId')||(s->>'rank');
       IF qualifiers->group_key IS NULL THEN RAISE EXCEPTION 'CM145 missing qualifier'; END IF;
       slots:=slots||jsonb_build_array(qualifiers->group_key);
     ELSE slots:=slots||jsonb_build_array(jsonb_build_object('source_match',s->>'matchId','source_outcome',s->>'kind'));
     END IF;
   END LOOP;
   matches:=matches||jsonb_build_array(jsonb_build_object('key',raw->>'matchId','round',raw->'round','stage',raw->>'stage',
   'slot_one',slots->0,'slot_two',slots->1,'score_one',NULL,'score_two',NULL,'winner_registration_id',NULL));
 END LOOP;
 RETURN jsonb_build_object('entrant_count',16,'main_round_size',16,'preliminary_count',0,'bye_count',0,'bye_entrants','[]'::jsonb,
 'p04_revision',1,'p04_rules_revision',2,'p04_group_revision',group_revision,'p04_group_slots',ids,'matches',matches);
END
$build$;
REVOKE ALL ON FUNCTION private.cm145_football_materialize(jsonb,int) FROM PUBLIC,anon,authenticated,service_role;

-- Scope escalation only to the official group-finalization operation, same permission as existing writer.
CREATE FUNCTION private.cm145_football_on_group_finalize()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $trigger$
DECLARE q jsonb; d jsonb; actor uuid:=auth.uid();
BEGIN
 IF NEW.tournament_id IS DISTINCT FROM '3e8240e1-b35f-448f-9224-1e6d4c85cd0b'::uuid OR OLD.finalized OR NOT NEW.finalized THEN RETURN NEW; END IF;
 IF EXISTS(SELECT 1 FROM public.tournament_knockout_draws WHERE tournament_id=NEW.tournament_id) THEN RETURN NEW; END IF;
 IF actor IS NULL OR NOT private.can_manage_tournament_section(NEW.tournament_id,'results') THEN RAISE EXCEPTION 'CM145 scoped results permission required' USING ERRCODE='42501'; END IF;
 IF md5(NEW.groups::text)<>'53d9562ee37f6b87cb12c8b87e41230d' OR NOT EXISTS(
 SELECT 1 FROM private.p02_registration_config c JOIN public.tournaments t ON t.id=c.tournament_id
 WHERE c.tournament_id=NEW.tournament_id AND c.roster_locked_at IS NOT NULL AND NOT t.registration_open
 AND t.status IN ('published','ongoing') AND c.rules->>'rules_revision'='2'
 AND c.rules->>'game_code'='football' AND c.rules->>'format'='groups_knockout'
 AND c.rules->'group'->'points'='{"win":3,"draw":0,"loss":0}'::jsonb
 AND c.rules#>>'{group,score,allow_draw}'='false'
 AND c.rules->'group'->'tie_breakers'='["score_difference","score_for","head_to_head"]'::jsonb
 AND c.rules#>>'{group,unresolved_tie}'='hold' AND c.rules#>>'{knockout,third_place}'='true')
 THEN RAISE EXCEPTION 'CM145 group draw or rules changed; review required'; END IF;
 q:=private.cm145_football_qualifiers(NEW.tournament_id,NEW.groups);
 d:=private.cm145_football_materialize(q,NEW.revision);
 INSERT INTO public.tournament_knockout_draws(tournament_id,draw,revision,locked_by) VALUES(NEW.tournament_id,d,1,actor);
 RETURN NEW;
END
$trigger$;
REVOKE ALL ON FUNCTION private.cm145_football_on_group_finalize() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER cm145_football_on_group_finalize AFTER UPDATE OF finalized ON private.p03_group_stage
FOR EACH ROW WHEN (NEW.tournament_id='3e8240e1-b35f-448f-9224-1e6d4c85cd0b'::uuid AND NOT OLD.finalized AND NEW.finalized)
EXECUTE FUNCTION private.cm145_football_on_group_finalize();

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

-- Transactional deployment assertions: prevent any partial or stale installation.
DO $check$
DECLARE p jsonb; q jsonb; d jsonb; n int; pub jsonb;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM private.p03_group_stage s JOIN public.tournaments t ON t.id=s.tournament_id
 WHERE s.tournament_id='3e8240e1-b35f-448f-9224-1e6d4c85cd0b'::uuid AND NOT s.finalized AND md5(s.groups::text)='53d9562ee37f6b87cb12c8b87e41230d'
 AND t.platform_settings->>'publicBracket'='true')
 OR EXISTS(SELECT 1 FROM public.tournament_knockout_draws WHERE tournament_id='3e8240e1-b35f-448f-9224-1e6d4c85cd0b'::uuid) THEN
 RAISE EXCEPTION 'CM145 stale event'; END IF;
 p:=private.cm145_football_rank_plan();
 IF jsonb_array_length(p)<>16 OR (SELECT count(DISTINCT m->>'matchId') FROM jsonb_array_elements(p) m)<>16
 OR (SELECT count(*) FROM jsonb_array_elements(p) m WHERE m->>'stage'='R16')<>8
 OR (SELECT count(*) FROM jsonb_array_elements(p) m WHERE m->>'stage'='R8')<>4
 OR (SELECT count(*) FROM jsonb_array_elements(p) m WHERE m->>'stage'='R4')<>2
 OR (SELECT count(*) FROM jsonb_array_elements(p) m WHERE m->>'stage'='final')<>1
 OR (SELECT count(*) FROM jsonb_array_elements(p) m WHERE m->>'stage'='third_place')<>1
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p) m WHERE m->>'stage'='R16' AND m->'slots'->0->>'groupId'=m->'slots'->1->>'groupId')
 OR (SELECT count(DISTINCT (s->>'groupId')||(s->>'rank')) FROM jsonb_array_elements(p) m CROSS JOIN LATERAL jsonb_array_elements(m->'slots') s WHERE s->>'kind'='group_rank')<>16
 THEN RAISE EXCEPTION 'CM145 rank graph invalid'; END IF;
 SELECT jsonb_object_agg(chr(64+g)||r::text,jsonb_build_object('registration_id','synthetic-'||g||'-'||r,'display_name','synthetic','plato_id','synthetic')) INTO q
 FROM generate_series(1,8) g CROSS JOIN generate_series(1,2) r;
 d:=private.cm145_football_materialize(q,49);
 IF jsonb_array_length(d->'matches')<>16 OR jsonb_array_length(d->'p04_group_slots')<>16
 OR d->'matches'->0->'slot_one'->>'registration_id'<>'synthetic-5-1'
 OR d->'matches'->0->'slot_two'->>'registration_id'<>'synthetic-3-2'
 OR d->'matches'->14->'slot_one'->>'source_outcome'<>'loser'
 OR d->'matches'->15->'slot_one'->>'source_outcome'<>'winner'
 THEN RAISE EXCEPTION 'CM145 synthetic materialization invalid'; END IF;
 SELECT document INTO pub FROM private.p08_read_publication('3e8240e1-b35f-448f-9224-1e6d4c85cd0b'::uuid);
 IF jsonb_array_length(pub->'knockoutMatches') IS DISTINCT FROM 16 OR jsonb_array_length(pub->'groups') IS DISTINCT FROM 8
 OR jsonb_array_length(pub->'groupMatches') IS DISTINCT FROM 48 OR pub->>'groupFinalized' IS DISTINCT FROM 'false'
 THEN RAISE EXCEPTION 'CM145 public projection invalid'; END IF;
END
$check$;
