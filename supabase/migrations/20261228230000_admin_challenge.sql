BEGIN;
-- Admin Challenge v1. Independent module; disabled until owner configures and activates it.
CREATE TABLE rewards.admin_challenge_settings (
 id boolean PRIMARY KEY DEFAULT true CHECK(id), enabled boolean NOT NULL DEFAULT false,
 admin_win_mode text NOT NULL DEFAULT 'unset' CHECK(admin_win_mode IN ('unset','every_win','first_match')),
 monthly_prize_pip integer NOT NULL DEFAULT 0 CHECK(monthly_prize_pip BETWEEN 0 AND 1000),
 updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO rewards.admin_challenge_settings(id) VALUES(true);
CREATE TABLE rewards.admin_challenge_admins (
 player_id uuid PRIMARY KEY REFERENCES rewards.players(id), slot integer NOT NULL UNIQUE CHECK(slot BETWEEN 1 AND 999),
 capacity integer NOT NULL DEFAULT 10 CHECK(capacity BETWEEN 1 AND 100), enabled boolean NOT NULL DEFAULT true,
 games jsonb NOT NULL CHECK(jsonb_typeof(games)='array' AND jsonb_array_length(games) BETWEEN 1 AND 20), updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE rewards.admin_challenge_matches (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), token uuid NOT NULL UNIQUE,
 day date NOT NULL, member_id uuid NOT NULL REFERENCES rewards.players(id), admin_id uuid NOT NULL REFERENCES rewards.players(id),
 attempt integer NOT NULL CHECK(attempt IN (1,2)), admin_win_mode text NOT NULL CHECK(admin_win_mode IN ('every_win','first_match')), slot integer NOT NULL, game text NOT NULL, rules text NOT NULL,
 member_name text NOT NULL, member_plato text NOT NULL, admin_name text NOT NULL, admin_plato text NOT NULL,
 state text NOT NULL DEFAULT 'reserved' CHECK(state IN ('reserved','started','submitted','disputed','settled','rerolled','expired','void')),
 winner text CHECK(winner IN ('member','admin')), score text, note text, decision_reason text,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), started_at timestamptz, submitted_at timestamptz, settled_at timestamptz,
 charge_tx uuid REFERENCES rewards.point_transactions(id), award_tx uuid REFERENCES rewards.point_transactions(id),
 CHECK(member_id<>admin_id), UNIQUE(member_id,day,attempt), CHECK((attempt=2)=(charge_tx IS NOT NULL)),
 CHECK(state<>'settled' OR (winner IS NOT NULL AND settled_at IS NOT NULL)),
 CHECK(state NOT IN ('submitted','disputed') OR (winner IS NOT NULL AND submitted_at IS NOT NULL))
);
CREATE UNIQUE INDEX admin_challenge_one_live ON rewards.admin_challenge_matches(member_id,day) WHERE state<>'rerolled';
CREATE INDEX admin_challenge_admin_day ON rewards.admin_challenge_matches(admin_id,day,created_at);
CREATE TABLE rewards.admin_challenge_streaks (
 player_id uuid NOT NULL REFERENCES rewards.players(id), role text NOT NULL CHECK(role IN ('member','admin')), last_day date NOT NULL,
 cycle_start date, length integer NOT NULL CHECK(length BETWEEN 0 AND 7), best integer NOT NULL CHECK(best BETWEEN 0 AND 7), PRIMARY KEY(player_id,role)
);
CREATE TABLE rewards.admin_challenge_prizes (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), player_id uuid NOT NULL REFERENCES rewards.players(id), role text NOT NULL CHECK(role IN ('member','admin')),
 kind text NOT NULL CHECK(kind IN ('bronze','silver','gold','monthly')), cycle_start date NOT NULL, earned_day date NOT NULL, pip integer NOT NULL CHECK(pip>0),
 delivered_at timestamptz, delivery_note text, delivered_by uuid,
 UNIQUE(player_id,role,kind,cycle_start), CHECK((delivered_at IS NULL)=(delivered_by IS NULL))
);
CREATE UNIQUE INDEX admin_challenge_one_monthly ON rewards.admin_challenge_prizes(cycle_start) WHERE kind='monthly';
DO $$ DECLARE t text; BEGIN FOREACH t IN ARRAY ARRAY['admin_challenge_settings','admin_challenge_admins','admin_challenge_matches','admin_challenge_streaks','admin_challenge_prizes'] LOOP
 EXECUTE format('ALTER TABLE rewards.%I ENABLE ROW LEVEL SECURITY',t);
 EXECUTE format('REVOKE ALL ON rewards.%I FROM PUBLIC,anon,authenticated,service_role',t);
