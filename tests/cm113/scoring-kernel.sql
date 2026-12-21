\set ON_ERROR_STOP on
\ir history-details.sql
ALTER TABLE rewards.activity_events ADD COLUMN occurred_at timestamptz;
ALTER TABLE rewards.auth_account_projection ADD COLUMN deleted_at timestamptz, ADD COLUMN email_confirmed_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE rewards.scoring_rules ADD CONSTRAINT cm113_fixture_unique_key UNIQUE(rule_key);
\ir ../../supabase/migrations/20261221114000_rewards_scoring_kernel.sql
DO $$BEGIN
 IF has_function_privilege('authenticated','rewards.cm113_score_trusted_event(uuid)','EXECUTE') OR has_function_privilege('anon','rewards.cm113_score_trusted_event(uuid)','EXECUTE') OR has_function_privilege('service_role','rewards.cm113_score_trusted_event(uuid)','EXECUTE') OR has_function_privilege('rewards_report_worker','rewards.cm113_score_trusted_event(uuid)','EXECUTE') THEN RAISE EXCEPTION 'Scoring kernel exposed'; END IF;
END$$;
INSERT INTO rewards.scoring_rules VALUES
 ('00000000-0000-4000-8000-000000000101','profile_photo',true),
 ('00000000-0000-4000-8000-000000000102','tournament_registration',true),
 ('00000000-0000-4000-8000-000000000103','tournament_no_show',true),
 ('00000000-0000-4000-8000-000000000104','tournament_withdrawal',true);
INSERT INTO rewards.scoring_rule_versions(id,rule_id,points,frequency,conditions,effective_from)
VALUES
 ('00000000-0000-4000-8000-000000000111','00000000-0000-4000-8000-000000000101',20,'once','{}',now()-interval '1 day'),
 ('00000000-0000-4000-8000-000000000112','00000000-0000-4000-8000-000000000102',10,'event','{}',now()-interval '1 day'),
 ('00000000-0000-4000-8000-000000000113','00000000-0000-4000-8000-000000000103',20,'event','{}',now()-interval '1 day'),
 ('00000000-0000-4000-8000-000000000114','00000000-0000-4000-8000-000000000104',50,'event','{}',now()-interval '1 day');
-- A fresh synthetic member; validate accounting separately from existing scanner fixtures.
INSERT INTO rewards.players VALUES ('00000000-0000-4000-8000-000000000105','active','00000000-0000-4000-8000-000000000115');
INSERT INTO rewards.auth_account_projection(id,created_at,banned_until) VALUES ('00000000-0000-4000-8000-000000000115',now()-interval '2 days',NULL);
INSERT INTO rewards.identity_links(player_id,auth_user_id,normalized_id,valid_from,verified_at)
VALUES ('00000000-0000-4000-8000-000000000105','00000000-0000-4000-8000-000000000115','synthetic-cm113',now()-interval '1 day',now()-interval '1 day');
INSERT INTO rewards.wallets(player_id) VALUES('00000000-0000-4000-8000-000000000105');
UPDATE rewards.system_settings SET mode='active' WHERE id=1;
INSERT INTO rewards.activity_events(id,player_id,event_type,event_key,source_ref,status,occurred_at) VALUES
 ('00000000-0000-4000-8000-000000000121','00000000-0000-4000-8000-000000000105','tournament_registration','reg1','fixture','eligible',now()),
 ('00000000-0000-4000-8000-000000000122','00000000-0000-4000-8000-000000000105','tournament_no_show','match1','fixture','eligible',now()),
 ('00000000-0000-4000-8000-000000000123','00000000-0000-4000-8000-000000000105','profile_photo','first-photo','fixture','eligible',now()),
 ('00000000-0000-4000-8000-000000000124','00000000-0000-4000-8000-000000000105','tournament_withdrawal','withdraw1','fixture','eligible',now()),
 ('00000000-0000-4000-8000-000000000125','00000000-0000-4000-8000-000000000105','tournament_no_show','match2','fixture','eligible',now()),
 ('00000000-0000-4000-8000-000000000126','00000000-0000-4000-8000-000000000105','tournament_registration','reg2','fixture','eligible',now()),
 ('00000000-0000-4000-8000-000000000127','00000000-0000-4000-8000-000000000105','tournament_registration','pending1','fixture','pending',now()),
 ('00000000-0000-4000-8000-000000000128','00000000-0000-4000-8000-000000000105','tournament_registration','reg3','fixture','eligible',now()+interval '1 day');
