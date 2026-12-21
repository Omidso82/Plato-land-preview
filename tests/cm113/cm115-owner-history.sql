\set ON_ERROR_STOP on
\ir official-penalties.sql
\ir ../../ops/rewards/CM115-OWNER-MEMBER-HISTORY-CANDIDATE.sql
INSERT INTO rewards.manager_permissions(auth_user_id,permission_key) VALUES('00000000-0000-4000-8000-000000000011','identity.verify'),('00000000-0000-4000-8000-000000000012','identity.verify');
DO $$BEGIN
 IF has_function_privilege('anon','public.rewards_cm115_owner_member_history(uuid,integer,integer)','EXECUTE') OR has_function_privilege('service_role','public.rewards_cm115_owner_member_history(uuid,integer,integer)','EXECUTE') THEN RAISE EXCEPTION 'Member ledger exposed'; END IF;
END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
DO $$DECLARE p uuid:='00000000-0000-4000-8000-000000000105'; first_id uuid; second_id uuid; BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.rewards_cm115_owner_member_history(p,6,0)) THEN RAISE EXCEPTION 'Missing owner member history'; END IF;
 SELECT transaction_id INTO first_id FROM public.rewards_cm115_owner_member_history(p,1,0);
 SELECT transaction_id INTO second_id FROM public.rewards_cm115_owner_member_history(p,1,1);
 IF first_id IS NULL OR second_id IS NULL OR first_id=second_id THEN RAISE EXCEPTION 'Incorrect paging'; END IF;
 IF EXISTS(SELECT 1 FROM public.rewards_cm115_owner_member_history('00000000-0000-4000-8000-000000000999',6,0)) THEN RAISE EXCEPTION 'Cross-member leak'; END IF;
 BEGIN PERFORM public.rewards_cm115_owner_member_history(p,7,0); RAISE EXCEPTION 'Invalid limit accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END$$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000012',false);
DO $$BEGIN
 BEGIN PERFORM public.rewards_cm115_owner_member_history('00000000-0000-4000-8000-000000000105',6,0); RAISE EXCEPTION 'Delegate accessed ledger'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END$$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000115',false);
DO $$BEGIN
 BEGIN PERFORM public.rewards_cm115_owner_member_history('00000000-0000-4000-8000-000000000105',6,0); RAISE EXCEPTION 'Player accessed owner ledger'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END$$;
RESET ROLE;
SELECT 'CM115 owner member ledger ACL and pagination PASS' AS result;
