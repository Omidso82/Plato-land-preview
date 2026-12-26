DO $guard$ BEGIN IF md5(pg_get_functiondef('private.cm145_football_pending_bracket(uuid,jsonb)'::regprocedure))<>'43c942ba9b5c3fd442cdaeff33ddc02e' OR (SELECT proacl::text FROM pg_proc WHERE oid='private.cm145_football_pending_bracket(uuid,jsonb)'::regprocedure)<>'{postgres=X/postgres}' OR to_regprocedure('private.pl_group4_secured_ranks(jsonb,jsonb,boolean)') IS NOT NULL THEN RAISE EXCEPTION 'unexpected production baseline'; END IF; END $guard$;

CREATE FUNCTION private.pl_group4_secured_ranks(entrants jsonb, fixtures jsonb, allow_draw boolean) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path TO '' AS $function$ 
WITH RECURSIVE ids AS (
 SELECT e->>'publicId' id FROM jsonb_array_elements(entrants) e
), games AS (
 SELECT ord::int n, m->'slots'->0->'entrant'->>'publicId' a,m->'slots'->1->'entrant'->>'publicId' b,
 m->>'status' status,m->'result'->>'winnerPublicId' w,
 (m->'result'->'scores'->>0)::int sa,(m->'result'->'scores'->>1)::int sb
 FROM jsonb_array_elements(fixtures) WITH ORDINALITY t(m,ord)
), valid AS (
 SELECT 1 WHERE (SELECT count(*) FROM ids)=4 AND (SELECT count(DISTINCT id) FROM ids)=4
 AND (SELECT count(*) FROM games)=6 AND (SELECT count(DISTINCT (least(a,b),greatest(a,b))) FROM games)=6
 AND (SELECT count(*) FROM games WHERE status='completed')>=2
 AND NOT EXISTS(SELECT FROM games WHERE a IS NULL OR b IS NULL OR a=b OR a NOT IN(SELECT id FROM ids) OR b NOT IN(SELECT id FROM ids)
 OR status IS NULL OR status NOT IN('scheduled','completed') OR (status='completed' AND NOT (
 coalesce(w=a AND sa=3 AND sb BETWEEN 0 AND 2,false) OR coalesce(w=b AND sb=3 AND sa BETWEEN 0 AND 2,false)
 OR (w IS NULL AND sa IS NULL AND sb IS NULL)
 OR (allow_draw AND w IS NULL AND sa IS NOT NULL AND sb=sa AND sa BETWEEN 0 AND 3))))
 ), options AS (
 SELECT n,a,b,coalesce(sa,0) sa,coalesce(sb,0) sb,
 CASE WHEN w=a THEN 3 WHEN allow_draw AND w IS NULL AND sa IS NOT NULL THEN 1 ELSE 0 END pa,
 CASE WHEN w=b THEN 3 WHEN allow_draw AND w IS NULL AND sb IS NOT NULL THEN 1 ELSE 0 END pb
 FROM games WHERE status='completed'
 UNION ALL SELECT g.n,g.a,g.b,o.sa,o.sb,o.pa,o.pb FROM games g
 CROSS JOIN (VALUES(3,0,3,0),(3,1,3,0),(3,2,3,0),(0,3,0,3),(1,3,0,3),(2,3,0,3),(0,0,0,0),(0,0,1,1),(1,1,1,1),(2,2,1,1),(3,3,1,1)) o(sa,sb,pa,pb)
 WHERE g.status='scheduled' AND (allow_draw OR o.pa<>1)
 ), scenarios(n,path) AS (
 SELECT 0,'[]'::jsonb FROM valid
 UNION ALL SELECT s.n+1,s.path||jsonb_build_array(jsonb_build_array(o.a,o.b,o.sa,o.sb,o.pa,o.pb))
 FROM scenarios s JOIN options o ON o.n=s.n+1
 ), completed AS (
 SELECT row_number() over() scenario,path FROM scenarios WHERE n=6
 ), sides AS MATERIALIZED (
 SELECT scenario,x->>0 id,x->>1 opponent,(x->>2)::int gf,(x->>3)::int ga,(x->>4)::int points FROM completed CROSS JOIN LATERAL jsonb_array_elements(path) x
 UNION ALL SELECT scenario,x->>1,x->>0,(x->>3)::int,(x->>2)::int,(x->>5)::int FROM completed CROSS JOIN LATERAL jsonb_array_elements(path) x
 ), totals AS MATERIALIZED (
 SELECT scenario,id,sum(points) pts,sum(gf) gf,sum(ga) ga FROM sides GROUP BY scenario,id
 ), h2h AS (
 SELECT a.scenario,a.id,a.pts,a.gf,a.ga,coalesce(sum(s.points) FILTER(WHERE (b.pts,b.gf-b.ga,b.gf)=(a.pts,a.gf-a.ga,a.gf)),0) head
 FROM totals a JOIN sides s ON s.scenario=a.scenario AND s.id=a.id JOIN totals b ON b.scenario=s.scenario AND b.id=s.opponent GROUP BY a.scenario,a.id,a.pts,a.gf,a.ga
 ), ranked AS (
 SELECT *,rank() over(PARTITION BY scenario ORDER BY pts DESC,gf-ga DESC,gf DESC,head DESC) lo,
 count(*) over(PARTITION BY scenario,pts,gf-ga,gf,head) tied FROM h2h
 ), bounds AS (
 SELECT id,min(lo) lo,max(lo+tied-1) hi FROM ranked GROUP BY id
 )
 SELECT coalesce(jsonb_object_agg(id,jsonb_build_object('qualified',true,'rank',CASE WHEN lo=hi THEN lo END)) FILTER(WHERE hi<=2),'{}'::jsonb) FROM bounds
 $function$;

