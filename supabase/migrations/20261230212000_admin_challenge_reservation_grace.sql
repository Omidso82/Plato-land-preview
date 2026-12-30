-- R136: owner-approved reservation grace, including eligible legacy-expired rows during the window. No fixture or point backfill.
BEGIN;
CREATE OR REPLACE FUNCTION rewards.ac_result_deadline(r rewards.admin_challenge_matches)
 RETURNS timestamp with time zone
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog'
AS $function$
 SELECT ((r.day+1)::timestamp + CASE WHEN rewards.ac_started_on_day(r) OR (r.created_at >= (r.day::timestamp AT TIME ZONE 'Asia/Tehran') AND r.created_at < ((r.day+1)::timestamp AT TIME ZONE 'Asia/Tehran')) THEN interval '2 hours' ELSE interval '0 hours' END) AT TIME ZONE 'Asia/Tehran'
$function$;

CREATE OR REPLACE FUNCTION rewards.ac_result_open(r rewards.admin_challenge_matches)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog'
AS $function$
 SELECT coalesce(
  (r.state IN ('reserved','started','submitted') AND r.day=rewards.ac_day())
  OR (r.day=rewards.ac_day()-1 AND rewards.ac_result_now()<rewards.ac_result_deadline(r)
      AND ( (r.state='started' AND rewards.ac_started_on_day(r))
        OR (r.state IN ('reserved','expired') AND r.started_at IS NULL
          AND r.created_at >= (r.day::timestamp AT TIME ZONE 'Asia/Tehran')
          AND r.created_at < ((r.day+1)::timestamp AT TIME ZONE 'Asia/Tehran')
          AND r.winner IS NULL AND r.award_tx IS NULL AND r.settled_at IS NULL AND r.submitted_at IS NULL
          AND NOT EXISTS(SELECT 1 FROM rewards.admin_challenge_prizes p WHERE p.kind='monthly' AND r.day BETWEEN p.cycle_start AND p.earned_day))
      )),false)
$function$;

CREATE OR REPLACE FUNCTION rewards.ac_match_json(r rewards.admin_challenge_matches)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog'
AS $function$
 SELECT jsonb_build_object('id',r.id,'day',r.day,'attempt',r.attempt,'slot',r.slot,'game',r.game,'rules',r.rules,'state',CASE WHEN r.state='expired' AND rewards.ac_result_open(r) THEN 'reserved' WHEN r.day<rewards.ac_day() AND r.state IN ('reserved','started') AND NOT rewards.ac_result_open(r) THEN 'expired' ELSE r.state END,'member_name',r.member_name,'member_plato',r.member_plato,'admin_name',r.admin_name,'admin_plato',r.admin_plato,'winner',r.winner,'score',r.score,'note',r.note,'decision_reason',r.decision_reason,'can_submit',rewards.ac_result_open(r),'can_recover',rewards.ac_owner_late_recoverable(r),'grace_active',r.day<rewards.ac_day() AND rewards.ac_result_open(r),'result_deadline',rewards.ac_result_deadline(r),'points',CASE WHEN r.award_tx IS NOT NULL THEN 5 ELSE 0 END)
$function$;