END LOOP; END $$;
CREATE FUNCTION rewards.ac_day() RETURNS date LANGUAGE sql STABLE SET search_path='pg_catalog' AS $$ SELECT (now() AT TIME ZONE 'Asia/Tehran')::date $$;
CREATE FUNCTION rewards.ac_lock() RETURNS void LANGUAGE plpgsql SET search_path='pg_catalog' AS $$ BEGIN
 -- Existing club mode gate locks before wallet operations. Serialize reservations,
 -- changes to capacity, rerolls and results with one independent transaction lock.
 IF NOT rewards.report_mode_is_active() THEN RAISE EXCEPTION 'club_paused' USING ERRCODE='P0001'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('rewards.admin_challenge.v1',0));
END $$;
CREATE FUNCTION rewards.ac_expire() RETURNS void LANGUAGE sql SET search_path='pg_catalog' AS $$
 UPDATE rewards.admin_challenge_matches SET state='expired' WHERE day<rewards.ac_day() AND state IN ('reserved','started')
$$;
CREATE FUNCTION rewards.ac_history_event(p_player uuid,p_match uuid,p_day date,p_type text,p_title text,p_note text) RETURNS uuid LANGUAGE plpgsql SET search_path='pg_catalog' AS $$
DECLARE e uuid; BEGIN
 INSERT INTO rewards.activity_events(player_id,event_type,event_key,occurred_at,activity_date,source_ref,status)
 VALUES(p_player,p_type,'admin-challenge:'||p_match,clock_timestamp(),p_day,'admin-challenge:'||p_match,'eligible') RETURNING id INTO e;
 INSERT INTO rewards.cm113_event_details(event_id,player_id,public_title,public_note) VALUES(e,p_player,p_title,p_note);
 RETURN e;
END $$;
CREATE FUNCTION rewards.ac_candidates(p_member uuid,p_exclude uuid DEFAULT NULL)
RETURNS TABLE(player_id uuid,slot integer,capacity integer,used bigint,games jsonb,display_name text,plato_id text)
LANGUAGE sql STABLE SET search_path='pg_catalog' AS $$
 SELECT a.player_id,a.slot,a.capacity,u.n,a.games,m.display_name,m.plato_id FROM rewards.admin_challenge_admins a
 JOIN rewards.cm154_members() m ON m.member_id=a.player_id
 CROSS JOIN LATERAL (SELECT count(*) n FROM rewards.admin_challenge_matches x WHERE x.admin_id=a.player_id AND x.day=rewards.ac_day() AND x.state NOT IN ('rerolled','void','expired')) u
 WHERE a.enabled AND a.player_id IS DISTINCT FROM p_member AND a.player_id IS DISTINCT FROM p_exclude AND u.n<a.capacity
$$;
-- Process only chronological terminal matches; unresolved confirmations block later streak awards.
-- The first non-rerolled reservation of an admin's day is the official streak match.
CREATE FUNCTION rewards.ac_streak(p_player uuid,p_role text) RETURNS void LANGUAGE plpgsql SET search_path='pg_catalog' AS $$
DECLARE s rewards.admin_challenge_streaks%ROWTYPE; r record; last date; n integer:=0; best integer:=0; cycle date; tier text; amt int; e uuid; tx uuid;
BEGIN
 SELECT * INTO s FROM rewards.admin_challenge_streaks WHERE player_id=p_player AND role=p_role;
 IF FOUND THEN last:=s.last_day;n:=s.length;best:=s.best;cycle:=s.cycle_start; END IF;
 FOR r IN SELECT DISTINCT ON (day) day,state,winner,id,game,admin_win_mode,award_tx FROM rewards.admin_challenge_matches
   WHERE state<>'rerolled' AND (last IS NULL OR day>last) AND ((p_role='admin' AND admin_id=p_player) OR (p_role='member' AND member_id=p_player))
   ORDER BY day,created_at,id LOOP
   IF r.state NOT IN ('settled','void','expired') THEN EXIT; END IF;
   IF last IS NULL OR r.day<>last+1 OR n=7 THEN n:=0;cycle:=NULL; END IF;
   IF r.state='settled' AND r.winner=p_role THEN
     IF p_role='admin' AND r.admin_win_mode='first_match' AND r.award_tx IS NULL THEN
       IF NOT EXISTS(SELECT 1 FROM rewards.cm154_members() WHERE member_id=p_player) THEN RAISE EXCEPTION 'ineligible_winner'; END IF;
       e:=rewards.ac_history_event(p_player,r.id,r.day,'challenge_award','برد چالش ادمین‌ها',r.game);
       tx:=rewards.post_delta(p_player,'admin-challenge:win:'||r.id,5,5,0,0,'برد چالش ادمین‌ها',rewards.current_actor(),e,NULL);
       UPDATE rewards.admin_challenge_matches SET award_tx=tx WHERE id=r.id;
     END IF;
     IF n=0 THEN cycle:=r.day; END IF; n:=n+1; best:=greatest(best,n);
     tier:=CASE n WHEN 3 THEN 'bronze' WHEN 5 THEN 'silver' WHEN 7 THEN 'gold' END;
     amt:=CASE n WHEN 3 THEN 1 WHEN 5 THEN 1 WHEN 7 THEN 3 END;
     IF tier IS NOT NULL THEN INSERT INTO rewards.admin_challenge_prizes(player_id,role,kind,cycle_start,earned_day,pip) VALUES(p_player,p_role,tier,cycle,r.day,amt) ON CONFLICT DO NOTHING; END IF;
   ELSE n:=0;cycle:=NULL; END IF;
   last:=r.day;
   INSERT INTO rewards.admin_challenge_streaks VALUES(p_player,p_role,last,cycle,n,best)
   ON CONFLICT(player_id,role) DO UPDATE SET last_day=excluded.last_day,cycle_start=excluded.cycle_start,length=excluded.length,best=excluded.best;
 END LOOP;
