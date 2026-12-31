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
$function$
;
DROP FUNCTION private.pl_group4_public_projection(jsonb,jsonb,boolean);
DROP FUNCTION private.pl_group4_secured_ranks(jsonb,jsonb,boolean);