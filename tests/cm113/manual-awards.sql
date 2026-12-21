\set ON_ERROR_STOP on
\ir registration-owner-rules.sql
CREATE TABLE public.profiles(id uuid PRIMARY KEY,display_name text);
INSERT INTO public.profiles VALUES('00000000-0000-4000-8000-000000000115','Synthetic Player');
\ir ../../supabase/migrations/20261221120000_rewards_manual_awards.sql
DO $$BEGIN
 IF has_table_privilege('authenticated','rewards.cm113_manual_receipts','SELECT') OR has_function_privilege('authenticated','private.cm113_manual_target(text)','EXECUTE') OR has_function_privilege('anon','public.rewards_cm113_manual_preview(text,text,bigint)','EXECUTE') OR has_function_privilege('service_role','public.rewards_cm113_manual_apply(uuid,text,text,bigint,date,text,text,uuid,uuid,bigint)','EXECUTE') THEN RAISE EXCEPTION 'Manual source exposed'; END IF;
END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000012',false);
DO $$BEGIN
 BEGIN PERFORM public.rewards_cm113_manual_preview('SYNTHETIC-CM113','challenge_award',30); RAISE EXCEPTION 'Delegate previewed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.rewards_cm113_manual_apply(gen_random_uuid(),'SYNTHETIC-CM113','challenge_award',30,current_date,'Synthetic','Note',gen_random_uuid(),gen_random_uuid(),0); RAISE EXCEPTION 'Delegate applied'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END$$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
DO $$
DECLARE p record; a record; token uuid:=gen_random_uuid(); event_day date:=(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date;
BEGIN
 SELECT * INTO STRICT p FROM public.rewards_cm113_manual_preview('@SYNTHETIC-CM113','challenge_award',30);
 IF p.display_name<>'Synthetic Player' OR p.applied<>30 THEN RAISE EXCEPTION 'Preview mismatch'; END IF;
 SELECT * INTO STRICT a FROM public.rewards_cm113_manual_apply(token,'SYNTHETIC-CM113','challenge_award',30,event_day,'Synthetic Challenge','Winner',p.player_id,p.link_id,p.available);
 IF a.outcome<>'applied' OR a.applied<>30 THEN RAISE EXCEPTION 'Manual award failure'; END IF;
 SELECT * INTO STRICT a FROM public.rewards_cm113_manual_apply(token,'SYNTHETIC-CM113','challenge_award',30,event_day,'Synthetic Challenge','Winner',p.player_id,p.link_id,p.available);
 IF a.outcome<>'duplicate' OR a.applied<>30 THEN RAISE EXCEPTION 'Retry mismatch'; END IF;
 BEGIN
  PERFORM public.rewards_cm113_manual_apply(gen_random_uuid(),'SYNTHETIC-CM113','manual_credit',10,event_day,'Stale','Test',p.player_id,p.link_id,p.available);
  RAISE EXCEPTION 'Stale preview accepted';
 EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 SELECT * INTO STRICT p FROM public.rewards_cm113_manual_preview('synthetic-cm113','challenge_award',30);
 BEGIN
  PERFORM public.rewards_cm113_manual_apply(gen_random_uuid(),'synthetic-cm113','challenge_award',30,event_day,'SYNTHETIC CHALLENGE','Winner',p.player_id,p.link_id,p.available);
  RAISE EXCEPTION 'Challenge duplicate accepted';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 SELECT * INTO STRICT p FROM public.rewards_cm113_manual_preview('synthetic-cm113','manual_debit',99999);
 SELECT * INTO STRICT a FROM public.rewards_cm113_manual_apply(gen_random_uuid(),'synthetic-cm113','manual_debit',99999,event_day,'Synthetic Penalty','Test debit',p.player_id,p.link_id,p.available);
 IF a.applied<>-p.available THEN RAISE EXCEPTION 'Incorrect floor'; END IF;
END$$;
RESET ROLE;
DO $$BEGIN
 IF (SELECT count(*) FROM rewards.cm113_manual_receipts)<>2 OR NOT EXISTS(SELECT 1 FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000105' AND available=0 AND reserved=5) THEN RAISE EXCEPTION 'Receipt or reserved-point integrity'; END IF;
END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000115',false);
DO $$BEGIN IF NOT EXISTS(SELECT 1 FROM public.rewards_my_history_v2() WHERE reason_key='challenge_award' AND source_key='owner' AND event_title='Synthetic Challenge' AND event_note='Winner' AND event_date IS NOT NULL AND earned=30) THEN RAISE EXCEPTION 'Manual history missing'; END IF; END$$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000012',false);
DO $$BEGIN IF EXISTS(SELECT 1 FROM public.rewards_my_history_v2() WHERE event_title='Synthetic Challenge') THEN RAISE EXCEPTION 'Manual history leak'; END IF; END$$;
RESET ROLE;
UPDATE rewards.system_settings SET mode='paused' WHERE id=1;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
DO $$DECLARE p record;BEGIN
 SELECT * INTO STRICT p FROM public.rewards_cm113_manual_preview('synthetic-cm113','manual_credit',5);
 BEGIN PERFORM public.rewards_cm113_manual_apply(gen_random_uuid(),'synthetic-cm113','manual_credit',5,(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date,'Paused','Test',p.player_id,p.link_id,p.available); RAISE EXCEPTION 'Paused award accepted'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
END$$;
RESET ROLE;
SELECT 'CM113 R06 manual owner awards, preview, duplicate prevention, floor, history, paused mode PASS' AS result;
