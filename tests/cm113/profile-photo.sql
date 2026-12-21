\set ON_ERROR_STOP on
\ir manual-awards.sql
ALTER TABLE public.profiles ADD COLUMN plato_id text, ADD COLUMN avatar_url text;
\ir ../../supabase/migrations/20261221121000_rewards_verified_profile_photo.sql
INSERT INTO rewards.players VALUES('00000000-0000-4000-8000-000000000305','active','00000000-0000-4000-8000-000000000315');
INSERT INTO rewards.auth_account_projection(id,created_at,banned_until) VALUES('00000000-0000-4000-8000-000000000315',now()-interval '2 days',NULL);
INSERT INTO rewards.identity_links(player_id,auth_user_id,normalized_id,valid_from,verified_at)
VALUES('00000000-0000-4000-8000-000000000305','00000000-0000-4000-8000-000000000315','photo-test',now()-interval '1 day',now()-interval '1 day');
INSERT INTO rewards.wallets(player_id) VALUES('00000000-0000-4000-8000-000000000305');
INSERT INTO public.profiles(id,display_name,plato_id,avatar_url) VALUES('00000000-0000-4000-8000-000000000315','Photo fixture','PHOTO-TEST','plato-land/accounts/00000000-0000-4000-8000-000000000315/avatars/00000000-0000-4000-8000-000000000321.jpg');
DO $$BEGIN
 IF has_table_privilege('authenticated','rewards.cm113_photo_receipts','SELECT') OR has_function_privilege('authenticated','public.rewards_cm113_photo_credit(uuid,uuid,text,integer,text)','EXECUTE') OR has_function_privilege('anon','public.rewards_cm113_photo_targets(uuid,boolean,uuid)','EXECUTE') OR NOT has_function_privilege('service_role','public.rewards_cm113_photo_credit(uuid,uuid,text,integer,text)','EXECUTE') THEN RAISE EXCEPTION 'Photo ACL mismatch'; END IF;
END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
SELECT public.rewards_cm113_configure_rule('profile_photo',20,true,'Verified photo policy');
RESET ROLE;
UPDATE rewards.system_settings SET mode='active' WHERE id=1;
SET ROLE service_role;
DO $$DECLARE a uuid:='00000000-0000-4000-8000-000000000315'; o uuid:='00000000-0000-4000-8000-000000000011'; k text:='plato-land/accounts/00000000-0000-4000-8000-000000000315/avatars/00000000-0000-4000-8000-000000000321.jpg';
BEGIN
 IF (SELECT count(*) FROM public.rewards_cm113_photo_targets(a,false,NULL))<>1 THEN RAISE EXCEPTION 'Own photo target missing'; END IF;
 IF (SELECT count(*) FROM public.rewards_cm113_photo_targets(o,true,NULL))<>1 THEN RAISE EXCEPTION 'Owner existing-photo target missing'; END IF;
 BEGIN PERFORM public.rewards_cm113_photo_targets(a,true,NULL); RAISE EXCEPTION 'Nonowner bulk accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.rewards_cm113_photo_credit('00000000-0000-4000-8000-000000000012',a,k,128,'image/jpeg'); RAISE EXCEPTION 'Delegate credit accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.rewards_cm113_photo_credit(a,a,k,128,'text/html'); RAISE EXCEPTION 'Invalid proof accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF public.rewards_cm113_photo_credit(a,a,replace(k,'321.jpg','322.jpg'),128,'image/jpeg')<>'changed' THEN RAISE EXCEPTION 'Changed key accepted'; END IF;
 IF public.rewards_cm113_photo_credit(o,a,k,128,'image/jpeg')<>'credited' THEN RAISE EXCEPTION 'Photo credit failed'; END IF;
 IF public.rewards_cm113_photo_credit(a,a,k,128,'image/jpeg')<>'duplicate' THEN RAISE EXCEPTION 'Photo duplicate failed'; END IF;
 IF EXISTS(SELECT 1 FROM public.rewards_cm113_photo_targets(a,false,NULL)) THEN RAISE EXCEPTION 'Duplicate candidate'; END IF;
END$$;
RESET ROLE;
UPDATE public.profiles SET avatar_url=replace(avatar_url,'321.jpg','322.jpg') WHERE id='00000000-0000-4000-8000-000000000315';
SET ROLE service_role;
DO $$BEGIN
 IF public.rewards_cm113_photo_credit('00000000-0000-4000-8000-000000000315','00000000-0000-4000-8000-000000000315','plato-land/accounts/00000000-0000-4000-8000-000000000315/avatars/00000000-0000-4000-8000-000000000322.jpg',128,'image/jpeg')<>'duplicate' THEN RAISE EXCEPTION 'Photo replacement credited'; END IF;
END$$;
RESET ROLE;
DO $$BEGIN IF (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000305')<>20 OR (SELECT count(*) FROM rewards.cm113_photo_receipts)<>1 THEN RAISE EXCEPTION 'Photo exactly-once wallet mismatch'; END IF; END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000315',false);
DO $$BEGIN IF NOT EXISTS(SELECT 1 FROM public.rewards_my_history_v2() WHERE reason_key='profile_photo' AND event_title='اولین عکس پروفایل' AND earned=20 AND source_key='profile') THEN RAISE EXCEPTION 'Photo history missing'; END IF; END$$;
RESET ROLE;
SELECT 'CM113 R07 profile photo exact proof boundary, owner backfill, once, changed key, replacement, history PASS' AS result;