CREATE OR REPLACE FUNCTION public.rewards_challenge_results_state(p_day date DEFAULT NULL::date, p_offset integer DEFAULT 0, p_filter text DEFAULT 'all'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE me uuid:=rewards.ac_require_result_operator(); today date:=rewards.ac_day(); d date:=coalesce(p_day,today);
BEGIN
 IF p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000 OR p_filter IS NULL OR p_filter NOT IN ('all','awaiting','submitted','settled','other') OR d>today THEN RAISE EXCEPTION 'invalid_action'; END IF;
 RETURN jsonb_build_object('day',today,'selected_day',d,'matches',coalesce((
 SELECT jsonb_agg((rewards.ac_match_json(q.m)-'note'-'decision_reason')||jsonb_build_object('can_submit',q.member_id<>me AND rewards.ac_result_open(q.m)) ORDER BY q.created_at,q.id)
 FROM (SELECT x AS m,x.member_id,x.day,x.state,x.created_at,x.id FROM rewards.admin_challenge_matches x WHERE x.day=d AND (
 p_filter='all' OR (p_filter='awaiting' AND rewards.ac_result_open(x)) OR (p_filter='submitted' AND (x.state='disputed' OR (x.state='submitted' AND NOT rewards.ac_result_open(x)))) OR (p_filter='settled' AND x.state='settled') OR (p_filter='other' AND ((x.state IN ('void','expired','rerolled') AND NOT rewards.ac_result_open(x)) OR (x.day<today AND x.state IN ('reserved','started') AND NOT rewards.ac_result_open(x))))) ORDER BY x.created_at,x.id LIMIT 51 OFFSET p_offset) q),'[]'::jsonb));
END $function$;

CREATE OR REPLACE FUNCTION rewards.ac_streak(p_player uuid, p_role text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE s rewards.admin_challenge_streaks%ROWTYPE; r record; last date; n integer:=0; best integer:=0; cycle date; tier text; amt int;
BEGIN
 IF p_role NOT IN ('member','admin') OR p_role IS NULL THEN RAISE EXCEPTION 'invalid_role'; END IF;
 SELECT * INTO s FROM rewards.admin_challenge_streaks WHERE player_id=p_player AND role=p_role;
 IF FOUND THEN last:=s.last_day;n:=s.length;best:=s.best;cycle:=s.cycle_start; END IF;
 FOR r IN
   SELECT day,
     coalesce(bool_or(state='settled' AND winner=p_role),false) AS won,
     bool_or(state NOT IN ('settled','void','expired') OR rewards.ac_result_open(m)) AS pending
   FROM rewards.admin_challenge_matches m
   WHERE state<>'rerolled' AND (last IS NULL OR day>last)
     AND ((p_role='admin' AND admin_id=p_player) OR (p_role='member' AND member_id=p_player))
   GROUP BY day ORDER BY day
 LOOP
   -- A confirmed admin win makes the date successful immediately. Without a win,
   -- today remains open for later games; a past day with pending results is unresolved.
   IF NOT r.won AND (r.pending OR (p_role='admin' AND r.day>=rewards.ac_day())) THEN EXIT; END IF;
   IF last IS NULL OR r.day<>last+1 OR n=7 THEN n:=0;cycle:=NULL; END IF;
   IF r.won THEN
     IF n=0 THEN cycle:=r.day; END IF; n:=n+1; best:=greatest(best,n);
     tier:=CASE n WHEN 3 THEN 'bronze' WHEN 5 THEN 'silver' WHEN 7 THEN 'gold' END;
     amt:=CASE n WHEN 3 THEN 1 WHEN 5 THEN 1 WHEN 7 THEN 3 END;
     IF tier IS NOT NULL THEN INSERT INTO rewards.admin_challenge_prizes(player_id,role,kind,cycle_start,earned_day,pip) VALUES(p_player,p_role,tier,cycle,r.day,amt) ON CONFLICT DO NOTHING; END IF;
   ELSE n:=0;cycle:=NULL; END IF;
   last:=r.day;
   INSERT INTO rewards.admin_challenge_streaks VALUES(p_player,p_role,last,cycle,n,best)
   ON CONFLICT(player_id,role) DO UPDATE SET last_day=excluded.last_day,cycle_start=excluded.cycle_start,length=excluded.length,best=excluded.best;
 END LOOP;
END $function$;

CREATE OR REPLACE FUNCTION rewards.ac_replay_late_winner(p_player uuid, p_role text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE r record; prior record; last date; n integer:=0; best integer:=0; cycle date; tier text; amt int;
 expected jsonb:='[]'::jsonb;
BEGIN
 IF p_role NOT IN ('member','admin') OR p_role IS NULL THEN RAISE EXCEPTION 'invalid_role'; END IF;
 FOR r IN
  SELECT day,coalesce(bool_or(state='settled' AND winner=p_role),false) AS won,
   bool_or(state NOT IN ('settled','void','expired') OR rewards.ac_result_open(m)) AS pending
  FROM rewards.admin_challenge_matches m WHERE state<>'rerolled'
   AND ((p_role='admin' AND admin_id=p_player) OR (p_role='member' AND member_id=p_player))
  GROUP BY day ORDER BY day
 LOOP
  IF NOT r.won AND (r.pending OR (p_role='admin' AND r.day>=rewards.ac_day())) THEN EXIT; END IF;
  IF last IS NULL OR r.day<>last+1 OR n=7 THEN n:=0;cycle:=NULL; END IF;
  IF r.won THEN
   IF n=0 THEN cycle:=r.day; END IF; n:=n+1; best:=greatest(best,n);
   tier:=CASE n WHEN 3 THEN 'bronze' WHEN 5 THEN 'silver' WHEN 7 THEN 'gold' END;
   amt:=CASE n WHEN 3 THEN 1 WHEN 5 THEN 1 WHEN 7 THEN 3 END;
   IF tier IS NOT NULL THEN expected:=expected||jsonb_build_array(jsonb_build_object('kind',tier,'cycle_start',cycle,'earned_day',r.day,'pip',amt)); END IF;
  ELSE n:=0;cycle:=NULL; END IF;
  last:=r.day;
 END LOOP;
 FOR prior IN SELECT kind,cycle_start,earned_day,pip FROM rewards.admin_challenge_prizes
  WHERE player_id=p_player AND role=p_role AND kind IN ('bronze','silver','gold')
 LOOP
  IF NOT expected @> jsonb_build_array(jsonb_build_object('kind',prior.kind,'cycle_start',prior.cycle_start,'earned_day',prior.earned_day,'pip',prior.pip)) THEN
   RAISE EXCEPTION 'late_prize_conflict';
  END IF;
 END LOOP;
 INSERT INTO rewards.admin_challenge_prizes(player_id,role,kind,cycle_start,earned_day,pip)
 SELECT p_player,p_role,x.kind,x.cycle_start,x.earned_day,x.pip FROM jsonb_to_recordset(expected) AS x(kind text,cycle_start date,earned_day date,pip integer)
 ON CONFLICT DO NOTHING;
 IF last IS NOT NULL THEN
  INSERT INTO rewards.admin_challenge_streaks VALUES(p_player,p_role,last,cycle,n,best)
  ON CONFLICT(player_id,role) DO UPDATE SET last_day=excluded.last_day,cycle_start=excluded.cycle_start,length=excluded.length,best=excluded.best;
 END IF;
END $function$;

CREATE OR REPLACE FUNCTION rewards.ac_settle(p_match uuid, p_winner text, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE r rewards.admin_challenge_matches%ROWTYPE; player uuid; e uuid; tx uuid; mode text; eligible boolean; replay_winner boolean:=false;
BEGIN
 SELECT * INTO STRICT r FROM rewards.admin_challenge_matches WHERE id=p_match FOR UPDATE;
 IF r.state NOT IN ('submitted','disputed') OR p_winner IS NULL OR p_winner NOT IN ('member','admin') THEN RAISE EXCEPTION 'invalid_result'; END IF;
 player:=CASE p_winner WHEN 'member' THEN r.member_id ELSE r.admin_id END;
 IF NOT EXISTS(SELECT 1 FROM rewards.cm154_members() WHERE member_id=player) THEN RAISE EXCEPTION 'ineligible_winner'; END IF;
 -- A legacy rollover can already have finalized a loss-day. Replay only a newly established
 -- earlier winning day, preserving existing milestone entitlements (fail closed on conflict).
 replay_winner:=r.day<rewards.ac_day()
  AND EXISTS(SELECT 1 FROM rewards.admin_challenge_streaks s WHERE s.player_id=player AND s.role=p_winner AND s.last_day>=r.day)
  AND NOT EXISTS(SELECT 1 FROM rewards.admin_challenge_matches x WHERE x.day=r.day AND x.state='settled' AND x.winner=p_winner
                  AND ((p_winner='member' AND x.member_id=player) OR (p_winner='admin' AND x.admin_id=player)));
 mode:=r.admin_win_mode;
 eligible:=p_winner='member' OR (p_winner='admin' AND mode='daily_win' AND NOT EXISTS (
   SELECT 1 FROM rewards.admin_challenge_matches x
   WHERE x.admin_id=r.admin_id AND x.day=r.day AND x.state='settled' AND x.winner='admin' AND x.award_tx IS NOT NULL
 ));
 IF mode<>'daily_win' THEN RAISE EXCEPTION 'invalid_admin_win_mode'; END IF;
 IF eligible THEN
  e:=rewards.ac_history_event(player,r.id,r.day,'challenge_award','برد چالش ادمین‌ها',r.game);
  tx:=rewards.post_delta(player,CASE WHEN p_winner='admin' THEN 'admin-challenge:admin-day:'||r.admin_id||':'||r.day ELSE 'admin-challenge:win:'||r.id END,5,5,0,0,'برد چالش ادمین‌ها',rewards.current_actor(),e,NULL);
 END IF;
 UPDATE rewards.admin_challenge_matches SET state='settled',winner=p_winner,decision_reason=p_reason,settled_at=clock_timestamp(),award_tx=tx WHERE id=r.id;
 PERFORM rewards.ac_expire();
 IF replay_winner AND p_winner='member' THEN PERFORM rewards.ac_replay_late_winner(r.member_id,'member');
 ELSE PERFORM rewards.ac_streak(r.member_id,'member'); END IF;
 IF replay_winner AND p_winner='admin' THEN PERFORM rewards.ac_replay_late_winner(r.admin_id,'admin');
 ELSE PERFORM rewards.ac_streak(r.admin_id,'admin'); END IF;
END $function$;
COMMIT;
