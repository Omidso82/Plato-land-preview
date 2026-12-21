\set ON_ERROR_STOP on
\ir profile-photo.sql
-- Minimal production-shaped official group and versioned knockout boundaries.
ALTER TABLE private.p02_registration_config ADD COLUMN external_series_id uuid, ADD COLUMN roster_locked_at timestamptz;
CREATE TABLE private.p02_external_series(id uuid PRIMARY KEY,lifecycle_status text);
CREATE TABLE public.matches(id uuid PRIMARY KEY,tournament_id uuid,player_one_id uuid,player_two_id uuid,winner_id uuid,status text,p03_group_id text,p03_revision integer,p03_outcome text,player_one_score integer,player_two_score integer);
CREATE TABLE public.tournament_knockout_draws(tournament_id uuid PRIMARY KEY,draw jsonb,revision integer);
CREATE TABLE public.tournament_knockout_result_history(tournament_id uuid,match_key text,previous_result jsonb,new_result jsonb);
\ir ../../supabase/migrations/20261221122000_rewards_official_penalties.sql
INSERT INTO private.p02_external_series VALUES ('00000000-0000-4000-8000-000000000401','started'),('00000000-0000-4000-8000-000000000402','planned');
INSERT INTO public.tournaments VALUES ('00000000-0000-4000-8000-000000000403','Synthetic Official Tournament','ongoing'),('00000000-0000-4000-8000-000000000404','Synthetic Before Start','published');
INSERT INTO private.p02_registration_config(tournament_id,rules,external_series_id,roster_locked_at) VALUES
 ('00000000-0000-4000-8000-000000000403','{"capacity_unit":"players"}','00000000-0000-4000-8000-000000000401',now()),
 ('00000000-0000-4000-8000-000000000404','{"capacity_unit":"players"}','00000000-0000-4000-8000-000000000402',now());
INSERT INTO public.registrations VALUES
 ('00000000-0000-4000-8000-000000000411','00000000-0000-4000-8000-000000000403','00000000-0000-4000-8000-000000000115','approved',false,'individual',1,'synthetic-cm113'),
 ('00000000-0000-4000-8000-000000000412','00000000-0000-4000-8000-000000000403','00000000-0000-4000-8000-000000000315','approved',false,'individual',1,'photo-test'),
 ('00000000-0000-4000-8000-000000000413','00000000-0000-4000-8000-000000000404','00000000-0000-4000-8000-000000000315','approved',false,'individual',1,'photo-test');
INSERT INTO public.matches VALUES
 ('00000000-0000-4000-8000-000000000421','00000000-0000-4000-8000-000000000403','00000000-0000-4000-8000-000000000115','00000000-0000-4000-8000-000000000315',NULL,'scheduled','A',0,NULL,NULL,NULL);
DO $$BEGIN
 IF has_table_privilege('authenticated','rewards.cm113_penalty_receipts','SELECT') OR has_function_privilege('authenticated','private.cm113_set_penalty(text,text,uuid,uuid,integer,boolean,text)','EXECUTE') OR has_function_privilege('anon','public.rewards_cm113_withdrawal(uuid,boolean,text)','EXECUTE') OR has_function_privilege('service_role','public.rewards_cm113_withdrawal(uuid,boolean,text)','EXECUTE') THEN RAISE EXCEPTION 'Penalty ACL mismatch'; END IF;