END $$;
CREATE FUNCTION public.rewards_challenge_public() RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='pg_catalog' AS $$
 SELECT jsonb_build_object('enabled',s.enabled AND s.admin_win_mode<>'unset' AND EXISTS(SELECT 1 FROM rewards.system_settings WHERE id=1 AND mode='active'), 'day',rewards.ac_day(), 'slots',coalesce((SELECT jsonb_agg(slot ORDER BY slot) FROM rewards.ac_candidates(NULL)), '[]'::jsonb)) FROM rewards.admin_challenge_settings s WHERE id
$$;
CREATE FUNCTION public.rewards_challenge_spin(p_token uuid,p_expected_attempt integer) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE me uuid:=rewards.cm154_require_member(); prev rewards.admin_challenge_matches%ROWTYPE; prior rewards.admin_challenge_matches%ROWTYPE; a record; m record; g jsonb; e uuid; tx uuid; result uuid:=gen_random_uuid(); ex uuid;
BEGIN
 IF p_token IS NULL OR p_expected_attempt IS NULL OR p_expected_attempt NOT IN (1,2) THEN RAISE EXCEPTION 'invalid_spin'; END IF;
 PERFORM rewards.ac_lock();
 SELECT * INTO prior FROM rewards.admin_challenge_matches WHERE token=p_token;
 IF FOUND THEN IF prior.member_id<>me OR prior.attempt<>p_expected_attempt THEN RAISE EXCEPTION 'invalid_spin'; END IF; RETURN prior.id; END IF;
 IF NOT EXISTS(SELECT 1 FROM rewards.admin_challenge_settings WHERE id AND enabled AND admin_win_mode<>'unset') THEN RAISE EXCEPTION 'challenge_closed'; END IF;
 IF EXISTS(SELECT 1 FROM rewards.admin_challenge_admins WHERE player_id=me AND enabled) THEN RAISE EXCEPTION 'admin_cannot_spin'; END IF;
 SELECT * INTO prev FROM rewards.admin_challenge_matches WHERE member_id=me AND day=rewards.ac_day() AND state<>'rerolled';
 IF p_expected_attempt=1 THEN IF FOUND THEN RAISE EXCEPTION 'already_spun'; END IF;
 ELSE IF NOT FOUND OR prev.attempt<>1 OR prev.state<>'reserved' THEN RAISE EXCEPTION 'reroll_unavailable'; END IF; ex:=prev.admin_id; END IF;
 SELECT * INTO a FROM rewards.ac_candidates(me,ex) ORDER BY random() LIMIT 1;
 IF NOT FOUND THEN RAISE EXCEPTION 'no_capacity'; END IF;
 SELECT value INTO g FROM jsonb_array_elements(a.games) ORDER BY random() LIMIT 1;
 SELECT * INTO STRICT m FROM rewards.cm154_members() WHERE member_id=me;
 IF p_expected_attempt=2 THEN
   IF (SELECT available FROM rewards.wallets WHERE player_id=me FOR UPDATE)<2 THEN RAISE EXCEPTION 'insufficient_points'; END IF;
   e:=rewards.ac_history_event(me,result,rewards.ac_day(),'admin_challenge_reroll','چرخش دوم چالش ادمین‌ها','مصرف ۲ امتیاز باشگاه');
   tx:=rewards.post_delta(me,'admin-challenge:reroll:'||result,0,-2,0,2,'چرخش دوم چالش ادمین‌ها',rewards.current_actor(),e,NULL);
   UPDATE rewards.admin_challenge_matches SET state='rerolled' WHERE id=prev.id;
   PERFORM rewards.ac_expire(); PERFORM rewards.ac_streak(prev.admin_id,'admin');
 END IF;
 INSERT INTO rewards.admin_challenge_matches(id,token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato,charge_tx)
 VALUES(result,p_token,rewards.ac_day(),me,a.player_id,p_expected_attempt,(SELECT admin_win_mode FROM rewards.admin_challenge_settings WHERE id),a.slot,g->>'name',g->>'rules',m.display_name,m.plato_id,a.display_name,a.plato_id,tx);
 RETURN result;
