-- Football S1: owner-approved, explicit one-sided group absence; preserve manual review and every result.
-- Run after the matching runtime supports group.direct_forfeit. No match/roster/draw changes.
DO $change$
DECLARE target uuid; old_rules jsonb; new_rules jsonb; changed int;
BEGIN
 SELECT t.id,c.rules INTO STRICT target,old_rules FROM public.tournaments t
 JOIN private.p02_registration_config c ON c.tournament_id=t.id
 JOIN private.p03_group_stage s ON s.tournament_id=t.id
 JOIN private.p06_publication p ON p.tournament_id=t.id AND p.active
 WHERE t.title='سری اول لیگ فوتبال' AND t.status='ongoing'
 AND NOT t.registration_open AND c.roster_locked_at IS NOT NULL AND NOT s.finalized
 AND c.rules->>'game_code'='football' AND c.rules->>'format'='groups_knockout'
 AND c.rules->>'rules_revision'='2'
 AND c.rules#>'{group,score}'='{"max":3,"min":0,"no_show":"manual_review","loser_max":2,"allow_draw":false,"winner_min":3,"winner_method":"score"}'::jsonb
 AND c.rules#>'{group,points}'='{"win":3,"draw":0,"loss":0}'::jsonb
 AND NOT (c.rules->'group' ? 'direct_forfeit')
 FOR UPDATE OF t,c,s;
 IF (SELECT count(*) FROM public.matches WHERE tournament_id=target AND p03_group_id IS NOT NULL)<>48 THEN
   RAISE EXCEPTION 'Football group fixture baseline changed; stop';
 END IF;
 new_rules:=jsonb_set(jsonb_set(jsonb_set(old_rules,'{group,direct_forfeit}','true'),'{group,score,forfeit_score}','[3,0]'),'{rules_revision}','3');
 IF NOT private.p02_rules_valid(new_rules) THEN RAISE EXCEPTION 'Invalid football group rules'; END IF;
 UPDATE private.p02_registration_config SET rules=new_rules WHERE tournament_id=target AND rules=old_rules;
 GET DIAGNOSTICS changed=ROW_COUNT;
 IF changed<>1 THEN RAISE EXCEPTION 'Rules update conflict'; END IF;
 IF NOT EXISTS(SELECT FROM private.p08_read_publication(target) AS r WHERE r.document->>'groupDrawAllowed'='false'
   AND jsonb_array_length(r.document->'groups')=8 AND jsonb_array_length(r.document->'groupMatches')=48) THEN
   RAISE EXCEPTION 'Football public projection verification failed';
 END IF;
END $change$;
