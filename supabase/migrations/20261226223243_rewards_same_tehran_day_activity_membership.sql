-- Owner-approved same Tehran calendar day eligibility, effective 1405-10-05.
-- Preserve ambiguity/transfer checks, cutoff, security, and all prior days.
CREATE OR REPLACE FUNCTION rewards.ingest_daily_candidate(p_id text, p_day date, p_source text)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE a timestamptz; b timestamptz; p uuid; n integer; instant_at timestamptz;
BEGIN
IF p_day IS NULL OR p_id IS NULL OR btrim(p_id)='' OR p_source IS NULL OR btrim(p_source)='' THEN RAISE EXCEPTION 'Invalid input'; END IF;
a:=p_day::timestamp AT TIME ZONE 'Asia/Tehran'; b:=(p_day+1)::timestamp AT TIME ZONE 'Asia/Tehran';
instant_at:=rewards.instant_evidence_time(p_day,p_source);
IF b>now() AND instant_at IS NULL THEN RETURN 'review'; END IF;
-- Same lock as CM110's profile identity writer; no identity write privilege needed.
PERFORM pg_advisory_xact_lock(hashtextextended('rewards.identity_links',0));
SELECT count(*) INTO n FROM rewards.identity_links l WHERE l.normalized_id=lower(btrim(p_id)) AND ((instant_at IS NULL AND l.valid_from<b AND (l.valid_until IS NULL OR l.valid_until>a)) OR (instant_at IS NOT NULL AND l.valid_from<=instant_at AND (l.valid_until IS NULL OR l.valid_until>instant_at)));
IF n<>1 THEN RETURN 'review'; END IF;
SELECT l.player_id INTO p FROM rewards.identity_links l JOIN rewards.auth_account_projection u ON u.id=l.auth_user_id AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp()) JOIN rewards.players m ON m.id=l.player_id WHERE l.normalized_id=lower(btrim(p_id)) AND ((instant_at IS NULL AND ((p_day<DATE '2026-12-26' AND l.valid_from<=a AND l.verified_at<=a AND u.created_at<=a) OR (p_day>=DATE '2026-12-26' AND l.valid_from<b AND l.verified_at<b AND u.created_at<b)) AND (l.valid_until IS NULL OR l.valid_until>=b)) OR (instant_at IS NOT NULL AND l.valid_from<=instant_at AND (l.valid_until IS NULL OR l.valid_until>instant_at) AND l.verified_at<=instant_at AND u.created_at<=instant_at)) AND m.status='active';
IF NOT FOUND THEN RETURN 'review'; END IF;
-- A transferred ID cannot credit a second player on the same day. Preserve the first claim.
IF EXISTS(SELECT 1 FROM rewards.daily_identity_claims WHERE normalized_id=lower(btrim(p_id)) AND activity_date=p_day AND player_id<>p) THEN RETURN 'review'; END IF;
PERFORM rewards.claim_daily_identity(p_id,p_day,p);
INSERT INTO rewards.activity_events(player_id,event_type,event_key,activity_date,source_ref,status) VALUES(p,'daily_activity',p_day::text,p_day,p_source,'eligible') ON CONFLICT DO NOTHING;
IF FOUND THEN RETURN 'eligible'; ELSE RETURN 'duplicate'; END IF;
END; $function$;
CREATE OR REPLACE FUNCTION rewards_private.capture_scanner_activity()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE actor uuid; stamp timestamptz; d date; old_receipt rewards.scanner_activity_receipts%ROWTYPE;
 ids text[]; matches integer; selected_day date; explicit_day boolean:=false; historical boolean:=false; day_start timestamptz; day_end timestamptz; cutoff date; started_at timestamptz; new_status text:='pending'; detail jsonb;
