\set ON_ERROR_STOP on
\ir ../cm113/profile-photo.sql
ALTER TABLE public.profiles ADD COLUMN created_at timestamptz NOT NULL DEFAULT now();
-- Complete a second valid existing profile, in addition to the already-photo-credited fixture.
INSERT INTO public.profiles(id,display_name,plato_id) VALUES
 ('00000000-0000-4000-8000-000000000115','Existing profile','synthetic-cm113')
 ON CONFLICT(id) DO UPDATE SET display_name=EXCLUDED.display_name,plato_id=EXCLUDED.plato_id;
\ir ../../supabase/migrations/20261221180000_cm117_profile_completion_award.sql
DO $$BEGIN
 IF has_function_privilege('authenticated','private.cm117_reconcile_profile_completion(integer)','EXECUTE') OR
 has_function_privilege('anon','private.cm117_reconcile_profile_completion(integer)','EXECUTE') OR
 has_function_privilege('service_role','private.cm117_reconcile_profile_completion(integer)','EXECUTE') OR
 has_function_privilege('rewards_report_worker','private.cm117_reconcile_profile_completion(integer)','EXECUTE') THEN RAISE EXCEPTION 'Worker exposed'; END IF;
END$$;
-- Paused and invalid batch limits must not award.
UPDATE rewards.system_settings SET mode='paused' WHERE id=1;
DO $$BEGIN
 IF private.cm117_reconcile_profile_completion(100)<>0 THEN RAISE EXCEPTION 'Pause failed'; END IF;
 BEGIN PERFORM private.cm117_reconcile_profile_completion(0); RAISE EXCEPTION 'Invalid batch accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END$$;
UPDATE rewards.system_settings SET mode='active' WHERE id=1;
CREATE TEMP TABLE cm117_prior AS SELECT player_id,available,lifetime_earned,reserved,spent FROM rewards.wallets;
DO $$BEGIN
 IF private.cm117_reconcile_profile_completion(100)<>2 THEN RAISE EXCEPTION 'Expected two existing valid profiles'; END IF;
 IF private.cm117_reconcile_profile_completion(100)<>0 THEN RAISE EXCEPTION 'Duplicate credit'; END IF;
 IF (SELECT count(*) FROM rewards.point_transactions t JOIN rewards.activity_events e ON e.id=t.event_id WHERE e.event_type='profile_completion' AND t.delta_earned=10 AND t.delta_available=10 AND t.delta_reserved=0 AND t.delta_spent=0)<>2 THEN RAISE EXCEPTION 'Two exact ledger awards required'; END IF;
 IF EXISTS(SELECT 1 FROM rewards.wallets w JOIN cm117_prior p USING(player_id) WHERE w.reserved<>p.reserved OR w.spent<>p.spent OR (w.player_id IN ('00000000-0000-4000-8000-000000000105','00000000-0000-4000-8000-000000000305') AND (w.available<>p.available+10 OR w.lifetime_earned<>p.lifetime_earned+10))) THEN RAISE EXCEPTION 'Wallet mismatch'; END IF;
END$$;
-- Editing/recreating source does not re-award the same member.
UPDATE public.profiles SET display_name='Edited',plato_id='PHOTO-TEST' WHERE id='00000000-0000-4000-8000-000000000315';
DO $$BEGIN IF private.cm117_reconcile_profile_completion(100)<>0 THEN RAISE EXCEPTION 'Edit replay'; END IF; END$$;
-- New future profile must wait for a matching verified link, then receive exactly one award.
INSERT INTO rewards.players VALUES('00000000-0000-4000-8000-000000000505','active','00000000-0000-4000-8000-000000000515');
INSERT INTO rewards.auth_account_projection(id,created_at,banned_until) VALUES('00000000-0000-4000-8000-000000000515',now()-interval '1 day',NULL);
INSERT INTO rewards.wallets(player_id) VALUES('00000000-0000-4000-8000-000000000505');
DO $$BEGIN IF private.cm117_reconcile_profile_completion(100)<>0 THEN RAISE EXCEPTION 'Auth account alone awarded'; END IF; END$$;
INSERT INTO public.profiles(id,display_name,plato_id) VALUES('00000000-0000-4000-8000-000000000515','Future profile','FUTURE-ID');
DO $$BEGIN IF private.cm117_reconcile_profile_completion(100)<>0 THEN RAISE EXCEPTION 'Unlinked profile awarded'; END IF; END$$;
INSERT INTO rewards.identity_links(player_id,auth_user_id,normalized_id,valid_from,verified_at)
VALUES('00000000-0000-4000-8000-000000000505','00000000-0000-4000-8000-000000000515','future-id',now()-interval '1 second',now()-interval '1 second');
UPDATE rewards.auth_account_projection SET banned_until=now()+interval '1 day' WHERE id='00000000-0000-4000-8000-000000000515';
DO $$BEGIN IF private.cm117_reconcile_profile_completion(100)<>0 THEN RAISE EXCEPTION 'Banned account awarded'; END IF; END$$;
UPDATE rewards.auth_account_projection SET banned_until=NULL WHERE id='00000000-0000-4000-8000-000000000515';
DO $$DECLARE first_run integer; retry_run integer; actual_balance bigint; BEGIN
 first_run:=private.cm117_reconcile_profile_completion(100);
 IF first_run<>1 THEN RAISE EXCEPTION 'Future profile first award expected 1 got %',first_run; END IF;
 retry_run:=private.cm117_reconcile_profile_completion(100);
 IF retry_run<>0 THEN RAISE EXCEPTION 'Future profile retry expected 0 got %',retry_run; END IF;
 SELECT available INTO actual_balance FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000505';
 IF actual_balance<>10 THEN RAISE EXCEPTION 'Future profile wallet expected 10 got %',actual_balance; END IF;
 END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000515',false);