END $$;
CREATE FUNCTION rewards.ac_settle(p_match uuid,p_winner text,p_reason text) RETURNS void LANGUAGE plpgsql SET search_path='pg_catalog' AS $$
DECLARE r rewards.admin_challenge_matches%ROWTYPE; player uuid; e uuid; tx uuid; mode text; eligible boolean;
BEGIN
 SELECT * INTO STRICT r FROM rewards.admin_challenge_matches WHERE id=p_match FOR UPDATE;
 IF r.state NOT IN ('submitted','disputed') OR p_winner IS NULL OR p_winner NOT IN ('member','admin') THEN RAISE EXCEPTION 'invalid_result'; END IF;
 player:=CASE p_winner WHEN 'member' THEN r.member_id ELSE r.admin_id END;
 IF NOT EXISTS(SELECT 1 FROM rewards.cm154_members() WHERE member_id=player) THEN RAISE EXCEPTION 'ineligible_winner'; END IF;
 mode:=r.admin_win_mode;
 eligible:=p_winner='member' OR mode='every_win';
 IF eligible THEN
  e:=rewards.ac_history_event(player,r.id,r.day,'challenge_award','برد چالش ادمین‌ها',r.game);
  tx:=rewards.post_delta(player,'admin-challenge:win:'||r.id,5,5,0,0,'برد چالش ادمین‌ها',rewards.current_actor(),e,NULL);
 END IF;
 UPDATE rewards.admin_challenge_matches SET state='settled',winner=p_winner,decision_reason=p_reason,settled_at=clock_timestamp(),award_tx=tx WHERE id=r.id;
 PERFORM rewards.ac_expire(); PERFORM rewards.ac_streak(r.member_id,'member'); PERFORM rewards.ac_streak(r.admin_id,'admin');
END $$;
CREATE FUNCTION public.rewards_challenge_action(p_match uuid,p_action text,p_winner text DEFAULT NULL,p_score text DEFAULT NULL,p_note text DEFAULT NULL) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE r rewards.admin_challenge_matches%ROWTYPE; me uuid; owner_actor uuid; owner_action boolean:=p_action IN ('resolve','void');
BEGIN
 IF p_match IS NULL OR p_action IS NULL OR length(coalesce(p_score,''))>100 OR length(coalesce(p_note,''))>500 THEN RAISE EXCEPTION 'invalid_action'; END IF;
 IF owner_action THEN owner_actor:=rewards.cm154_require_owner(); ELSE me:=rewards.cm154_require_member(); END IF;
 PERFORM rewards.ac_lock(); SELECT * INTO STRICT r FROM rewards.admin_challenge_matches WHERE id=p_match FOR UPDATE;
 IF NOT owner_action AND me NOT IN (r.member_id,r.admin_id) THEN RAISE EXCEPTION 'denied' USING ERRCODE='42501'; END IF;
 IF p_action='start' AND r.state='reserved' AND r.day=rewards.ac_day() THEN
  UPDATE rewards.admin_challenge_matches SET state='started',started_at=clock_timestamp() WHERE id=r.id;
 ELSIF p_action='submit' AND me=r.admin_id AND r.state IN ('reserved','started') AND r.day=rewards.ac_day() AND p_winner IN ('admin','member') AND length(btrim(coalesce(p_score,'')))>0 THEN
  UPDATE rewards.admin_challenge_matches SET state='submitted',winner=p_winner,score=btrim(p_score),submitted_at=clock_timestamp() WHERE id=r.id;
 ELSIF p_action='confirm' AND me=r.member_id AND r.state='submitted' THEN PERFORM rewards.ac_settle(r.id,r.winner,NULL);
 ELSIF p_action='dispute' AND me=r.member_id AND r.state='submitted' AND length(btrim(coalesce(p_note,'')))>0 THEN
  UPDATE rewards.admin_challenge_matches SET state='disputed',note=btrim(p_note) WHERE id=r.id;
 ELSIF p_action='resolve' AND r.state IN ('submitted','disputed') AND p_winner IN ('admin','member') AND length(btrim(coalesce(p_note,'')))>0 AND length(btrim(coalesce(p_score,'')))>0 THEN
  UPDATE rewards.admin_challenge_matches SET score=btrim(p_score) WHERE id=r.id; PERFORM rewards.ac_settle(r.id,p_winner,btrim(p_note));
 ELSIF p_action='void' AND r.state IN ('reserved','started','submitted','disputed','expired') AND length(btrim(coalesce(p_note,'')))>0 THEN
  UPDATE rewards.admin_challenge_matches SET state='void',decision_reason=btrim(p_note) WHERE id=r.id;
  PERFORM rewards.ac_expire();PERFORM rewards.ac_streak(r.member_id,'member');PERFORM rewards.ac_streak(r.admin_id,'admin');
 ELSE RAISE EXCEPTION 'invalid_state'; END IF;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(rewards.current_actor(),'admin_challenge.'||p_action,'admin_challenge_match',r.id,CASE WHEN owner_action THEN btrim(p_note) ELSE p_action END);
 RETURN (SELECT state FROM rewards.admin_challenge_matches WHERE id=r.id);