CREATE FUNCTION private.pl_group4_public_projection(doc jsonb, plan jsonb, allow_draw boolean)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path TO '' AS $function$
DECLARE g jsonb; e jsonb; match_doc jsonb; slot jsonb; resolved jsonb:='{}'; groups_out jsonb:='[]'; qualifiers jsonb; fixed jsonb; matches_out jsonb:='[]'; diagram jsonb:='[]'; slots jsonb; diagram_slots jsonb; label_slot jsonb; rank_no text;
BEGIN
 IF jsonb_typeof(doc->'groups') IS DISTINCT FROM 'array' OR jsonb_typeof(doc->'groupMatches') IS DISTINCT FROM 'array' OR jsonb_typeof(plan) IS DISTINCT FROM 'array' THEN RETURN doc; END IF;
 FOR g IN SELECT value FROM jsonb_array_elements(doc->'groups') LOOP
   fixed:=private.pl_group4_secured_ranks(g->'entrants',coalesce((SELECT jsonb_agg(m) FROM jsonb_array_elements(doc->'groupMatches') m WHERE m->>'groupId'=g->>'id'),'[]'),allow_draw);
   qualifiers:='[]';
   FOR e IN SELECT value FROM jsonb_array_elements(g->'entrants') LOOP
     IF fixed ? (e->>'publicId') THEN
       qualifiers:=qualifiers||jsonb_build_array(e);
       rank_no:=fixed->(e->>'publicId')->>'rank';
       IF rank_no IN ('1','2') THEN resolved:=resolved||jsonb_build_object((g->>'id')||rank_no,e); END IF;
     END IF;
   END LOOP;
   groups_out:=groups_out||jsonb_build_array(g||jsonb_build_object('securedQualifiers',qualifiers));
 END LOOP;
 FOR match_doc IN SELECT value FROM jsonb_array_elements(plan) LOOP
   slots:='[]'; diagram_slots:='[]';
   FOR slot IN SELECT value FROM jsonb_array_elements(match_doc->'slots') LOOP
     label_slot:=slot;
     IF slot->>'kind'='group_rank' THEN
       e:=resolved->((slot->>'groupId')||(slot->>'rank'));
       IF e IS NOT NULL THEN slot:=slot||jsonb_build_object('entrant',e); label_slot:=slot;
       ELSE label_slot:=slot||jsonb_build_object('entrant',jsonb_build_object('displayName',(CASE slot->>'rank' WHEN '1' THEN 'نفر اول گروه ' ELSE 'نفر دوم گروه ' END)||(slot->>'groupId')));
       END IF;
     END IF;
     slots:=slots||jsonb_build_array(slot); diagram_slots:=diagram_slots||jsonb_build_array(label_slot);
   END LOOP;
   matches_out:=matches_out||jsonb_build_array(match_doc||jsonb_build_object('slots',slots));
   diagram:=diagram||jsonb_build_array(match_doc||jsonb_build_object('slots',diagram_slots));
 END LOOP;
 RETURN doc||jsonb_build_object('groups',groups_out,'knockoutMatches',matches_out,'bracket',jsonb_build_object('tournamentId',doc->'id','sourceRevision',doc->'revision','entrantCount',16,'mainRoundSize',16,'preliminaryCount',0,'byeCount',0,'matches',diagram));