DO $$BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.rewards_my_history_v2() WHERE event_title='ساخت پروفایل معتبر' AND earned=10 AND available_change=10) THEN RAISE EXCEPTION 'Player history title missing'; END IF;
END$$;
RESET ROLE;
-- Synthetic fixture only: even if a historical canonical identifier could be reassigned,
-- source uniqueness refuses a second profile reward across different member IDs.
UPDATE rewards.identity_links SET valid_until=clock_timestamp() WHERE player_id='00000000-0000-4000-8000-000000000505' AND valid_until IS NULL;
UPDATE public.profiles SET plato_id='ALTERNATE-ID' WHERE id='00000000-0000-4000-8000-000000000515';
INSERT INTO rewards.players VALUES('00000000-0000-4000-8000-000000000506','active','00000000-0000-4000-8000-000000000516');
INSERT INTO rewards.auth_account_projection(id,created_at,banned_until) VALUES('00000000-0000-4000-8000-000000000516',now()-interval '1 day',NULL);
INSERT INTO rewards.wallets(player_id) VALUES('00000000-0000-4000-8000-000000000506');
INSERT INTO public.profiles(id,display_name,plato_id) VALUES('00000000-0000-4000-8000-000000000516','Duplicate identity fixture','FUTURE-ID');
INSERT INTO rewards.identity_links(player_id,auth_user_id,normalized_id,valid_from,verified_at)
VALUES ('00000000-0000-4000-8000-000000000506','00000000-0000-4000-8000-000000000516','future-id',now()-interval '1 second',now()-interval '1 second');
DO $$BEGIN
 IF private.cm117_reconcile_profile_completion(100)<>0 THEN RAISE EXCEPTION 'Canonical ID duplicate awarded'; END IF;
 IF (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000506')<>0 THEN RAISE EXCEPTION 'Duplicate account wallet changed'; END IF;
END$$;
-- Test fixture makes email confirmation nullable, as in production.
ALTER TABLE rewards.auth_account_projection ALTER COLUMN email_confirmed_at DROP NOT NULL;
UPDATE rewards.identity_links SET normalized_id='new-id' WHERE player_id='00000000-0000-4000-8000-000000000506' AND valid_until IS NULL;
UPDATE public.profiles SET plato_id='NEW-ID' WHERE id='00000000-0000-4000-8000-000000000516';
UPDATE rewards.auth_account_projection SET email_confirmed_at=NULL WHERE id='00000000-0000-4000-8000-000000000516';
DO $$BEGIN IF private.cm117_reconcile_profile_completion(100)<>0 THEN RAISE EXCEPTION 'Unconfirmed email awarded'; END IF; END$$;
UPDATE rewards.auth_account_projection SET email_confirmed_at=clock_timestamp() WHERE id='00000000-0000-4000-8000-000000000516';
DO $$BEGIN IF private.cm117_reconcile_profile_completion(100)<>1 THEN RAISE EXCEPTION 'Newly confirmed unique profile not awarded'; END IF; END$$;
SELECT 'CM117 verified profile: eligibility, once, pause, ACL, future reconciliation, wallet + history PASS' AS result;
