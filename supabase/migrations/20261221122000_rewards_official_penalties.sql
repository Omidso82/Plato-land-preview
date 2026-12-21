BEGIN;
-- R08: explicit official outcome adapters. No point inference from scores.
CREATE TABLE rewards.cm113_penalty_receipts(
 source_kind text NOT NULL CHECK(source_kind IN ('group','knockout','withdrawal')),
 source_key text NOT NULL,
 tournament_id uuid NOT NULL,
 registration_id uuid NOT NULL,
 auth_user_id uuid NOT NULL,
 normalized_id text NOT NULL,
 title text NOT NULL,
 revision integer NOT NULL CHECK(revision>=1),
 cycle integer NOT NULL DEFAULT 1 CHECK(cycle>=1),
 occurred_at timestamptz NOT NULL,
 desired boolean NOT NULL,
 applied boolean NOT NULL DEFAULT false,
 applied_delta bigint NOT NULL DEFAULT 0 CHECK(applied_delta<=0),
 player_id uuid REFERENCES rewards.players(id),
 event_id uuid REFERENCES rewards.activity_events(id),
 state text NOT NULL DEFAULT 'pending' CHECK(state IN ('pending','credited','reversed','retry','review')),
 last_error text,
 PRIMARY KEY(source_kind,source_key,registration_id)
);
ALTER TABLE rewards.cm113_penalty_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON rewards.cm113_penalty_receipts FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE rewards.cm113_penalty_source_issues(
 source_kind text NOT NULL,source_key text NOT NULL,tournament_id uuid NOT NULL,revision integer NOT NULL,
 sqlstate text NOT NULL,created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(source_kind,source_key,revision)
);
ALTER TABLE rewards.cm113_penalty_source_issues ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON rewards.cm113_penalty_source_issues FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.cm113_process_penalty(p_kind text,p_key text,p_registration uuid) RETURNS text
LANGUAGE plpgsql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$
DECLARE r rewards.cm113_penalty_receipts%ROWTYPE; mid uuid; n bigint; eid uuid; result record; event_type text; op text; delta bigint;
BEGIN
 IF NOT rewards.report_mode_is_active() THEN RETURN 'inactive'; END IF;
 SELECT * INTO STRICT r FROM rewards.cm113_penalty_receipts WHERE source_kind=p_kind AND source_key=p_key AND registration_id=p_registration FOR UPDATE;
 IF r.desired=r.applied THEN
  UPDATE rewards.cm113_penalty_receipts SET state=CASE WHEN r.applied THEN 'credited' ELSE 'reversed' END,last_error=NULL WHERE source_kind=p_kind AND source_key=p_key AND registration_id=p_registration;
  RETURN CASE WHEN r.applied THEN 'credited' ELSE 'reversed' END;
 END IF;
 event_type:=CASE WHEN p_kind='withdrawal' THEN 'tournament_withdrawal' ELSE 'tournament_no_show' END;
 BEGIN
  IF r.desired THEN
   SELECT count(*) INTO n FROM rewards.players m JOIN rewards.identity_links l ON l.player_id=m.id AND l.auth_user_id=m.auth_user_id
   JOIN rewards.auth_account_projection a ON a.id=m.auth_user_id AND a.deleted_at IS NULL AND a.email_confirmed_at IS NOT NULL AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp())
   WHERE m.auth_user_id=r.auth_user_id AND m.status='active' AND l.normalized_id=r.normalized_id AND l.valid_from<=r.occurred_at AND l.verified_at<=r.occurred_at AND (l.valid_until IS NULL OR l.valid_until>r.occurred_at);
   IF n<>1 THEN UPDATE rewards.cm113_penalty_receipts SET state='review',last_error='identity_at_event_unresolved' WHERE source_kind=p_kind AND source_key=p_key AND registration_id=p_registration; RETURN 'review'; END IF;
   SELECT m.id INTO STRICT mid FROM rewards.players m JOIN rewards.identity_links l ON l.player_id=m.id AND l.auth_user_id=m.auth_user_id
   WHERE m.auth_user_id=r.auth_user_id AND m.status='active' AND l.normalized_id=r.normalized_id AND l.valid_from<=r.occurred_at AND l.verified_at<=r.occurred_at AND (l.valid_until IS NULL OR l.valid_until>r.occurred_at);
   IF r.player_id IS NOT NULL AND r.player_id IS DISTINCT FROM mid THEN RAISE EXCEPTION 'Penalty account changed' USING ERRCODE='55000'; END IF;
   INSERT INTO rewards.activity_events(player_id,event_type,event_key,occurred_at,activity_date,source_ref,status)
   VALUES(mid,event_type,p_kind||':'||p_key||':'||p_registration||':'||r.cycle,r.occurred_at,(r.occurred_at AT TIME ZONE 'Asia/Tehran')::date,'official:'||p_kind||':'||p_key,'eligible') RETURNING id INTO eid;
   INSERT INTO rewards.cm113_event_details(event_id,player_id,public_title) VALUES(eid,mid,r.title);
   SELECT * INTO STRICT result FROM rewards.cm113_score_trusted_event(eid);
   IF result.outcome NOT IN ('applied','duplicate') THEN RAISE EXCEPTION 'Penalty unavailable: %',result.outcome USING ERRCODE='55000'; END IF;
   UPDATE rewards.cm113_penalty_receipts SET applied=true,applied_delta=result.applied_points,player_id=mid,event_id=eid,state='credited',last_error=NULL WHERE source_kind=p_kind AND source_key=p_key AND registration_id=p_registration;
   RETURN 'credited';
  ELSE
   -- Reverse exactly the earlier debit; do not calculate the current penalty amount.
   IF r.player_id IS NULL OR NOT EXISTS(SELECT 1 FROM rewards.players m WHERE m.id=r.player_id AND m.auth_user_id=r.auth_user_id) THEN RAISE EXCEPTION 'Original wallet identity changed' USING ERRCODE='55000'; END IF;
   delta:=-r.applied_delta;
   INSERT INTO rewards.activity_events(player_id,event_type,event_key,occurred_at,activity_date,source_ref,status)
   VALUES(r.player_id,'correction',p_kind||':'||p_key||':'||p_registration||':'||r.cycle,clock_timestamp(),(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date,'official:'||p_kind||':'||p_key,'eligible') RETURNING id INTO eid;
   INSERT INTO rewards.cm113_event_details(event_id,player_id,public_title,public_note) VALUES(eid,r.player_id,r.title,'بازگشت مقدار کسرشده به دلیل اصلاح تصمیم رسمی');
   PERFORM rewards.post_delta(r.player_id,'cm113-correction:'||eid,delta,delta,0,0,'correction',NULL,eid,NULL);
   UPDATE rewards.cm113_penalty_receipts SET applied=false,applied_delta=0,state='reversed',last_error=NULL WHERE source_kind=p_kind AND source_key=p_key AND registration_id=p_registration;
   RETURN 'reversed';
  END IF;
 EXCEPTION WHEN OTHERS THEN
  UPDATE rewards.cm113_penalty_receipts SET state='retry',last_error=SQLSTATE WHERE source_kind=p_kind AND source_key=p_key AND registration_id=p_registration;
  RETURN 'retry';
 END;
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_process_penalty(text,text,uuid) FROM PUBLIC,anon,authenticated,service_role;

-- Locked, started, individual opted-in tournament only; the true lifecycle is authoritative.
CREATE FUNCTION private.cm113_official_title(p_tournament uuid) RETURNS text
LANGUAGE sql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$
 SELECT left(coalesce(nullif(btrim(t.title),''),'مسابقه'),200)
 FROM public.tournaments t JOIN private.p02_registration_config c ON c.tournament_id=t.id
 JOIN private.p02_external_series s ON s.id=c.external_series_id
 WHERE t.id=p_tournament AND c.rules->>'capacity_unit'='players' AND c.roster_locked_at IS NOT NULL
 AND ((t.status='ongoing' AND s.lifecycle_status='started') OR (t.status='completed' AND s.lifecycle_status IN ('completed','archived')))
$fn$;
REVOKE ALL ON FUNCTION private.cm113_official_title(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.cm113_set_penalty(p_kind text,p_key text,p_tournament uuid,p_registration uuid,p_revision integer,p_desired boolean,p_title text) RETURNS text
LANGUAGE plpgsql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$
DECLARE r rewards.cm113_penalty_receipts%ROWTYPE; reg public.registrations%ROWTYPE; kind_rule text; active_mode boolean;
BEGIN
 IF p_kind NOT IN ('group','knockout','withdrawal') OR p_key IS NULL OR p_revision<1 OR p_desired IS NULL OR p_title IS NULL THEN RAISE EXCEPTION 'Invalid penalty source'; END IF;
 active_mode:=rewards.report_mode_is_active();
 kind_rule:=CASE WHEN p_kind='withdrawal' THEN 'tournament_withdrawal' ELSE 'tournament_no_show' END;
 SELECT * INTO r FROM rewards.cm113_penalty_receipts WHERE source_kind=p_kind AND source_key=p_key AND registration_id=p_registration FOR UPDATE;
 IF FOUND THEN
  IF p_revision<=r.revision THEN RETURN r.state; END IF;
  IF r.desired IS DISTINCT FROM p_desired THEN
   -- A new no-show while disabled does not charge later merely because the rule is enabled.
   IF p_desired AND NOT r.applied AND (NOT active_mode OR NOT EXISTS(SELECT 1 FROM rewards.scoring_rules WHERE rule_key=kind_rule AND enabled)) THEN
    UPDATE rewards.cm113_penalty_receipts SET revision=p_revision WHERE source_kind=p_kind AND source_key=p_key AND registration_id=p_registration;
    RETURN 'disabled';
   END IF;
   UPDATE rewards.cm113_penalty_receipts SET revision=p_revision,desired=p_desired,cycle=cycle+1,occurred_at=clock_timestamp(),state='pending',last_error=NULL WHERE source_kind=p_kind AND source_key=p_key AND registration_id=p_registration;
  ELSE
   UPDATE rewards.cm113_penalty_receipts SET revision=p_revision WHERE source_kind=p_kind AND source_key=p_key AND registration_id=p_registration;
  END IF;
 ELSE
  IF NOT p_desired OR NOT active_mode OR NOT EXISTS(SELECT 1 FROM rewards.scoring_rules WHERE rule_key=kind_rule AND enabled) THEN RETURN 'disabled'; END IF;
  SELECT * INTO STRICT reg FROM public.registrations WHERE id=p_registration AND tournament_id=p_tournament AND status IN ('approved','registered') AND NOT is_reserve AND registration_type='individual' AND slot_count=1;
  INSERT INTO rewards.cm113_penalty_receipts(source_kind,source_key,tournament_id,registration_id,auth_user_id,normalized_id,title,revision,occurred_at,desired)
  VALUES(p_kind,p_key,p_tournament,p_registration,reg.player_id,lower(btrim(reg.plato_id)),left(p_title,200),p_revision,clock_timestamp(),true);
 END IF;
 IF NOT active_mode THEN RETURN 'pending'; END IF;
 RETURN private.cm113_process_penalty(p_kind,p_key,p_registration);
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_set_penalty(text,text,uuid,uuid,integer,boolean,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.cm113_reconcile_match(p_kind text,p_key text,p_tournament uuid,p_revision integer,p_offenders uuid[],p_title text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$
DECLARE id_now uuid;
BEGIN
 -- Process the same stable registrations even if the official decision changes.
 FOR id_now IN SELECT registration_id FROM rewards.cm113_penalty_receipts WHERE source_kind=p_kind AND source_key=p_key ORDER BY registration_id LOOP
  PERFORM private.cm113_set_penalty(p_kind,p_key,p_tournament,id_now,p_revision,id_now=ANY(p_offenders),p_title);
 END LOOP;
 FOREACH id_now IN ARRAY p_offenders LOOP
  IF NOT EXISTS(SELECT 1 FROM rewards.cm113_penalty_receipts WHERE source_kind=p_kind AND source_key=p_key AND registration_id=id_now) THEN
   PERFORM private.cm113_set_penalty(p_kind,p_key,p_tournament,id_now,p_revision,true,p_title);
  END IF;
 END LOOP;
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_reconcile_match(text,text,uuid,integer,uuid[],text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.cm113_group_penalty() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $fn$
DECLARE title_now text; offenders uuid[]:='{}'; auth_ids uuid[]:='{}'; aid uuid; regid uuid;
BEGIN
 IF NEW.p03_group_id IS NULL OR NEW.p03_revision IS NULL OR OLD.p03_revision IS NULL OR NEW.p03_revision<=OLD.p03_revision OR NEW.p03_revision<1 THEN RETURN NEW; END IF;
 IF ROW(OLD.status,OLD.p03_outcome,OLD.winner_id,OLD.player_one_id,OLD.player_two_id) IS NOT DISTINCT FROM ROW(NEW.status,NEW.p03_outcome,NEW.winner_id,NEW.player_one_id,NEW.player_two_id) THEN RETURN NEW; END IF;
 title_now:=private.cm113_official_title(NEW.tournament_id);
 IF title_now IS NULL THEN RETURN NEW; END IF;
 IF NEW.status='completed' AND NEW.p03_outcome='forfeit' THEN
  IF NEW.winner_id=NEW.player_one_id THEN auth_ids:=ARRAY[NEW.player_two_id]; ELSIF NEW.winner_id=NEW.player_two_id THEN auth_ids:=ARRAY[NEW.player_one_id]; ELSE RAISE EXCEPTION 'Invalid official forfeit winner'; END IF;
 ELSIF NEW.status='completed' AND NEW.p03_outcome='double_no_show' THEN auth_ids:=ARRAY[NEW.player_one_id,NEW.player_two_id]; END IF;
 FOREACH aid IN ARRAY auth_ids LOOP
  SELECT id INTO STRICT regid FROM public.registrations WHERE tournament_id=NEW.tournament_id AND player_id=aid AND status IN ('approved','registered') AND NOT is_reserve AND registration_type='individual' AND slot_count=1;
  offenders:=array_append(offenders,regid);
 END LOOP;
 PERFORM private.cm113_reconcile_match('group',NEW.id::text,NEW.tournament_id,NEW.p03_revision,offenders,title_now);
 RETURN NEW;
EXCEPTION WHEN OTHERS THEN
 INSERT INTO rewards.cm113_penalty_source_issues(source_kind,source_key,tournament_id,revision,sqlstate) VALUES('group',NEW.id::text,NEW.tournament_id,NEW.p03_revision,SQLSTATE) ON CONFLICT DO NOTHING;
 RETURN NEW;
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_group_penalty() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER cm113_group_penalty AFTER UPDATE OF p03_revision,p03_outcome ON public.matches FOR EACH ROW EXECUTE FUNCTION private.cm113_group_penalty();

-- Resolve a current entrant from the authoritative versioned draw; fail closed on invalid dependency.
CREATE FUNCTION private.cm113_ko_slot(p_draw jsonb,p_slot jsonb,p_depth integer DEFAULT 0) RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$
DECLARE src jsonb; winner uuid; a uuid; b uuid;
BEGIN
 IF p_depth>128 OR jsonb_typeof(p_slot) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid knockout slot'; END IF;
 IF p_slot?'registration_id' THEN RETURN (p_slot->>'registration_id')::uuid; END IF;
 SELECT value INTO STRICT src FROM jsonb_array_elements(p_draw->'matches') WHERE value->>'key'=p_slot->>'source_match';
 winner:=(src->>'winner_registration_id')::uuid;
 IF winner IS NULL THEN RAISE EXCEPTION 'Unresolved knockout dependency'; END IF;
 IF coalesce(p_slot->>'source_outcome','winner')='winner' THEN RETURN winner; END IF;
 IF p_slot->>'source_outcome'<>'loser' THEN RAISE EXCEPTION 'Invalid knockout dependency'; END IF;
 a:=private.cm113_ko_slot(p_draw,src->'slot_one',p_depth+1);b:=private.cm113_ko_slot(p_draw,src->'slot_two',p_depth+1);
 IF winner=a AND b<>a THEN RETURN b; ELSIF winner=b AND a<>b THEN RETURN a; END IF;
 RAISE EXCEPTION 'Invalid knockout winner';
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_ko_slot(jsonb,jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.cm113_knockout_penalty() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $fn$
DECLARE title_now text; h record; m jsonb; decision jsonb; offenders uuid[]; a uuid; b uuid; source_id text;
BEGIN
 IF NOT (NEW.draw?'p04_revision') OR NEW.revision<>OLD.revision+1 OR NEW.draw->>'p04_revision' IS DISTINCT FROM NEW.revision::text THEN RETURN NEW; END IF;
 title_now:=private.cm113_official_title(NEW.tournament_id);IF title_now IS NULL THEN RETURN NEW; END IF;
 -- The actual P04 result writer inserts its result-history row BEFORE updating the draw.
 -- A schedule-only update has no matching result-history revision and must not score.
 FOR h IN SELECT match_key,previous_result,new_result FROM public.tournament_knockout_result_history WHERE tournament_id=NEW.tournament_id AND new_result->>'revision'=NEW.revision::text LOOP
  IF h.previous_result->'decision' IS NOT DISTINCT FROM h.new_result->'decision' AND h.previous_result->>'winner_registration_id' IS NOT DISTINCT FROM h.new_result->>'winner_registration_id' THEN CONTINUE; END IF;
  source_id:=NEW.tournament_id::text||':'||h.match_key;
  SELECT value INTO STRICT m FROM jsonb_array_elements(NEW.draw->'matches') WHERE value->>'key'=h.match_key;
  decision:=m->'p04_decision';IF decision IS DISTINCT FROM h.new_result->'decision' THEN RAISE EXCEPTION 'Result evidence mismatch'; END IF;
  offenders:='{}';
  IF decision->>'kind' IN ('forfeit','double_no_show') THEN
   a:=private.cm113_ko_slot(NEW.draw,m->'slot_one');b:=private.cm113_ko_slot(NEW.draw,m->'slot_two');
   IF a IS NULL OR b IS NULL OR a=b THEN RAISE EXCEPTION 'Invalid knockout entrants'; END IF;
   IF decision->>'kind'='double_no_show' THEN offenders:=ARRAY[a,b];
   ELSIF decision->>'winner'='0' AND m->>'winner_registration_id'=a::text THEN offenders:=ARRAY[b];
   ELSIF decision->>'winner'='1' AND m->>'winner_registration_id'=b::text THEN offenders:=ARRAY[a];
   ELSE RAISE EXCEPTION 'Invalid official knockout winner'; END IF;
  END IF;
  PERFORM private.cm113_reconcile_match('knockout',source_id,NEW.tournament_id,NEW.revision,offenders,title_now);
 END LOOP;
 RETURN NEW;
EXCEPTION WHEN OTHERS THEN
 INSERT INTO rewards.cm113_penalty_source_issues(source_kind,source_key,tournament_id,revision,sqlstate) VALUES('knockout',coalesce(source_id,NEW.tournament_id::text),NEW.tournament_id,NEW.revision,SQLSTATE) ON CONFLICT DO NOTHING;
 RETURN NEW;
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_knockout_penalty() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER cm113_knockout_penalty AFTER UPDATE OF draw,revision ON public.tournament_knockout_draws FOR EACH ROW EXECUTE FUNCTION private.cm113_knockout_penalty();

-- Official post-start withdrawal is a separate audited incident, never a roster mutation.
CREATE FUNCTION private.cm113_withdrawal(p_registration uuid,p_unauthorized boolean,p_reason text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $fn$
DECLARE actor uuid:=private.cm113_assert_owner(); reg public.registrations%ROWTYPE; title_now text; prior rewards.cm113_penalty_receipts%ROWTYPE; next_rev integer; result text;
BEGIN
 IF p_registration IS NULL OR p_unauthorized IS NULL OR nullif(btrim(p_reason),'') IS NULL OR length(btrim(p_reason))>500 THEN RAISE EXCEPTION 'Reason required' USING ERRCODE='22023'; END IF;
 SELECT * INTO STRICT reg FROM public.registrations WHERE id=p_registration;
 -- Follow the tournament writer lock order; no modification to tournament/roster.
 PERFORM 1 FROM public.tournaments WHERE id=reg.tournament_id FOR UPDATE;
 title_now:=private.cm113_official_title(reg.tournament_id);
 IF title_now IS NULL OR NOT EXISTS(SELECT 1 FROM public.tournaments WHERE id=reg.tournament_id AND status='ongoing') OR reg.is_reserve OR reg.registration_type<>'individual' OR reg.slot_count<>1 OR reg.status NOT IN ('approved','registered') THEN RAISE EXCEPTION 'Official started individual roster required' USING ERRCODE='55000'; END IF;
 PERFORM rewards.report_mode_is_active();
 SELECT * INTO prior FROM rewards.cm113_penalty_receipts WHERE source_kind='withdrawal' AND source_key=p_registration::text AND registration_id=p_registration FOR UPDATE;
 IF FOUND AND prior.desired=p_unauthorized THEN RETURN private.cm113_process_penalty('withdrawal',p_registration::text,p_registration); END IF;
 IF NOT FOUND AND NOT p_unauthorized THEN RETURN 'no_penalty'; END IF;
 next_rev:=coalesce(prior.revision,0)+1;
 result:=private.cm113_set_penalty('withdrawal',p_registration::text,reg.tournament_id,p_registration,next_rev,p_unauthorized,title_now);
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(actor,'cm113.withdrawal.decision','registration',p_registration,btrim(p_reason),jsonb_build_object('unauthorized',p_unauthorized,'revision',next_rev,'result',result));
 RETURN result;
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_withdrawal(uuid,boolean,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.cm113_withdrawal(uuid,boolean,text) TO authenticated;
CREATE FUNCTION public.rewards_cm113_withdrawal(p_registration uuid,p_unauthorized boolean,p_reason text) RETURNS text
LANGUAGE sql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$ SELECT private.cm113_withdrawal(p_registration,p_unauthorized,p_reason); $fn$;
REVOKE ALL ON FUNCTION public.rewards_cm113_withdrawal(uuid,boolean,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_cm113_withdrawal(uuid,boolean,text) TO authenticated;

CREATE FUNCTION private.cm113_penalty_queue(p_retry boolean) RETURNS TABLE(state text,total bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $fn$
DECLARE actor uuid:=private.cm113_assert_owner(); r record;
BEGIN
 IF p_retry IS NULL THEN RAISE EXCEPTION 'Invalid retry selection'; END IF;
 IF p_retry THEN
  -- Same order as source writers: no tournament locks are acquired after the wallet/mode lock.
  PERFORM rewards.report_mode_is_active();
  FOR r IN SELECT source_kind,source_key,registration_id FROM rewards.cm113_penalty_receipts WHERE cm113_penalty_receipts.state IN ('pending','retry','review') ORDER BY occurred_at LIMIT 50 LOOP
   PERFORM private.cm113_process_penalty(r.source_kind,r.source_key,r.registration_id);
  END LOOP;
  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,reason,details) VALUES(actor,'cm113.penalty.retry','penalty_receipt','Owner retry pending official penalties','{}'::jsonb);
 END IF;
 RETURN QUERY SELECT q.state,count(*)::bigint FROM rewards.cm113_penalty_receipts q GROUP BY q.state UNION ALL SELECT 'source_review',count(*)::bigint FROM rewards.cm113_penalty_source_issues HAVING count(*)>0;
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_penalty_queue(boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.cm113_penalty_queue(boolean) TO authenticated;
CREATE FUNCTION public.rewards_cm113_penalty_queue(p_retry boolean DEFAULT false) RETURNS TABLE(state text,total bigint)
LANGUAGE sql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$ SELECT * FROM private.cm113_penalty_queue(p_retry); $fn$;
REVOKE ALL ON FUNCTION public.rewards_cm113_penalty_queue(boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_cm113_penalty_queue(boolean) TO authenticated;
COMMIT;