DO $$DECLARE p uuid:='00000000-0000-4000-8000-000000000105'; BEGIN
 IF (SELECT applied_points FROM rewards.cm113_score_trusted_event('00000000-0000-4000-8000-000000000121'))<>10 THEN RAISE EXCEPTION 'Registration score'; END IF;
 IF (SELECT applied_points FROM rewards.cm113_score_trusted_event('00000000-0000-4000-8000-000000000122'))<>-10 THEN RAISE EXCEPTION 'Floor not applied'; END IF;
 IF (SELECT available FROM rewards.wallets WHERE player_id=p)<>0 THEN RAISE EXCEPTION 'Negative balance'; END IF;
 IF (SELECT applied_points FROM rewards.cm113_score_trusted_event('00000000-0000-4000-8000-000000000123'))<>20 THEN RAISE EXCEPTION 'Photo score'; END IF;
 IF (SELECT outcome FROM rewards.cm113_score_trusted_event('00000000-0000-4000-8000-000000000123'))<>'duplicate' THEN RAISE EXCEPTION 'Photo duplicate'; END IF;
 IF (SELECT outcome FROM rewards.cm113_score_trusted_event('00000000-0000-4000-8000-000000000122'))<>'duplicate' OR (SELECT available FROM rewards.wallets WHERE player_id=p)<>20 THEN RAISE EXCEPTION 'Penalty replay'; END IF;
 PERFORM rewards.post_delta(p,'fixture-reserve',0,-5,5,0,'Fixture reserve',NULL,NULL,NULL);
 IF (SELECT applied_points FROM rewards.cm113_score_trusted_event('00000000-0000-4000-8000-000000000124'))<>-15 THEN RAISE EXCEPTION 'Withdrawal floor'; END IF;
 IF (SELECT reserved FROM rewards.wallets WHERE player_id=p)<>5 THEN RAISE EXCEPTION 'Reserved balance changed'; END IF;
 IF (SELECT applied_points FROM rewards.cm113_score_trusted_event('00000000-0000-4000-8000-000000000125'))<>0 THEN RAISE EXCEPTION 'Zero balance penalty'; END IF;
 IF (SELECT applied_points FROM rewards.cm113_score_trusted_event('00000000-0000-4000-8000-000000000126'))<>10 THEN RAISE EXCEPTION 'Subsequent registration'; END IF;
 IF (SELECT outcome FROM rewards.cm113_score_trusted_event('00000000-0000-4000-8000-000000000125'))<>'duplicate' OR (SELECT available FROM rewards.wallets WHERE player_id=p)<>10 THEN RAISE EXCEPTION 'Deferred debt'; END IF;
 BEGIN PERFORM rewards.cm113_score_trusted_event('00000000-0000-4000-8000-000000000127'); RAISE EXCEPTION 'Pending event accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM rewards.cm113_score_trusted_event('00000000-0000-4000-8000-000000000128'); RAISE EXCEPTION 'Future event accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF (SELECT lifetime_earned FROM rewards.wallets WHERE player_id=p)<>15 THEN RAISE EXCEPTION 'Ledger wallet invariant'; END IF;
END$$;
-- Editing a future version cannot alter a historical award. A later event sees the new amount.
UPDATE rewards.scoring_rule_versions SET effective_until=clock_timestamp() WHERE id='00000000-0000-4000-8000-000000000112';
INSERT INTO rewards.scoring_rule_versions(id,rule_id,points,frequency,conditions,effective_from)
SELECT '00000000-0000-4000-8000-000000000116','00000000-0000-4000-8000-000000000102',12,'event','{}',effective_until FROM rewards.scoring_rule_versions WHERE id='00000000-0000-4000-8000-000000000112';
INSERT INTO rewards.activity_events(id,player_id,event_type,event_key,source_ref,status,occurred_at) VALUES
 ('00000000-0000-4000-8000-000000000129','00000000-0000-4000-8000-000000000105','tournament_registration','reg4','fixture','eligible',clock_timestamp());
DO $$BEGIN
 IF (SELECT applied_points FROM rewards.cm113_score_trusted_event('00000000-0000-4000-8000-000000000129'))<>12 THEN RAISE EXCEPTION 'Prospective version'; END IF;
 IF (SELECT applied_points FROM rewards.cm113_score_trusted_event('00000000-0000-4000-8000-000000000121'))<>10 THEN RAISE EXCEPTION 'Historical amount changed'; END IF;
END$$;
-- Player sees the real reason, never raw internal identifiers or private source data.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000115',false);
DO $$BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.rewards_my_history_v2() h WHERE h.reason_key='tournament_no_show' AND h.earned=-10)
 OR NOT EXISTS(SELECT 1 FROM public.rewards_my_history_v2() h WHERE h.reason_key='profile_photo' AND h.earned=20)
 OR NOT EXISTS(SELECT 1 FROM public.rewards_my_history_v2() h WHERE h.reason_key='tournament_withdrawal' AND h.earned=-15)
 OR NOT EXISTS(SELECT 1 FROM public.rewards_my_history_v2() h WHERE h.reason_key='tournament_registration' AND h.earned=12)
 THEN RAISE EXCEPTION 'Scoring history labels missing'; END IF;
END$$;
RESET ROLE;
UPDATE rewards.system_settings SET mode='paused' WHERE id=1;
DO $$BEGIN IF (SELECT outcome FROM rewards.cm113_score_trusted_event('00000000-0000-4000-8000-000000000126'))<>'inactive' THEN RAISE EXCEPTION 'Pause guard'; END IF; END$$;
SELECT 'CM113 kernel — zero floor, no debt, reserve preservation, one-time photo, confirmed event, role isolation PASS' AS result;