END
$function$;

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
 IF NOT EXISTS(SELECT 1 FROM private.p02_registration_config c WHERE c.tournament_id=event AND c.rules->'group'->'points'='{"win":3,"draw":0,"loss":0}'::jsonb AND c.rules#>>'{group,score,allow_draw}'='false' AND c.rules#>>'{group,score,winner_min}'='3' AND c.rules#>>'{group,score,max}'='3' AND c.rules#>>'{group,score,loser_max}'='2' AND c.rules->'group'->'tie_breakers'='["score_difference","score_for","head_to_head"]'::jsonb AND c.rules#>>'{group,unresolved_tie}'='hold' AND c.rules#>>'{group,size}'='4' AND c.rules#>>'{group,qualifiers}'='2' AND c.rules#>>'{group,legs}'='1') THEN RETURN doc; END IF;
 RETURN private.pl_group4_public_projection(doc,private.cm145_football_rank_plan(),false);
END
$function$;

REVOKE ALL ON FUNCTION private.pl_group4_secured_ranks(jsonb,jsonb,boolean), private.pl_group4_public_projection(jsonb,jsonb,boolean) FROM PUBLIC,anon,authenticated,service_role;
DO $acl$ BEGIN IF EXISTS(SELECT FROM pg_proc p WHERE oid IN ('private.pl_group4_secured_ranks(jsonb,jsonb,boolean)'::regprocedure,'private.pl_group4_public_projection(jsonb,jsonb,boolean)'::regprocedure,'private.cm145_football_pending_bracket(uuid,jsonb)'::regprocedure) AND (pg_get_userbyid(proowner)<>'postgres' OR proacl::text IS DISTINCT FROM '{postgres=X/postgres}')) THEN RAISE EXCEPTION 'unexpected function permissions'; END IF; END $acl$;

DO $test$ DECLARE c record; actual jsonb; BEGIN
FOR c IN SELECT * FROM jsonb_to_recordset($data$[{"label":"unplayed","entrants":[{"publicId":"P0"},{"publicId":"P1"},{"publicId":"P2"},{"publicId":"P3"}],"fixtures":[{"status":"scheduled","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}]}],"allow_draw":false,"expected":{}},{"label":"one win","entrants":[{"publicId":"P0"},{"publicId":"P1"},{"publicId":"P2"},{"publicId":"P3"}],"fixtures":[{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"scheduled","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}]}],"allow_draw":false,"expected":{}},{"label":"three wins","entrants":[{"publicId":"P0"},{"publicId":"P1"},{"publicId":"P2"},{"publicId":"P3"}],"fixtures":[{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}]}],"allow_draw":false,"expected":{"P0":{"rank":1,"qualified":true}}},{"label":"two wins","entrants":[{"publicId":"P0"},{"publicId":"P1"},{"publicId":"P2"},{"publicId":"P3"}],"fixtures":[{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"scheduled","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}]}],"allow_draw":false,"expected":{}},{"label":"all completed","entrants":[{"publicId":"P0"},{"publicId":"P1"},{"publicId":"P2"},{"publicId":"P3"}],"fixtures":[{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P1"}},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P1"}},{"status":"completed","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P2"}}],"allow_draw":false,"expected":{"P0":{"rank":1,"qualified":true},"P1":{"rank":2,"qualified":true}}},{"label":"corrected","entrants":[{"publicId":"P0"},{"publicId":"P1"},{"publicId":"P2"},{"publicId":"P3"}],"fixtures":[{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}],"result":{"scores":[0,3],"winnerPublicId":"P1"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}]}],"allow_draw":false,"expected":{}},{"label":"both rank locked","entrants":[{"publicId":"P0"},{"publicId":"P1"},{"publicId":"P2"},{"publicId":"P3"}],"fixtures":[{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P1"}},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P1"}},{"status":"scheduled","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}]}],"allow_draw":false,"expected":{"P0":{"rank":1,"qualified":true},"P1":{"rank":2,"qualified":true}}},{"label":"three tied","entrants":[{"publicId":"P0"},{"publicId":"P1"},{"publicId":"P2"},{"publicId":"P3"}],"fixtures":[{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[0,3],"winnerPublicId":"P2"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P1"}},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P1"}},{"status":"completed","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P2"}}],"allow_draw":false,"expected":{}},{"label":"double no show","entrants":[{"publicId":"P0"},{"publicId":"P1"},{"publicId":"P2"},{"publicId":"P3"}],"fixtures":[{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[null,null]}},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[null,null]}},{"status":"completed","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[null,null]}}],"allow_draw":false,"expected":{"P0":{"rank":1,"qualified":true}}},{"label":"draw enabled","entrants":[{"publicId":"P0"},{"publicId":"P1"},{"publicId":"P2"},{"publicId":"P3"}],"fixtures":[{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[0,0]}},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[0,0]}},{"status":"completed","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[0,0]}}],"allow_draw":true,"expected":{"P0":{"rank":1,"qualified":true}}},{"label":"invalid score","entrants":[{"publicId":"P0"},{"publicId":"P1"},{"publicId":"P2"},{"publicId":"P3"}],"fixtures":[{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}],"result":{"scores":[4,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}]},{"status":"scheduled","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}]}],"allow_draw":false,"expected":{}},{"label":"two rank uncertain","entrants":[{"publicId":"P0"},{"publicId":"P1"},{"publicId":"P2"},{"publicId":"P3"}],"fixtures":[{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"scheduled","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}]},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P1"}},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P1"}},{"status":"scheduled","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}]}],"allow_draw":false,"expected":{}},{"label":"both qualified rank unknown","entrants":[{"publicId":"P0"},{"publicId":"P1"},{"publicId":"P2"},{"publicId":"P3"}],"fixtures":[{"status":"scheduled","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}]},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"}},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P1"}},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P1"}},{"status":"scheduled","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}]}],"allow_draw":false,"expected":{"P0":{"rank":null,"qualified":true},"P1":{"rank":null,"qualified":true}}}]$data$::jsonb) x(label text,entrants jsonb,fixtures jsonb,allow_draw boolean,expected jsonb) LOOP
 actual:=private.pl_group4_secured_ranks(c.entrants,c.fixtures,c.allow_draw);
 IF actual IS DISTINCT FROM c.expected THEN RAISE EXCEPTION 'qualification fixture failed: %',c.label; END IF;