END $$;
CREATE FUNCTION rewards.ac_match_json(r rewards.admin_challenge_matches) RETURNS jsonb LANGUAGE sql STABLE SET search_path='pg_catalog' AS $$
 SELECT jsonb_build_object('id',r.id,'day',r.day,'attempt',r.attempt,'slot',r.slot,'game',r.game,'rules',r.rules,'state',CASE WHEN r.day<rewards.ac_day() AND r.state IN ('reserved','started') THEN 'expired' ELSE r.state END,'member_name',r.member_name,'member_plato',r.member_plato,'admin_name',r.admin_name,'admin_plato',r.admin_plato,'winner',r.winner,'score',r.score,'note',r.note,'decision_reason',r.decision_reason,'points',CASE WHEN r.award_tx IS NOT NULL THEN 5 ELSE 0 END)
$$;
CREATE FUNCTION public.rewards_challenge_state() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE me uuid:=rewards.cm154_require_member(); today date:=rewards.ac_day(); v rewards.admin_challenge_matches%ROWTYPE; admin boolean; slots jsonb;
BEGIN
 SELECT EXISTS(SELECT 1 FROM rewards.admin_challenge_admins WHERE player_id=me AND enabled) INTO admin;
 SELECT * INTO v FROM rewards.admin_challenge_matches WHERE member_id=me AND day=today AND state<>'rerolled';
 SELECT coalesce(jsonb_agg(slot ORDER BY slot),'[]'::jsonb) INTO slots FROM rewards.ac_candidates(me,CASE WHEN v.attempt=1 THEN v.admin_id ELSE NULL END);
 RETURN jsonb_build_object('enabled',(public.rewards_challenge_public()->>'enabled')::boolean,'day',today,'is_admin',admin,'slots',slots,'available',(SELECT available FROM rewards.wallets WHERE player_id=me),'today_match',CASE WHEN v.id IS NOT NULL THEN rewards.ac_match_json(v) ELSE NULL END,
  'member_matches',coalesce((SELECT jsonb_agg(rewards.ac_match_json(q.m) ORDER BY q.day DESC,q.created_at DESC) FROM (SELECT x AS m,x.day,x.created_at FROM rewards.admin_challenge_matches x WHERE member_id=me AND state<>'rerolled' ORDER BY day DESC,created_at DESC LIMIT 50) q),'[]'::jsonb),
  'admin_matches',coalesce((SELECT jsonb_agg(rewards.ac_match_json(q.m) ORDER BY q.day DESC,q.created_at ASC) FROM (SELECT x AS m,x.day,x.created_at FROM rewards.admin_challenge_matches x WHERE admin_id=me AND state<>'rerolled' ORDER BY day DESC,created_at ASC LIMIT 100) q),'[]'::jsonb),
  'streaks',coalesce((SELECT jsonb_agg(jsonb_build_object('role',role,'length',CASE WHEN last_day<today-1 THEN 0 ELSE length END,'best',best,'last_day',last_day)) FROM rewards.admin_challenge_streaks WHERE player_id=me),'[]'::jsonb),
  'prizes',coalesce((SELECT jsonb_agg(jsonb_build_object('kind',kind,'role',role,'earned_day',earned_day,'pip',pip,'delivered',delivered_at IS NOT NULL) ORDER BY earned_day DESC) FROM (SELECT * FROM rewards.admin_challenge_prizes WHERE player_id=me ORDER BY earned_day DESC LIMIT 100) z),'[]'::jsonb));
END $$;
CREATE FUNCTION public.rewards_challenge_owner_config(p_enabled boolean,p_mode text,p_monthly_pip integer) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE actor uuid:=rewards.cm154_require_owner(); BEGIN
 IF p_enabled IS NULL OR p_mode IS NULL OR p_mode NOT IN ('every_win','first_match','unset') OR p_monthly_pip IS NULL OR p_monthly_pip NOT BETWEEN 0 AND 1000 THEN RAISE EXCEPTION 'invalid_config'; END IF;
 -- Pausing must be possible even when the club is paused.
 IF p_enabled THEN PERFORM rewards.ac_lock(); IF p_mode='unset' OR NOT EXISTS(SELECT 1 FROM rewards.ac_candidates(NULL)) THEN RAISE EXCEPTION 'configure_admins_first'; END IF;
 ELSE PERFORM pg_advisory_xact_lock(hashtextextended('rewards.admin_challenge.v1',0)); END IF;
 UPDATE rewards.admin_challenge_settings SET enabled=p_enabled,admin_win_mode=p_mode,monthly_prize_pip=p_monthly_pip,updated_at=clock_timestamp() WHERE id;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,reason,details) VALUES(actor,'admin_challenge.config','admin_challenge','تنظیمات چالش',jsonb_build_object('enabled',p_enabled,'admin_win_mode',p_mode,'monthly_prize_pip',p_monthly_pip));
