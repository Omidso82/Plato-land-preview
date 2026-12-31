-- Football S1 only: restore CM145 rank projection and finalization after approved direct-forfeit rule revision 3.
-- Keep original draw, group hash, access guards, rule semantics, and ACL. No table DML.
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
 AND c.rules->>'rules_revision'='3' AND c.rules#>>'{group,direct_forfeit}'='true' AND c.rules#>'{group,score,forfeit_score}'='[3,0]'::jsonb AND c.rules#>>'{knockout,third_place}'='true'
 ) OR EXISTS(SELECT 1 FROM public.tournament_knockout_draws WHERE tournament_id=event)
 THEN RETURN doc; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.p02_registration_config c WHERE c.tournament_id=event AND c.rules->'group'->'points'='{"win":3,"draw":0,"loss":0}'::jsonb AND c.rules#>>'{group,score,allow_draw}'='false' AND c.rules#>>'{group,score,winner_min}'='3' AND c.rules#>>'{group,score,max}'='3' AND c.rules#>>'{group,score,loser_max}'='2' AND c.rules->'group'->'tie_breakers'='["score_difference","score_for","head_to_head"]'::jsonb AND c.rules#>>'{group,unresolved_tie}'='hold' AND c.rules#>>'{group,size}'='4' AND c.rules#>>'{group,qualifiers}'='2' AND c.rules#>>'{group,legs}'='1') THEN RETURN doc; END IF;
 RETURN private.pl_group4_public_projection(doc,private.cm145_football_rank_plan(),false);