BEGIN
 -- Trigger only on the already RLS-authorized approved review. Never trust a client timestamp.
 actor:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
 IF actor IS NULL OR actor<>NEW.reviewer_id OR NEW.status<>'approved' THEN RETURN NEW; END IF;
 IF NOT EXISTS(SELECT 1 FROM rewards.system_settings WHERE id=1 AND mode='active') THEN RETURN NEW; END IF;
 stamp:=clock_timestamp(); d:=(stamp AT TIME ZONE 'Asia/Tehran')::date;
 SELECT u.activity_date INTO selected_day FROM public.plato_id_scanner_uploads u WHERE u.id=NEW.scan_id AND u.status='needs_review' AND u.ocr_result<>'{}'::jsonb;
 explicit_day:=selected_day IS NOT NULL;
 IF explicit_day THEN d:=selected_day; END IF;
 historical:=explicit_day AND d<(stamp AT TIME ZONE 'Asia/Tehran')::date;
 day_start:=d::timestamp AT TIME ZONE 'Asia/Tehran'; day_end:=(d+1)::timestamp AT TIME ZONE 'Asia/Tehran';
 PERFORM pg_advisory_xact_lock(hashtextextended('rewards.scanner.scan:'||NEW.scan_id::text,0));
 SELECT * INTO old_receipt FROM rewards.scanner_activity_receipts WHERE scan_id=NEW.scan_id ORDER BY revision DESC LIMIT 1;
 IF FOUND THEN
   IF old_receipt.activity_date<>d OR old_receipt.status<>'pending' THEN
      d:=old_receipt.activity_date; new_status:='review'; detail:=jsonb_build_object('reason','revision_after_day_or_processing');
   ELSE
      UPDATE rewards.scanner_activity_receipts SET status='superseded' WHERE review_id=old_receipt.review_id AND status='pending';
      IF NOT FOUND THEN new_status:='review'; detail:=jsonb_build_object('reason','revision_during_processing'); END IF;
   END IF;
 ELSIF NEW.revision<>1 THEN
   new_status:='review'; detail:=jsonb_build_object('reason','pre_activation_review');
 END IF;
 IF NOT EXISTS(SELECT 1 FROM public.plato_id_scanner_uploads u WHERE u.id=NEW.scan_id AND u.status='needs_review' AND u.ocr_result<>'{}'::jsonb) THEN
   new_status:='review'; detail:=jsonb_build_object('reason','no_server_ocr_evidence');
 END IF;
 IF explicit_day THEN
   SELECT a.instant_day,a.started_at INTO cutoff,started_at FROM rewards.independent_source_activation a WHERE singleton;
 END IF;
 IF explicit_day AND (cutoff IS NULL OR started_at IS NULL OR (historical AND day_start<started_at) OR d<cutoff OR d>(stamp AT TIME ZONE 'Asia/Tehran')::date) THEN
   new_status:='review'; detail:=jsonb_build_object('reason','activity_date_outside_activation');
 END IF;
 SELECT coalesce(array_agg(x ORDER BY x COLLATE "C"),ARRAY[]::text[]) INTO ids
 FROM (SELECT DISTINCT lower(regexp_replace(btrim(v),'^@','')) AS x
       FROM jsonb_array_elements_text(NEW.canonical_ids) v) s
 WHERE length(x) BETWEEN 1 AND 80 AND left(x,1)<>'@' AND x !~ '[[:space:][:cntrl:]]';
 SELECT count(DISTINCT l.normalized_id) INTO matches FROM rewards.identity_links l
 JOIN rewards.players m ON m.id=l.player_id WHERE m.status='active' AND l.normalized_id=ANY(ids)
 AND ((historical AND ((d<DATE '2026-12-26' AND l.valid_from<=day_start AND l.verified_at<=day_start) OR (d>=DATE '2026-12-26' AND l.valid_from<day_end AND l.verified_at<day_end)) AND (l.valid_until IS NULL OR l.valid_until>=day_end)) OR (NOT historical AND l.valid_from<=stamp AND l.verified_at<=stamp AND (l.valid_until IS NULL OR l.valid_until>stamp)));
 INSERT INTO rewards.scanner_activity_receipts(review_id,scan_id,revision,received_at,activity_date,normalized_ids,matched_count,status,result,explicit_activity_date)
 VALUES(NEW.id,NEW.scan_id,NEW.revision,stamp,d,ids,matches,new_status,detail,explicit_day);
 RETURN NEW;
END $function$;