END $$;
CREATE FUNCTION public.rewards_challenge_owner_admin(p_plato text,p_slot integer,p_capacity integer,p_games jsonb,p_enabled boolean) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE actor uuid:=rewards.cm154_require_owner(); p uuid; g jsonb; BEGIN
 IF p_plato IS NULL OR p_slot IS NULL OR p_slot NOT BETWEEN 1 AND 999 OR p_capacity IS NULL OR p_capacity NOT BETWEEN 1 AND 100 OR p_enabled IS NULL OR p_games IS NULL OR jsonb_typeof(p_games)<>'array' THEN RAISE EXCEPTION 'invalid_admin'; END IF;
 IF jsonb_array_length(p_games) NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'invalid_games'; END IF;
 FOR g IN SELECT value FROM jsonb_array_elements(p_games) LOOP
 IF jsonb_typeof(g)<>'object' OR jsonb_typeof(g->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(g->'rules') IS DISTINCT FROM 'string' OR length(btrim(g->>'name')) NOT BETWEEN 1 AND 80 OR length(btrim(g->>'rules')) NOT BETWEEN 1 AND 2000 OR (g-'name'-'rules')<>'{}'::jsonb THEN RAISE EXCEPTION 'invalid_games'; END IF; END LOOP;
 IF (SELECT count(DISTINCT lower(btrim(value->>'name'))) FROM jsonb_array_elements(p_games))<>jsonb_array_length(p_games) THEN RAISE EXCEPTION 'duplicate_game'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('rewards.admin_challenge.v1',0));
 SELECT member_id INTO p FROM rewards.cm154_members() WHERE normalized_id=lower(btrim(p_plato)); IF p IS NULL THEN RAISE EXCEPTION 'member_not_found'; END IF;
 IF p_enabled AND EXISTS(SELECT 1 FROM rewards.admin_challenge_matches WHERE member_id=p AND day=rewards.ac_day() AND state NOT IN ('rerolled','void','expired')) THEN RAISE EXCEPTION 'already_playing_as_member'; END IF;
 IF p_capacity < (SELECT count(*) FROM rewards.admin_challenge_matches WHERE admin_id=p AND day=rewards.ac_day() AND state NOT IN ('rerolled','void','expired')) THEN RAISE EXCEPTION 'capacity_below_reserved'; END IF;
 INSERT INTO rewards.admin_challenge_admins(player_id,slot,capacity,enabled,games) VALUES(p,p_slot,p_capacity,p_enabled,p_games)
 ON CONFLICT(player_id) DO UPDATE SET slot=excluded.slot,capacity=excluded.capacity,enabled=excluded.enabled,games=excluded.games,updated_at=clock_timestamp();
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(actor,'admin_challenge.admin_config','player',p,'تنظیم ظرفیت و بازی ادمین');
END $$;
CREATE FUNCTION rewards.ac_month(p_day date) RETURNS TABLE(first_day date,last_day date) LANGUAGE sql STABLE SET search_path='pg_catalog' AS $$
 SELECT min(b.gregorian_date),max(b.gregorian_date) FROM rewards.persian_calendar a JOIN rewards.persian_calendar b ON left(a.archive_date,7)=left(b.archive_date,7) WHERE a.gregorian_date=p_day
$$;
CREATE FUNCTION rewards.ac_rank(p_start date,p_end date,p_role text) RETURNS jsonb LANGUAGE sql STABLE SET search_path='pg_catalog' AS $$
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY wins DESC,played DESC,plato_id),'[]'::jsonb) FROM (
 SELECT CASE p_role WHEN 'admin' THEN x.admin_id ELSE x.member_id END player_id,
 max(CASE p_role WHEN 'admin' THEN x.admin_name ELSE x.member_name END) name,
 max(CASE p_role WHEN 'admin' THEN x.admin_plato ELSE x.member_plato END) plato_id,
 count(*) total,count(*) FILTER(WHERE state='settled') played,count(*) FILTER(WHERE state='settled' AND winner=p_role) wins,
 count(*) FILTER(WHERE state='settled' AND winner<>p_role) losses,
 coalesce(max(st.best),0) best_streak,
 coalesce(round(100.0*count(*) FILTER(WHERE state='settled' AND winner=p_role)/nullif(count(*) FILTER(WHERE state='settled'),0),1),0) win_rate,
 round(100.0*count(*) FILTER(WHERE state='settled')/count(*),1) completion_rate
 FROM rewards.admin_challenge_matches x LEFT JOIN rewards.admin_challenge_streaks st ON st.player_id=CASE p_role WHEN 'admin' THEN x.admin_id ELSE x.member_id END AND st.role=p_role WHERE x.day BETWEEN p_start AND p_end AND state<>'rerolled' GROUP BY 1
 ) q