END LOOP;
END $test$;
DO $test$ DECLARE c record; out_doc jsonb; n int; q int; BEGIN
FOR c IN SELECT * FROM jsonb_to_recordset($data$[{"label":"three wins","doc":{"id":"synthetic","revision":1,"groups":[{"id":"A","entrants":[{"publicId":"P0","displayName":"P0","platoId":"IDP0"},{"publicId":"P1","displayName":"P1","platoId":"IDP1"},{"publicId":"P2","displayName":"P2","platoId":"IDP2"},{"publicId":"P3","displayName":"P3","platoId":"IDP3"}]}],"groupMatches":[{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"},"groupId":"A"},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"},"groupId":"A"},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"},"groupId":"A"},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}],"groupId":"A"},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}],"groupId":"A"},{"status":"scheduled","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}],"groupId":"A"}]}},{"label":"both qualified rank unknown","doc":{"id":"synthetic","revision":1,"groups":[{"id":"A","entrants":[{"publicId":"P0","displayName":"P0","platoId":"IDP0"},{"publicId":"P1","displayName":"P1","platoId":"IDP1"},{"publicId":"P2","displayName":"P2","platoId":"IDP2"},{"publicId":"P3","displayName":"P3","platoId":"IDP3"}]}],"groupMatches":[{"status":"scheduled","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}],"groupId":"A"},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"},"groupId":"A"},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"},"groupId":"A"},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P1"},"groupId":"A"},{"status":"completed","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P1"},"groupId":"A"},{"status":"scheduled","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}],"groupId":"A"}]}},{"label":"corrected","doc":{"id":"synthetic","revision":1,"groups":[{"id":"A","entrants":[{"publicId":"P0","displayName":"P0","platoId":"IDP0"},{"publicId":"P1","displayName":"P1","platoId":"IDP1"},{"publicId":"P2","displayName":"P2","platoId":"IDP2"},{"publicId":"P3","displayName":"P3","platoId":"IDP3"}]}],"groupMatches":[{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P1"}}],"result":{"scores":[0,3],"winnerPublicId":"P1"},"groupId":"A"},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P2"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"},"groupId":"A"},{"status":"completed","slots":[{"entrant":{"publicId":"P0"}},{"entrant":{"publicId":"P3"}}],"result":{"scores":[3,0],"winnerPublicId":"P0"},"groupId":"A"},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P2"}}],"groupId":"A"},{"status":"scheduled","slots":[{"entrant":{"publicId":"P1"}},{"entrant":{"publicId":"P3"}}],"groupId":"A"},{"status":"scheduled","slots":[{"entrant":{"publicId":"P2"}},{"entrant":{"publicId":"P3"}}],"groupId":"A"}]}}]$data$::jsonb) x(label text,doc jsonb) LOOP
 out_doc:=private.pl_group4_public_projection(c.doc,private.cm145_football_rank_plan(),false);
 SELECT count(*) INTO n FROM jsonb_array_elements(out_doc->'knockoutMatches') m CROSS JOIN LATERAL jsonb_array_elements(m->'slots') s WHERE s->'entrant'->>'publicId' IS NOT NULL;
 q:=jsonb_array_length(out_doc->'groups'->0->'securedQualifiers');
 IF (c.label='three wins' AND (n<>1 OR q<>1 OR out_doc#>>'{knockoutMatches,2,slots,0,entrant,platoId}' IS DISTINCT FROM 'IDP0'))
 OR (c.label='both qualified rank unknown' AND (n<>0 OR q<>2))
 OR (c.label='corrected' AND (n<>0 OR q<>0))
 OR jsonb_array_length(out_doc->'knockoutMatches')<>16 THEN RAISE EXCEPTION 'projection failed: %',c.label; END IF;
END LOOP;
END $test$;