END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
SELECT public.rewards_cm113_configure_rule('tournament_no_show',20,true,'Official no-show');
SELECT public.rewards_cm113_configure_rule('tournament_withdrawal',50,true,'Official withdrawal');
RESET ROLE;
-- Normal 5–0 is not a no-show.
UPDATE public.matches SET status='completed',winner_id=player_one_id,player_one_score=5,player_two_score=0,p03_outcome='score',p03_revision=1;
DO $$BEGIN IF EXISTS(SELECT 1 FROM rewards.cm113_penalty_receipts) THEN RAISE EXCEPTION 'Numeric result caused penalty'; END IF; END$$;
UPDATE public.matches SET p03_outcome='forfeit',p03_revision=2;
UPDATE public.matches SET p03_revision=3;
DO $$BEGIN IF (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000305')<>0 OR (SELECT count(*) FROM rewards.cm113_penalty_receipts WHERE state='credited')<>1 THEN RAISE EXCEPTION 'Group offender or duplicate failure'; END IF; END$$;
-- Changing the rule now cannot change the exact refund for the already-debited result.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
SELECT public.rewards_cm113_configure_rule('tournament_no_show',30,true,'Prospective change');
RESET ROLE;
UPDATE public.matches SET p03_outcome='score',p03_revision=4;
DO $$BEGIN IF (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000305')<>20 THEN RAISE EXCEPTION 'Exact refund wrong'; END IF; END$$;
UPDATE public.matches SET p03_outcome='double_no_show',winner_id=NULL,player_one_score=0,player_two_score=0,p03_revision=5;
DO $$BEGIN IF (SELECT count(*) FROM rewards.cm113_penalty_receipts WHERE state='credited')<>2 OR (SELECT reserved FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000105')<>5 THEN RAISE EXCEPTION 'Double absence or reserve failure'; END IF; END$$;
UPDATE public.matches SET p03_outcome='score',winner_id=player_one_id,p03_revision=6;
DO $$BEGIN IF (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000305')<>20 OR (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000105')<>0 THEN RAISE EXCEPTION 'Double absence refund wrong'; END IF; END$$;
-- Official versioned KO source: exact revision history before draw write.
INSERT INTO public.tournament_knockout_draws VALUES('00000000-0000-4000-8000-000000000403','{"p04_revision":1,"matches":[{"key":"final","slot_one":{"registration_id":"00000000-0000-4000-8000-000000000411"},"slot_two":{"registration_id":"00000000-0000-4000-8000-000000000412"}}]}',1);
INSERT INTO public.tournament_knockout_result_history VALUES('00000000-0000-4000-8000-000000000403','final',NULL,'{"revision":2,"decision":{"kind":"forfeit","winner":0},"winner_registration_id":"00000000-0000-4000-8000-000000000411"}');
UPDATE public.tournament_knockout_draws SET revision=2,draw='{"p04_revision":2,"matches":[{"key":"final","slot_one":{"registration_id":"00000000-0000-4000-8000-000000000411"},"slot_two":{"registration_id":"00000000-0000-4000-8000-000000000412"},"p04_decision":{"kind":"forfeit","winner":0},"winner_registration_id":"00000000-0000-4000-8000-000000000411"}]}';
DO $$BEGIN IF (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000305')<>0 OR NOT EXISTS(SELECT 1 FROM rewards.cm113_penalty_receipts WHERE source_kind='knockout' AND state='credited') THEN RAISE EXCEPTION 'Official knockout penalty missing'; END IF; END$$;
-- Schedule-only revision is not a result.
UPDATE public.tournament_knockout_draws SET revision=3,draw=jsonb_set(draw,'{p04_revision}','3');
INSERT INTO public.tournament_knockout_result_history VALUES('00000000-0000-4000-8000-000000000403','final','{"revision":2,"decision":{"kind":"forfeit","winner":0},"winner_registration_id":"00000000-0000-4000-8000-000000000411"}','{"revision":4,"decision":{"kind":"score","scores":[5,0]},"winner_registration_id":"00000000-0000-4000-8000-000000000411"}');
UPDATE public.tournament_knockout_draws SET revision=4,draw=jsonb_set(jsonb_set(draw,'{p04_revision}','4'),'{matches,0,p04_decision}','{"kind":"score","scores":[5,0]}');
DO $$BEGIN IF (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000305')<>20 THEN RAISE EXCEPTION 'KO correction refund missing'; END IF; END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000012',false);
DO $$BEGIN BEGIN PERFORM public.rewards_cm113_withdrawal('00000000-0000-4000-8000-000000000412',true,'Delegate');RAISE EXCEPTION 'Delegate withdrawal accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END$$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
DO $$BEGIN
 BEGIN PERFORM public.rewards_cm113_withdrawal('00000000-0000-4000-8000-000000000413',true,'Before start'); RAISE EXCEPTION 'Before-start penalty accepted'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 IF public.rewards_cm113_withdrawal('00000000-0000-4000-8000-000000000412',true,'Official unauthorized withdrawal')<>'credited' THEN RAISE EXCEPTION 'Withdrawal penalty failed'; END IF;
 IF public.rewards_cm113_withdrawal('00000000-0000-4000-8000-000000000412',true,'Retry')<>'credited' THEN RAISE EXCEPTION 'Withdrawal retry failed'; END IF;
END$$;
RESET ROLE;
DO $$BEGIN
 IF (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000305')<>0 OR NOT EXISTS(SELECT 1 FROM public.registrations WHERE id='00000000-0000-4000-8000-000000000412' AND status='approved') THEN RAISE EXCEPTION 'Withdrawal floor or roster changed'; END IF;
END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
DO $$DECLARE p record;BEGIN
 SELECT * INTO STRICT p FROM public.rewards_cm113_manual_preview('photo-test','manual_credit',10);
 PERFORM public.rewards_cm113_manual_apply(gen_random_uuid(),'photo-test','manual_credit',10,(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date,'Synthetic subsequent credit','No debt',p.player_id,p.link_id,p.available);
 PERFORM public.rewards_cm113_withdrawal('00000000-0000-4000-8000-000000000412',true,'Retry after credit');
END$$;
RESET ROLE;
DO $$BEGIN IF (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000305')<>10 THEN RAISE EXCEPTION 'Deferred debt charged'; END IF; END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
SELECT public.rewards_cm113_withdrawal('00000000-0000-4000-8000-000000000412',false,'Official correction authorized');
SELECT public.rewards_cm113_withdrawal('00000000-0000-4000-8000-000000000412',false,'Retry correction');
SELECT * FROM public.rewards_cm113_penalty_queue(false);
RESET ROLE;
DO $$BEGIN IF (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000305')<>30 OR EXISTS(SELECT 1 FROM rewards.cm113_penalty_source_issues) OR EXISTS(SELECT 1 FROM rewards.cm113_penalty_receipts WHERE state IN ('retry','review','pending')) THEN RAISE EXCEPTION 'Corrected withdrawal or source issue'; END IF; END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000315',false);
DO $$BEGIN IF NOT EXISTS(SELECT 1 FROM public.rewards_my_history_v2() WHERE reason_key='tournament_no_show' AND earned=-20 AND source_key='tournament' AND event_title='Synthetic Official Tournament') OR NOT EXISTS(SELECT 1 FROM public.rewards_my_history_v2() WHERE reason_key='tournament_withdrawal' AND earned=-20) OR NOT EXISTS(SELECT 1 FROM public.rewards_my_history_v2() WHERE reason_key='correction' AND earned=20 AND source_key='tournament') THEN RAISE EXCEPTION 'Official penalty history missing'; END IF; END$$;
RESET ROLE;
SELECT 'CM113 R08 group and knockout explicit outcomes, normal score exclusion, corrections exact, withdrawal owner and official start, floor no debt, roster unchanged PASS' AS result;