$$;
CREATE FUNCTION public.rewards_challenge_owner_state(p_day date DEFAULT NULL,p_offset integer DEFAULT 0) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE actor uuid:=rewards.cm154_require_owner(); start_day date; end_day date; today date:=rewards.ac_day(); BEGIN
 IF p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000 THEN RAISE EXCEPTION 'invalid_offset'; END IF;
 SELECT first_day,last_day INTO start_day,end_day FROM rewards.ac_month(coalesce(p_day,today)); IF start_day IS NULL THEN RAISE EXCEPTION 'invalid_month'; END IF;
 RETURN jsonb_build_object('settings',(SELECT to_jsonb(s)-'id' FROM rewards.admin_challenge_settings s WHERE id),'day',today,'month_start',start_day,'month_end',end_day,
 'admins',coalesce((SELECT jsonb_agg(jsonb_build_object('plato_id',m.plato_id,'name',m.display_name,'slot',a.slot,'capacity',a.capacity,'enabled',a.enabled,'games',a.games,'used',(SELECT count(*) FROM rewards.admin_challenge_matches x WHERE x.admin_id=a.player_id AND x.day=today AND x.state NOT IN ('rerolled','void','expired'))) ORDER BY a.slot) FROM rewards.admin_challenge_admins a JOIN rewards.cm154_members() m ON m.member_id=a.player_id),'[]'::jsonb),
 'matches',coalesce((SELECT jsonb_agg(rewards.ac_match_json(q.m) ORDER BY q.day DESC,q.created_at DESC) FROM (SELECT x AS m,x.day,x.created_at FROM rewards.admin_challenge_matches x WHERE day BETWEEN start_day AND end_day ORDER BY day DESC,created_at DESC LIMIT 51 OFFSET p_offset) q),'[]'::jsonb),
 'unresolved',coalesce((SELECT jsonb_agg(rewards.ac_match_json(q.m) ORDER BY q.day,q.created_at) FROM (SELECT x AS m,x.day,x.created_at FROM rewards.admin_challenge_matches x WHERE state IN ('submitted','disputed') ORDER BY day,created_at LIMIT 100) q),'[]'::jsonb),
 'admin_rank',rewards.ac_rank(start_day,end_day,'admin'),'member_rank',rewards.ac_rank(start_day,end_day,'member'),
 'prizes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',q.id,'name',m.display_name,'plato_id',m.plato_id,'kind',q.kind,'role',q.role,'pip',q.pip,'earned_day',q.earned_day,'delivered',q.delivered_at IS NOT NULL) ORDER BY q.earned_day DESC) FROM (SELECT * FROM rewards.admin_challenge_prizes WHERE delivered_at IS NULL OR earned_day BETWEEN start_day AND end_day ORDER BY earned_day DESC LIMIT 300) q LEFT JOIN rewards.cm154_members() m ON m.member_id=q.player_id),'[]'::jsonb));
END $$;
CREATE FUNCTION public.rewards_challenge_owner_sync() RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE actor uuid:=rewards.cm154_require_owner(); r record; BEGIN
 PERFORM rewards.ac_lock(); PERFORM rewards.ac_expire();
 FOR r IN SELECT member_id player,'member'::text role FROM rewards.admin_challenge_matches WHERE state<>'rerolled' UNION SELECT admin_id,'admin' FROM rewards.admin_challenge_matches WHERE state<>'rerolled' LOOP PERFORM rewards.ac_streak(r.player,r.role); END LOOP;
END $$;
CREATE FUNCTION public.rewards_challenge_owner_monthly(p_day date,p_plato text,p_reason text) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE actor uuid:=rewards.cm154_require_owner(); start_day date; end_day date; p uuid; max_wins bigint; v_wins bigint; amt int; result uuid; BEGIN
 IF p_reason IS NULL OR length(btrim(p_reason)) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'reason_required'; END IF;
 PERFORM rewards.ac_lock(); PERFORM rewards.ac_expire();
 SELECT first_day,last_day INTO start_day,end_day FROM rewards.ac_month(p_day); IF end_day IS NULL OR end_day>=rewards.ac_day() THEN RAISE EXCEPTION 'month_not_finished'; END IF;
 IF EXISTS(SELECT 1 FROM rewards.admin_challenge_matches WHERE day BETWEEN start_day AND end_day AND state IN ('submitted','disputed')) THEN RAISE EXCEPTION 'unresolved_results'; END IF;
 SELECT member_id INTO p FROM rewards.cm154_members() WHERE normalized_id=lower(btrim(p_plato)); IF p IS NULL THEN RAISE EXCEPTION 'member_not_found'; END IF;
 SELECT max(wins),max(wins) FILTER(WHERE admin_id=p) INTO max_wins,v_wins FROM (SELECT admin_id,count(*) wins FROM rewards.admin_challenge_matches WHERE day BETWEEN start_day AND end_day AND state='settled' AND winner='admin' GROUP BY admin_id) z;
 IF v_wins IS NULL OR v_wins<>max_wins OR v_wins=0 THEN RAISE EXCEPTION 'not_monthly_winner'; END IF;
 SELECT monthly_prize_pip INTO amt FROM rewards.admin_challenge_settings WHERE id; IF amt<=0 THEN RAISE EXCEPTION 'prize_not_configured'; END IF;
 INSERT INTO rewards.admin_challenge_prizes(player_id,role,kind,cycle_start,earned_day,pip) VALUES(p,'admin','monthly',start_day,end_day,amt) RETURNING id INTO result;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(actor,'admin_challenge.monthly_award','admin_challenge_prize',result,btrim(p_reason)); RETURN result;
