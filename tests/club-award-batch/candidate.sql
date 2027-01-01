-- DRAFT ONLY — PLATO-CLUB-AWARD-ACCESS-20270101 / private issue #51.
-- Not an applied migration. Review exact source/main and run isolated tests before promotion.
-- Proposed safety caps (not business rule changes): 20 members, 20 points/member, 100 points/batch, 24h draft expiry.
-- Existing CM113 owner check, ledger, receipt, RLS and ACL are not modified.
BEGIN;
CREATE TABLE private.club_award_batch_drafts (
  id uuid PRIMARY KEY,
  event_date date NOT NULL,
  title text NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
  input_items jsonb NOT NULL,
  items jsonb NOT NULL,
  digest text NOT NULL CHECK (digest ~ '^[0-9a-f]{64}$'),
  total_points bigint NOT NULL CHECK (total_points BETWEEN 1 AND 100),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  expires_at timestamptz NOT NULL DEFAULT (clock_timestamp() + interval '24 hours'),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','applied','rejected')),
  decided_at timestamptz,
  decided_by uuid,
  CHECK ((status='pending' AND decided_at IS NULL AND decided_by IS NULL) OR
         (status IN ('applied','rejected') AND decided_at IS NOT NULL AND decided_by IS NOT NULL))
);
ALTER TABLE private.club_award_batch_drafts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.club_award_batch_drafts FROM PUBLIC, anon, authenticated, service_role;
-- Draft creation is maintenance-only and cannot post points or pretend to be an owner.
CREATE FUNCTION private.club_award_batch_prepare(p_batch uuid,p_event_date date,p_title text,p_items jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path TO 'pg_catalog' AS $f$
DECLARE b private.club_award_batch_drafts%ROWTYPE; item jsonb; target record; out_items jsonb:='[]'; n bigint; total bigint:=0; normalized text; note_text text; title_text text:=btrim(p_title); digest_text text;
BEGIN
  IF current_user <> 'postgres' THEN RAISE EXCEPTION 'Maintenance role required' USING ERRCODE='42501'; END IF;
  IF p_batch IS NULL OR p_event_date IS NULL OR p_event_date>(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date
     OR nullif(title_text,'') IS NULL OR length(title_text)>200
     OR jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid batch' USING ERRCODE='22023'; END IF;
  IF jsonb_array_length(p_items) NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'Batch size outside approved candidate bounds'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('club-award-batch:'||p_batch::text,0));
  SELECT * INTO b FROM private.club_award_batch_drafts WHERE id=p_batch;
  IF FOUND THEN
    IF ROW(b.event_date,b.title,b.input_items) IS DISTINCT FROM ROW(p_event_date,title_text,p_items)
    THEN RAISE EXCEPTION 'Conflicting batch token' USING ERRCODE='23505'; END IF;
    RETURN jsonb_build_object('id',b.id,'digest',b.digest,'status',b.status,'total_points',b.total_points,'expires_at',b.expires_at);
  END IF;
  IF NOT rewards.report_mode_is_active() THEN RAISE EXCEPTION 'Club inactive'; END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
    IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR NOT (item ?& ARRAY['plato_id','points','note'])
       OR (item - ARRAY['plato_id','points','note']) <> '{}'::jsonb
       OR jsonb_typeof(item->'plato_id') IS DISTINCT FROM 'string' OR jsonb_typeof(item->'points') IS DISTINCT FROM 'number'
       OR jsonb_typeof(item->'note') IS DISTINCT FROM 'string'
       OR (item->>'points') !~ '^[1-9][0-9]?$' THEN RAISE EXCEPTION 'Invalid item'; END IF;
    normalized:=lower(regexp_replace(btrim(item->>'plato_id'),'^@',''));
    note_text:=btrim(item->>'note');
    n:=(item->>'points')::bigint;
    IF n NOT BETWEEN 1 AND 20 OR nullif(note_text,'') IS NULL OR length(note_text)>500
       THEN RAISE EXCEPTION 'Invalid award amount or note'; END IF;
    SELECT * INTO STRICT target FROM private.cm113_manual_target(normalized);
    IF EXISTS(SELECT 1 FROM jsonb_array_elements(out_items) j WHERE j->>'player_id'=target.player_id::text)
       THEN RAISE EXCEPTION 'Duplicate player within batch'; END IF;
    IF EXISTS(SELECT 1 FROM rewards.activity_events e WHERE e.player_id=target.player_id AND e.event_type='challenge_award'
       AND e.event_key='challenge:'||p_event_date::text||':'||lower(title_text))
       THEN RAISE EXCEPTION 'Challenge award already recorded'; END IF;
    total:=total+n;
    IF total>100 THEN RAISE EXCEPTION 'Batch exceeds candidate point cap'; END IF;
    out_items:=out_items||jsonb_build_array(jsonb_build_object('token',gen_random_uuid(),'plato_id',target.normalized_id,
       'display_name',target.display_name,'player_id',target.player_id,'link_id',target.link_id,'available',target.available,
       'points',n,'note',note_text));
  END LOOP;
  digest_text:=encode(sha256(convert_to(jsonb_build_object('id',p_batch,'event_date',p_event_date,'title',title_text,'items',out_items)::text,'UTF8')),'hex');
  INSERT INTO private.club_award_batch_drafts(id,event_date,title,input_items,items,digest,total_points)
    VALUES(p_batch,p_event_date,title_text,p_items,out_items,digest_text,total) RETURNING * INTO b;
  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
    VALUES(NULL,'club.award.batch.prepare','award_batch',b.id,'Maintenance prepared draft; no points posted',
      jsonb_build_object('digest',b.digest,'count',jsonb_array_length(out_items),'total_points',total));
  RETURN jsonb_build_object('id',b.id,'digest',b.digest,'status',b.status,'total_points',b.total_points,'expires_at',b.expires_at);
END $f$;
REVOKE ALL ON FUNCTION private.club_award_batch_prepare(uuid,date,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.club_award_batch_prepare(uuid,date,text,jsonb) TO postgres;
-- Owner-only presentation of exact immutable candidate. No access for ordinary members.
CREATE FUNCTION public.rewards_club_award_batch_list()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $f$
DECLARE actor uuid:=private.cm113_assert_owner(); result jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.created_at DESC),'[]'::jsonb) INTO result
  FROM (SELECT b.id,b.event_date,b.title,b.digest,b.total_points,b.created_at,b.expires_at,
      (SELECT jsonb_agg(j - ARRAY['token','player_id','link_id']) FROM jsonb_array_elements(b.items) j) AS items
    FROM private.club_award_batch_drafts b WHERE b.status='pending' AND b.expires_at>clock_timestamp()
    ORDER BY b.created_at DESC LIMIT 50) q;
  RETURN result;