END
$function$;
CREATE OR REPLACE FUNCTION private.cm145_football_on_group_finalize()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q jsonb; d jsonb; actor uuid:=auth.uid();
BEGIN
 IF NEW.tournament_id IS DISTINCT FROM '3e8240e1-b35f-448f-9224-1e6d4c85cd0b'::uuid OR OLD.finalized OR NOT NEW.finalized THEN RETURN NEW; END IF;
 IF EXISTS(SELECT 1 FROM public.tournament_knockout_draws WHERE tournament_id=NEW.tournament_id) THEN RETURN NEW; END IF;
 IF actor IS NULL OR NOT private.can_manage_tournament_section(NEW.tournament_id,'results') THEN RAISE EXCEPTION 'CM145 scoped results permission required' USING ERRCODE='42501'; END IF;
 IF md5(NEW.groups::text)<>'53d9562ee37f6b87cb12c8b87e41230d' OR NOT EXISTS(
 SELECT 1 FROM private.p02_registration_config c JOIN public.tournaments t ON t.id=c.tournament_id
 WHERE c.tournament_id=NEW.tournament_id AND c.roster_locked_at IS NOT NULL AND NOT t.registration_open
 AND t.status IN ('published','ongoing') AND c.rules->>'rules_revision'='3' AND c.rules#>>'{group,direct_forfeit}'='true' AND c.rules#>'{group,score,forfeit_score}'='[3,0]'::jsonb
 AND c.rules->>'game_code'='football' AND c.rules->>'format'='groups_knockout'
 AND c.rules->'group'->'points'='{"win":3,"draw":0,"loss":0}'::jsonb
 AND c.rules#>>'{group,score,allow_draw}'='false'
 AND c.rules#>>'{group,score,winner_min}'='3' AND c.rules#>>'{group,score,max}'='3' AND c.rules#>>'{group,score,loser_max}'='2'
 AND c.rules#>>'{group,size}'='4' AND c.rules#>>'{group,qualifiers}'='2' AND c.rules#>>'{group,legs}'='1'
 AND c.rules->'group'->'tie_breakers'='["score_difference","score_for","head_to_head"]'::jsonb
 AND c.rules#>>'{group,unresolved_tie}'='hold' AND c.rules#>>'{knockout,third_place}'='true')
 THEN RAISE EXCEPTION 'CM145 group draw or rules changed; review required'; END IF;
 q:=private.cm145_football_qualifiers(NEW.tournament_id,NEW.groups);
 d:=private.cm145_football_materialize(q,NEW.revision);
 INSERT INTO public.tournament_knockout_draws(tournament_id,draw,revision,locked_by) VALUES(NEW.tournament_id,d,1,actor);
 RETURN NEW;
END
$function$;
CREATE OR REPLACE FUNCTION private.cm145_football_materialize(qualifiers jsonb, group_revision integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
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
 'p04_revision',1,'p04_rules_revision',3,'p04_group_revision',group_revision,'p04_group_slots',ids,'matches',matches);
END
$function$;

DO $test$
DECLARE q jsonb; d jsonb; ms jsonb; a jsonb; b jsonb; rowdoc jsonb; live jsonb; rules jsonb; i int; stage text; target constant uuid:='3e8240e1-b35f-448f-9224-1e6d4c85cd0b'; old_plan jsonb:=private.cm145_football_rank_plan();
BEGIN
 SELECT c.rules INTO rules FROM private.p02_registration_config c WHERE c.tournament_id=target;
 IF rules->>'rules_revision' IS DISTINCT FROM '3' OR rules#>>'{group,direct_forfeit}' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Unexpected rule configuration'; END IF;
 SELECT document INTO live FROM private.p08_read_publication(target);
 IF live->>'groupFinalized'='false' THEN
  IF jsonb_array_length(live->'knockoutMatches') IS DISTINCT FROM 16 OR jsonb_array_length(live#>'{bracket,matches}') IS DISTINCT FROM 16 THEN RAISE EXCEPTION 'Public bracket missing'; END IF;
  IF EXISTS(SELECT FROM jsonb_array_elements(live->'knockoutMatches') WITH ORDINALITY m(v,n) JOIN jsonb_array_elements(old_plan) WITH ORDINALITY p(v,n) USING(n) WHERE m.v->>'matchId' IS DISTINCT FROM p.v->>'matchId' OR (SELECT jsonb_agg(x-'entrant') FROM jsonb_array_elements(m.v->'slots') x) IS DISTINCT FROM p.v->'slots') THEN RAISE EXCEPTION 'Rank plan modified'; END IF;
 END IF;
 SELECT jsonb_object_agg(chr(64+g)||r::text,jsonb_build_object('registration_id','synthetic-'||chr(64+g)||r::text,'display_name','Test')) INTO q FROM generate_series(1,8) g CROSS JOIN generate_series(1,2) r;
 d:=private.cm145_football_materialize(q,37);
 IF d->>'p04_rules_revision' IS DISTINCT FROM '3' OR d->>'p04_group_revision' IS DISTINCT FROM '37' OR jsonb_array_length(d->'matches') IS DISTINCT FROM 16 THEN RAISE EXCEPTION 'Materialization mismatch'; END IF;
 ms:=d->'matches';
 IF ms#>>'{0,slot_one,registration_id}' IS DISTINCT FROM 'synthetic-E1' OR ms#>>'{0,slot_two,registration_id}' IS DISTINCT FROM 'synthetic-C2' OR ms#>>'{7,slot_one,registration_id}' IS DISTINCT FROM 'synthetic-B1' THEN RAISE EXCEPTION 'Draw mapping changed'; END IF;
 IF private.resolve_tournament_knockout_slot(ms#>'{8,slot_one}',ms) IS NOT NULL THEN RAISE EXCEPTION 'Unplayed winner reported'; END IF;
 FOR i IN 0..15 LOOP
   rowdoc:=ms->i; a:=private.resolve_tournament_knockout_slot(rowdoc->'slot_one',ms); b:=private.resolve_tournament_knockout_slot(rowdoc->'slot_two',ms);
   IF a->>'registration_id' IS NULL OR b->>'registration_id' IS NULL OR a->>'registration_id'=b->>'registration_id' THEN RAISE EXCEPTION 'Feeder failure at %',i; END IF;
   stage:=rowdoc->>'stage';
   rowdoc:=rowdoc||jsonb_build_object('winner_registration_id',a->>'registration_id','score_one',CASE WHEN stage IN('final','third_place') THEN 5 ELSE 3 END,'score_two',1,'p04_decision',jsonb_build_object('kind','score'));
   ms:=jsonb_set(ms,ARRAY[i::text],rowdoc);
 END LOOP;
 IF ms#>>'{15,winner_registration_id}' IS DISTINCT FROM 'synthetic-E1' OR ms#>>'{14,winner_registration_id}' IS DISTINCT FROM 'synthetic-A1' THEN RAISE EXCEPTION 'Final or third-place feeder mismatch'; END IF;
 d:=jsonb_set(d,'{matches}',ms);
 IF NOT private.cm128_complete_draw(d,1,rules,true) THEN RAISE EXCEPTION 'Final completion not recognized'; END IF;
 BEGIN
  PERFORM private.cm145_football_materialize(q-'B1',37);
  RAISE EXCEPTION 'Incomplete qualifiers erroneously accepted' USING ERRCODE='XX000';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM NOT LIKE 'CM145 qualification incomplete%' THEN RAISE; END IF;
 END;
 IF EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid IN ('private.cm145_football_pending_bracket(uuid,jsonb)'::regprocedure,'private.cm145_football_on_group_finalize()'::regprocedure,'private.cm145_football_materialize(jsonb,integer)'::regprocedure) AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN RAISE EXCEPTION 'Unexpected ACL'; END IF;
END
$test$;