END $$;
-- Pips are entitlements, never an automatic purchase, transfer or wallet debit. Owner
-- attests actual external delivery after reviewing the existing club budget.
CREATE FUNCTION public.rewards_challenge_owner_delivered(p_prize uuid,p_note text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE actor uuid:=rewards.cm154_require_owner(); BEGIN
 IF p_note IS NULL OR length(btrim(p_note)) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'reason_required'; END IF;
 UPDATE rewards.admin_challenge_prizes SET delivered_at=clock_timestamp(),delivered_by=actor,delivery_note=btrim(p_note) WHERE id=p_prize AND delivered_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'already_delivered'; END IF;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(actor,'admin_challenge.prize_delivered','admin_challenge_prize',p_prize,btrim(p_note));
END $$;
DO $$ DECLARE f record; BEGIN
 FOR f IN SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid) args FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE (n.nspname='rewards' AND p.proname LIKE 'ac\_%' ESCAPE '\') OR (n.nspname='public' AND p.proname LIKE 'rewards\_challenge\_%' ESCAPE '\') LOOP
 EXECUTE format('REVOKE ALL ON FUNCTION %I.%I(%s) FROM PUBLIC,anon,authenticated,service_role',f.nspname,f.proname,f.args);
 IF f.nspname='public' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %I.%I(%s) TO authenticated',f.nspname,f.proname,f.args); END IF;
 END LOOP;
END $$;
GRANT EXECUTE ON FUNCTION public.rewards_challenge_public() TO anon;

-- Existing owner-confirmed Telegram delivery mechanism. Only final results and
-- names/Plato IDs are projected; never private notes, accounts, or wallet balances.
ALTER TABLE private.telegram_center_delivery DROP CONSTRAINT telegram_center_delivery_template_check;
ALTER TABLE private.telegram_center_delivery ADD CONSTRAINT telegram_center_delivery_template_check
 CHECK(template IN ('registration','predictions','prediction_results','prediction_ballots','active_ids','club_activity','club_rewards','club_report','challenge_daily','challenge_monthly','news'));
CREATE FUNCTION private.telegram_center_challenge_source(p_template text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE a date; b date; today date:=rewards.ac_day();
BEGIN
 IF NOT coalesce(private.has_role(array['owner']),false) THEN RAISE EXCEPTION 'owner required' USING ERRCODE='42501'; END IF;
 IF p_template='challenge_daily' THEN a:=today;b:=today;
 ELSIF p_template='challenge_monthly' THEN SELECT first_day,last_day INTO a,b FROM rewards.ac_month(today);b:=least(b,today);
 ELSE RAISE EXCEPTION 'invalid template'; END IF;
 RETURN jsonb_build_object('challenge',jsonb_build_object('start',a,'end',b,
 'played',(SELECT count(*) FROM rewards.admin_challenge_matches WHERE day BETWEEN a AND b AND state='settled'),
 'pending',(SELECT count(*) FROM rewards.admin_challenge_matches WHERE day BETWEEN a AND b AND state IN ('submitted','disputed','reserved','started') AND (day=today OR state IN ('submitted','disputed'))),
 'memberWins',(SELECT count(*) FROM rewards.admin_challenge_matches WHERE day BETWEEN a AND b AND state='settled' AND winner='member'),
 'adminWins',(SELECT count(*) FROM rewards.admin_challenge_matches WHERE day BETWEEN a AND b AND state='settled' AND winner='admin'),
 'rank',rewards.ac_rank(a,b,'admin'),
 'matches',CASE WHEN p_template='challenge_daily' THEN coalesce((SELECT jsonb_agg(jsonb_build_object('member_name',m.member_name,'member_plato',m.member_plato,'admin_name',m.admin_name,'admin_plato',m.admin_plato,'game',m.game,'score',m.score,'winner',m.winner,'points',CASE WHEN m.award_tx IS NULL THEN 0 ELSE 5 END) ORDER BY m.created_at) FROM rewards.admin_challenge_matches m WHERE m.day=a AND m.state='settled'),'[]'::jsonb) ELSE '[]'::jsonb END,
 'prizes',coalesce((SELECT jsonb_agg(jsonb_build_object('name',m.display_name,'plato_id',m.plato_id,'kind',p.kind,'pip',p.pip,'delivered',p.delivered_at IS NOT NULL) ORDER BY p.earned_day,m.plato_id) FROM rewards.admin_challenge_prizes p JOIN rewards.cm154_members() m ON m.member_id=p.player_id WHERE p.earned_day BETWEEN a AND b),'[]'::jsonb)));
END $$;
REVOKE ALL ON FUNCTION private.telegram_center_challenge_source(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.telegram_center_challenge_source(text) TO p08_ir_service;
COMMIT;