END $f$;
CREATE FUNCTION public.rewards_club_award_batch_decide(p_batch uuid,p_digest text,p_approve boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $f$
DECLARE actor uuid:=private.cm113_assert_owner(); b private.club_award_batch_drafts%ROWTYPE; j jsonb; receipt record; points bigint:=0;
BEGIN
  IF p_approve IS NULL THEN RAISE EXCEPTION 'Decision required'; END IF;
  SELECT * INTO STRICT b FROM private.club_award_batch_drafts WHERE id=p_batch FOR UPDATE;
  IF b.digest IS DISTINCT FROM p_digest THEN RAISE EXCEPTION 'Preview mismatch'; END IF;
  IF b.status='applied' AND p_approve THEN RETURN jsonb_build_object('status','already_applied','points',b.total_points); END IF;
  IF b.status='rejected' AND NOT p_approve THEN RETURN jsonb_build_object('status','already_rejected','points',0); END IF;
  IF b.status<>'pending' OR b.expires_at<=clock_timestamp() THEN RAISE EXCEPTION 'Batch no longer available'; END IF;
  IF p_approve THEN
    FOR j IN SELECT value FROM jsonb_array_elements(b.items) ORDER BY value->>'player_id' LOOP
      SELECT * INTO STRICT receipt FROM public.rewards_cm113_manual_apply(
        (j->>'token')::uuid,j->>'plato_id','challenge_award',(j->>'points')::bigint,b.event_date,b.title,j->>'note',
        (j->>'player_id')::uuid,(j->>'link_id')::uuid,(j->>'available')::bigint);
      IF receipt.outcome IS DISTINCT FROM 'applied' OR receipt.applied IS DISTINCT FROM (j->>'points')::bigint THEN
        RAISE EXCEPTION 'Unexpected award outcome; batch rolled back'; END IF;
      points:=points+receipt.applied;
    END LOOP;
    IF points<>b.total_points THEN RAISE EXCEPTION 'Batch total mismatch'; END IF;
  END IF;
  UPDATE private.club_award_batch_drafts SET status=CASE WHEN p_approve THEN 'applied' ELSE 'rejected' END,
    decided_at=clock_timestamp(),decided_by=actor WHERE id=b.id;
  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
    VALUES(actor,CASE WHEN p_approve THEN 'club.award.batch.approve' ELSE 'club.award.batch.reject' END,
      'award_batch',b.id,'Authenticated owner batch decision',jsonb_build_object('digest',b.digest,'points',points));
  RETURN jsonb_build_object('status',CASE WHEN p_approve THEN 'applied' ELSE 'rejected' END,'points',points);
END $f$;
REVOKE ALL ON FUNCTION public.rewards_club_award_batch_list() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.rewards_club_award_batch_decide(uuid,text,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_club_award_batch_list() TO authenticated;
GRANT EXECUTE ON FUNCTION public.rewards_club_award_batch_decide(uuid,text,boolean) TO authenticated;
COMMIT;
