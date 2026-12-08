-- Production-specific additive candidate. Not yet applied.
-- Preserve the existing Receiver table, RLS state and service_role grants.
-- Only the isolated Rewards worker receives narrowly scoped Receiver SELECT access.
-- Existing Auth accounts are not modified; a minimal projection is backfilled below.
-- Initial operating mode is paused. Scheduler installation is a separate gated step.

BEGIN;

DO $h25_preflight$
DECLARE
  n integer;
BEGIN
  IF current_user <> 'postgres' THEN
    RAISE EXCEPTION 'Run this migration as postgres';
  END IF;
  IF to_regclass('public.plato_land_active_ids_reports') IS NULL THEN
    RAISE EXCEPTION 'Existing Receiver table is missing';
  END IF;
  SELECT count(*) INTO n
    FROM information_schema.columns
   WHERE table_schema='public' AND table_name='plato_land_active_ids_reports';
  IF n <> 8 THEN RAISE EXCEPTION 'Receiver column count mismatch'; END IF;
  IF EXISTS (
    SELECT 1
      FROM (VALUES
        ('id','uuid'),('archive_date','text'),('declared_count','integer'),
        ('plato_ids','ARRAY'),('source_bot_id','bigint'),('sender_telegram_id','bigint'),
        ('telegram_update_id','bigint'),('received_at','timestamp with time zone')
      ) AS expected(column_name,data_type)
     WHERE NOT EXISTS (
       SELECT 1 FROM information_schema.columns c
        WHERE c.table_schema='public' AND c.table_name='plato_land_active_ids_reports'
          AND c.column_name=expected.column_name AND c.data_type=expected.data_type
          AND c.is_nullable='NO'
     )
  ) THEN RAISE EXCEPTION 'Receiver column names/types differ from reviewed baseline'; END IF;
  IF NOT coalesce((SELECT relrowsecurity FROM pg_class
                    WHERE oid='public.plato_land_active_ids_reports'::regclass),false) THEN
    RAISE EXCEPTION 'Receiver RLS must remain enabled';
  END IF;
  IF NOT (has_table_privilege('service_role','public.plato_land_active_ids_reports','INSERT')
       AND has_table_privilege('service_role','public.plato_land_active_ids_reports','SELECT')) THEN
    RAISE EXCEPTION 'Receiver service_role grants differ from reviewed baseline';
  END IF;
  IF to_regnamespace('rewards') IS NOT NULL
     OR EXISTS (SELECT 1 FROM pg_roles WHERE left(rolname,8)='rewards_') THEN
    RAISE EXCEPTION 'Rewards objects or roles already exist; refuse partial/repeated install';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies
              WHERE schemaname='public' AND tablename='plato_land_active_ids_reports'
                AND policyname='rewards_worker_report_read') THEN
    RAISE EXCEPTION 'Rewards Receiver policy already exists';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.plato_land_active_ids_reports
                   WHERE source_bot_id IS NOT NULL AND sender_telegram_id IS NOT NULL) THEN
    RAISE EXCEPTION 'No verified existing Receiver source pair is available to seed Rewards trust';
  END IF;
  IF to_regnamespace('extensions') IS NULL
     OR NOT EXISTS (SELECT 1 FROM pg_available_extensions WHERE name='btree_gist') THEN
    RAISE EXCEPTION 'Required extensions schema or btree_gist is unavailable';
  END IF;
  SELECT count(*) INTO n
    FROM information_schema.columns
   WHERE table_schema='auth' AND table_name='users'
     AND column_name IN ('id','created_at','banned_until');
  IF n <> 3 THEN RAISE EXCEPTION 'Required minimal Auth projection fields are missing'; END IF;
END
$h25_preflight$;

CREATE ROLE rewards_auth_sync NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;
CREATE ROLE rewards_auth_reader NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;
CREATE ROLE rewards_report_worker NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;
GRANT rewards_auth_sync TO postgres;
GRANT rewards_auth_reader TO postgres;
GRANT rewards_report_worker TO postgres;



CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA extensions;

CREATE SCHEMA rewards;


CREATE TABLE rewards.auth_account_projection (id uuid PRIMARY KEY,created_at timestamptz NOT NULL,banned_until timestamptz);
ALTER TABLE rewards.auth_account_projection ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE rewards.auth_account_projection FROM PUBLIC,anon,authenticated,service_role;
GRANT USAGE ON SCHEMA rewards TO rewards_auth_sync,rewards_auth_reader;
GRANT SELECT ON rewards.auth_account_projection TO rewards_auth_reader;
GRANT INSERT,UPDATE,DELETE ON rewards.auth_account_projection TO rewards_auth_sync;
-- Required by ON CONFLICT update expressions and the trigger's key predicates.
GRANT SELECT (id,created_at,banned_until) ON rewards.auth_account_projection TO rewards_auth_sync;
CREATE POLICY auth_projection_reader ON rewards.auth_account_projection FOR SELECT TO rewards_auth_reader USING (true);
CREATE POLICY auth_projection_sync ON rewards.auth_account_projection FOR ALL TO rewards_auth_sync USING (true) WITH CHECK (true);
GRANT CREATE ON SCHEMA rewards TO rewards_auth_sync;
CREATE FUNCTION rewards.sync_auth_account_projection() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $sync$
BEGIN
 IF TG_OP='DELETE' THEN DELETE FROM rewards.auth_account_projection WHERE id=OLD.id; RETURN OLD; END IF;
 IF TG_OP='UPDATE' AND NEW.id IS DISTINCT FROM OLD.id THEN DELETE FROM rewards.auth_account_projection WHERE id=OLD.id; END IF;
 INSERT INTO rewards.auth_account_projection(id,created_at,banned_until) VALUES(NEW.id,NEW.created_at,NEW.banned_until)
 ON CONFLICT(id) DO UPDATE SET created_at=EXCLUDED.created_at,banned_until=EXCLUDED.banned_until;
 RETURN NEW;
END $sync$;
ALTER FUNCTION rewards.sync_auth_account_projection() OWNER TO rewards_auth_sync;
REVOKE ALL ON FUNCTION rewards.sync_auth_account_projection() FROM PUBLIC,anon,authenticated,service_role;
REVOKE CREATE ON SCHEMA rewards FROM rewards_auth_sync;
CREATE FUNCTION rewards.current_actor() RETURNS uuid LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $actor$
 SELECT COALESCE(NULLIF(current_setting('request.jwt.claim.sub',true),''),
   NULLIF(NULLIF(current_setting('request.jwt.claims',true),'')::jsonb->>'sub',''))::uuid
$actor$;
REVOKE ALL ON FUNCTION rewards.current_actor() FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION rewards.current_actor() TO authenticated,rewards_auth_reader;
CREATE TRIGGER rewards_auth_projection_sync AFTER INSERT OR UPDATE OF id,created_at,banned_until OR DELETE ON auth.users
FOR EACH ROW EXECUTE FUNCTION rewards.sync_auth_account_projection();

-- Populate minimal projection for existing production accounts; do not modify auth.users.
INSERT INTO rewards.auth_account_projection(id,created_at,banned_until)
SELECT id,created_at,banned_until FROM auth.users
ON CONFLICT(id) DO NOTHING;



REVOKE ALL ON SCHEMA rewards FROM PUBLIC, anon, authenticated;

CREATE TABLE rewards.players (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), created_at timestamptz NOT NULL DEFAULT now(), status text NOT NULL CHECK(status IN ('pending','active','suspended')));

CREATE TABLE rewards.identity_links (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), player_id uuid NOT NULL REFERENCES rewards.players, auth_user_id uuid NOT NULL, plato_id text NOT NULL, normalized_id text GENERATED ALWAYS AS (lower(btrim(plato_id))) STORED, valid_from timestamptz NOT NULL, valid_until timestamptz, verified_at timestamptz NOT NULL, CHECK(btrim(plato_id) <> ''), CHECK(valid_until IS NULL OR valid_until > valid_from));

CREATE UNIQUE INDEX identity_active_account ON rewards.identity_links(auth_user_id) WHERE valid_until IS NULL;

CREATE UNIQUE INDEX identity_active_plato ON rewards.identity_links(normalized_id) WHERE valid_until IS NULL;

CREATE UNIQUE INDEX identity_active_player ON rewards.identity_links(player_id) WHERE valid_until IS NULL;

-- Historical exclusion constraints below; auth deletion policy remains open.
CREATE TABLE rewards.identity_verifications (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), player_id uuid NOT NULL REFERENCES rewards.players, requested_id text NOT NULL, code_digest text NOT NULL, expires_at timestamptz NOT NULL, consumed_at timestamptz, status text NOT NULL CHECK(status IN ('pending','approved','rejected','expired')), reviewer_id uuid, attempts integer NOT NULL DEFAULT 0 CHECK(attempts >= 0));

CREATE TABLE rewards.activity_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), player_id uuid NOT NULL REFERENCES rewards.players, event_type text NOT NULL, event_key text NOT NULL, occurred_at timestamptz, activity_date date, source_ref text NOT NULL, status text NOT NULL CHECK(status IN ('pending','eligible','rejected','review')), UNIQUE(player_id,event_type,event_key));

CREATE UNIQUE INDEX daily_activity_once ON rewards.activity_events(player_id,activity_date) WHERE event_type='daily_activity';

ALTER TABLE rewards.activity_events ADD CHECK(event_type <> 'daily_activity' OR activity_date IS NOT NULL);

CREATE TABLE rewards.scoring_rules (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), rule_key text NOT NULL UNIQUE, enabled boolean NOT NULL DEFAULT false);

CREATE TABLE rewards.scoring_rule_versions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), rule_id uuid NOT NULL REFERENCES rewards.scoring_rules, version integer NOT NULL CHECK(version>0), points bigint NOT NULL CHECK(points>=0), frequency text NOT NULL CHECK(frequency IN ('once','daily','weekly','monthly','event')), cap bigint CHECK(cap>=0), conditions jsonb NOT NULL DEFAULT '{}', effective_from timestamptz NOT NULL, effective_until timestamptz, UNIQUE(rule_id,version), CHECK(effective_until IS NULL OR effective_until>effective_from));

-- Rule interval exclusion below; immutable version API pending.
CREATE TABLE rewards.wallets (player_id uuid PRIMARY KEY REFERENCES rewards.players, lifetime_earned bigint NOT NULL DEFAULT 0 CHECK(lifetime_earned>=0), available bigint NOT NULL DEFAULT 0 CHECK(available>=0), reserved bigint NOT NULL DEFAULT 0 CHECK(reserved>=0), spent bigint NOT NULL DEFAULT 0 CHECK(spent>=0), updated_at timestamptz NOT NULL DEFAULT now(), CHECK(lifetime_earned=available+reserved+spent));

CREATE TABLE rewards.point_transactions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), player_id uuid NOT NULL REFERENCES rewards.players, event_id uuid REFERENCES rewards.activity_events, rule_version_id uuid REFERENCES rewards.scoring_rule_versions, operation_key text NOT NULL UNIQUE, delta_earned bigint NOT NULL, delta_available bigint NOT NULL, delta_reserved bigint NOT NULL, delta_spent bigint NOT NULL, reason text NOT NULL CHECK(btrim(reason)<>''), actor_id uuid, created_at timestamptz NOT NULL DEFAULT now(), CHECK(delta_earned=delta_available+delta_reserved+delta_spent));

CREATE TABLE rewards.membership_tiers (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text NOT NULL, threshold bigint NOT NULL CHECK(threshold>=0), enabled boolean NOT NULL DEFAULT false);

CREATE TABLE rewards.reward_catalog (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text NOT NULL, description text, image_ref text, points_required bigint NOT NULL CHECK(points_required>0), stock_total integer NOT NULL CHECK(stock_total>=0), per_player_limit integer CHECK(per_player_limit>0), starts_at timestamptz, ends_at timestamptz, enabled boolean NOT NULL DEFAULT false, delivery_method text NOT NULL, unit_cost numeric CHECK(unit_cost>=0), currency text, CHECK(ends_at IS NULL OR starts_at IS NULL OR ends_at>starts_at), CHECK((unit_cost IS NULL)=(currency IS NULL)));

CREATE TABLE rewards.reward_budgets (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), period_start date NOT NULL, period_end date NOT NULL, currency text NOT NULL, limit_amount numeric NOT NULL CHECK(limit_amount>=0), CHECK(period_end>period_start), UNIQUE(period_start,period_end,currency));

CREATE TABLE rewards.reward_requests (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), player_id uuid NOT NULL REFERENCES rewards.players, reward_id uuid NOT NULL REFERENCES rewards.reward_catalog, status text NOT NULL CHECK(status IN ('pending','approved','delivered','rejected','cancelled')), points_snapshot bigint NOT NULL CHECK(points_snapshot>0), cost_snapshot numeric CHECK(cost_snapshot>=0), budget_id uuid REFERENCES rewards.reward_budgets, request_key text NOT NULL UNIQUE, created_at timestamptz NOT NULL DEFAULT now(), delivered_at timestamptz, CHECK((status='delivered')=(delivered_at IS NOT NULL)));

CREATE TABLE rewards.manager_permissions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), auth_user_id uuid NOT NULL, permission_key text NOT NULL, granted_by uuid NOT NULL, granted_at timestamptz NOT NULL DEFAULT now(), revoked_at timestamptz, CHECK(revoked_at IS NULL OR revoked_at>=granted_at));

CREATE UNIQUE INDEX manager_active_permission ON rewards.manager_permissions(auth_user_id,permission_key) WHERE revoked_at IS NULL;

CREATE TABLE rewards.system_settings (id integer PRIMARY KEY CHECK(id=1), mode text NOT NULL CHECK(mode IN ('test','active','paused')), updated_at timestamptz NOT NULL DEFAULT now());

INSERT INTO rewards.system_settings(id,mode) VALUES(1,'paused');

-- Shared active-mode gate for retries and the scheduled dispatcher.
-- SECURITY DEFINER reads the private setting under a fixed search_path and serializes
-- with the existing set_rewards_mode writer so a pause cannot race with an award.
CREATE FUNCTION rewards.report_mode_is_active() RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $mode$
DECLARE active boolean;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('rewards.system.mode',0));
  SELECT (mode='active') INTO active FROM rewards.system_settings WHERE id=1;
  RETURN coalesce(active,false);
END;
$mode$;
REVOKE ALL ON FUNCTION rewards.report_mode_is_active() FROM PUBLIC,anon,authenticated,service_role;


CREATE TABLE rewards.audit_logs (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), actor_id uuid, action text NOT NULL, entity_type text NOT NULL, entity_id uuid, reason text NOT NULL, created_at timestamptz NOT NULL DEFAULT now(), details jsonb NOT NULL DEFAULT '{}');

DO $$ DECLARE t text; BEGIN FOR t IN SELECT tablename FROM pg_tables WHERE schemaname='rewards' LOOP EXECUTE format('ALTER TABLE rewards.%I ENABLE ROW LEVEL SECURITY',t); END LOOP; END $$;

REVOKE ALL ON ALL TABLES IN SCHEMA rewards FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON SCHEMA rewards FROM service_role;

-- Additional offline integrity constraints (not execution-tested).
ALTER TABLE rewards.activity_events ADD UNIQUE (id, player_id);

ALTER TABLE rewards.point_transactions ADD FOREIGN KEY (event_id, player_id) REFERENCES rewards.activity_events(id, player_id);

ALTER TABLE rewards.scoring_rule_versions ADD CHECK (jsonb_typeof(conditions) = 'object');

ALTER TABLE rewards.audit_logs ADD CHECK (btrim(reason) <> '');

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA rewards FROM PUBLIC, anon, authenticated, service_role;

-- No access policies or operational RPCs yet: deny by default.
-- Pending: atomic ledger/wallet updates, append-only enforcement, reward state transitions,
-- budget/stock locking, historical overlap constraints, account eligibility, retention,
-- report correction, server grants, exposure audit, security and concurrency tests.
-- No external table changes, no existing user data copied.
-- v0.3: internal ledger primitive only; no external API or grants.
CREATE FUNCTION rewards.reject_history_change() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN RAISE EXCEPTION 'History is append-only'; END; $$;

CREATE TRIGGER immutable_points BEFORE UPDATE OR DELETE OR TRUNCATE ON rewards.point_transactions
FOR EACH STATEMENT EXECUTE FUNCTION rewards.reject_history_change();

CREATE TRIGGER immutable_audit BEFORE UPDATE OR DELETE OR TRUNCATE ON rewards.audit_logs
FOR EACH STATEMENT EXECUTE FUNCTION rewards.reject_history_change();

CREATE FUNCTION rewards.post_delta(p_player uuid, p_key text, p_earned bigint,
 p_available bigint, p_reserved bigint, p_spent bigint, p_reason text,
 p_actor uuid, p_event uuid, p_version uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE old_row rewards.point_transactions%ROWTYPE; result_id uuid;
BEGIN
 IF p_key IS NULL OR btrim(p_key) = '' THEN RAISE EXCEPTION 'Operation key required'; END IF;
 PERFORM 1 FROM rewards.wallets WHERE player_id=p_player FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Wallet not found'; END IF;
 SELECT * INTO old_row FROM rewards.point_transactions WHERE operation_key=p_key;
 IF FOUND THEN
  IF ROW(old_row.player_id,old_row.delta_earned,old_row.delta_available,old_row.delta_reserved,old_row.delta_spent,old_row.reason,old_row.actor_id,old_row.event_id,old_row.rule_version_id)
   IS DISTINCT FROM ROW(p_player,p_earned,p_available,p_reserved,p_spent,p_reason,p_actor,p_event,p_version) THEN
   RAISE EXCEPTION 'Operation key conflict';
  END IF;
  RETURN old_row.id;
 END IF;
 INSERT INTO rewards.point_transactions(player_id,operation_key,delta_earned,delta_available,delta_reserved,delta_spent,reason,actor_id,event_id,rule_version_id)
 VALUES(p_player,p_key,p_earned,p_available,p_reserved,p_spent,p_reason,p_actor,p_event,p_version) RETURNING id INTO result_id;
 UPDATE rewards.wallets SET lifetime_earned=lifetime_earned+p_earned, available=available+p_available,
 reserved=reserved+p_reserved, spent=spent+p_spent, updated_at=now() WHERE player_id=p_player;
 RETURN result_id;
END; $$;

-- Internal primitive is NOT a complete scoring or redemption endpoint.
-- Caller must validate identity, mode, rule eligibility, request transition, stock and budget.
-- No callable role granted. No SECURITY DEFINER.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA rewards FROM PUBLIC, anon, authenticated, service_role;

ALTER DEFAULT PRIVILEGES IN SCHEMA rewards REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

-- v0.8: provisional permission keys; no grants or owner bypass approved.
CREATE FUNCTION rewards.require_manager_permission(p_actor uuid,p_permission text)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF p_actor IS NULL OR rewards.current_actor() IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'Actor mismatch'; END IF;
 PERFORM 1 FROM rewards.auth_account_projection WHERE id=p_actor;
 IF NOT FOUND THEN RAISE EXCEPTION 'Account missing'; END IF;
 PERFORM 1 FROM rewards.manager_permissions WHERE auth_user_id=p_actor AND permission_key=p_permission AND revoked_at IS NULL AND granted_at<=clock_timestamp() FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Permission denied'; END IF;
END; $$;

-- v0.4: internal reservation prototype. Explicit budget period supplied by trusted caller;
-- calendar/timezone, cross-period accounting and authorization remain unapproved.
CREATE FUNCTION rewards.reserve_reward(p_player uuid,p_reward uuid,p_budget uuid,p_key text,p_actor uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE r rewards.reward_catalog%ROWTYPE; b rewards.reward_budgets%ROWTYPE; q rewards.reward_requests%ROWTYPE; used numeric; n bigint; rid uuid;
BEGIN
 IF p_key IS NULL OR btrim(p_key)='' OR p_actor IS NULL OR rewards.current_actor() IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'Missing operation identity'; END IF;
 PERFORM 1 FROM rewards.identity_links l JOIN rewards.auth_account_projection u ON u.id=l.auth_user_id AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp()) WHERE l.player_id=p_player AND l.auth_user_id=p_actor AND l.valid_until IS NULL AND l.valid_from<=now() AND l.verified_at<=now() FOR SHARE OF l;
 IF NOT FOUND THEN RAISE EXCEPTION 'Account ownership required'; END IF;
 PERFORM 1 FROM rewards.system_settings WHERE id=1 AND mode='active' FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Club not active'; END IF;
 PERFORM 1 FROM rewards.players WHERE id=p_player AND status='active' FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Member not active'; END IF;
 PERFORM 1 FROM rewards.identity_links WHERE player_id=p_player AND valid_until IS NULL AND valid_from<=now() AND verified_at<=now() FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Identity not verified'; END IF;
 PERFORM 1 FROM rewards.wallets WHERE player_id=p_player FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Wallet missing'; END IF;
 SELECT * INTO q FROM rewards.reward_requests WHERE request_key=p_key;
 IF FOUND THEN
  IF ROW(q.player_id,q.reward_id,q.budget_id) IS DISTINCT FROM ROW(p_player,p_reward,p_budget) THEN RAISE EXCEPTION 'Request key conflict'; END IF;
  RETURN q.id;
 END IF;
 SELECT * INTO r FROM rewards.reward_catalog WHERE id=p_reward FOR UPDATE;
 IF NOT FOUND OR NOT r.enabled OR (r.starts_at IS NOT NULL AND now()<r.starts_at) OR (r.ends_at IS NOT NULL AND now()>=r.ends_at) THEN RAISE EXCEPTION 'Reward unavailable'; END IF;
 SELECT count(*) INTO n FROM rewards.reward_requests WHERE reward_id=p_reward AND status IN ('pending','approved','delivered');
 IF n>=r.stock_total THEN RAISE EXCEPTION 'Out of stock'; END IF;
 SELECT count(*) INTO n FROM rewards.reward_requests WHERE reward_id=p_reward AND player_id=p_player AND status IN ('pending','approved','delivered');
 IF r.per_player_limit IS NOT NULL AND n>=r.per_player_limit THEN RAISE EXCEPTION 'Player limit'; END IF;
 -- Fail closed until a priced reward and explicit budget are supplied.
 SELECT * INTO b FROM rewards.reward_budgets WHERE id=p_budget FOR UPDATE;
 IF NOT FOUND OR r.unit_cost IS NULL OR b.currency IS DISTINCT FROM r.currency THEN RAISE EXCEPTION 'Budget configuration missing'; END IF;
 -- v0.9: do not accept arbitrary historical/future budget periods.
 RAISE EXCEPTION 'Budget calendar policy not implemented; reservation disabled';
 SELECT coalesce(sum(cost_snapshot),0) INTO used FROM rewards.reward_requests WHERE budget_id=p_budget AND status IN ('pending','approved','delivered');
 IF used+r.unit_cost>b.limit_amount THEN RAISE EXCEPTION 'Budget exceeded'; END IF;
 INSERT INTO rewards.reward_requests(player_id,reward_id,status,points_snapshot,cost_snapshot,budget_id,request_key)
 VALUES(p_player,p_reward,'pending',r.points_required,r.unit_cost,p_budget,p_key) RETURNING id INTO rid;
 PERFORM rewards.post_delta(p_player,'reward:reserve:'||rid,0,-r.points_required,r.points_required,0,'Reward reservation',p_actor,NULL,NULL);
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(p_actor,'reserve','reward_request',rid,'Reward reservation');
 RETURN rid;
END; $$;

CREATE FUNCTION rewards.transition_reward(p_request uuid,p_target text,p_actor uuid,p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE q rewards.reward_requests%ROWTYPE;
BEGIN
 IF p_actor IS NULL OR p_reason IS NULL OR btrim(p_reason)='' OR p_target IS NULL THEN RAISE EXCEPTION 'Actor, target and reason required'; END IF;
 PERFORM rewards.require_manager_permission(p_actor,CASE WHEN p_target='delivered' THEN 'requests.deliver' ELSE 'requests.review' END);
 SELECT * INTO q FROM rewards.reward_requests WHERE id=p_request;
 IF NOT FOUND THEN RAISE EXCEPTION 'Request missing'; END IF;
 PERFORM 1 FROM rewards.wallets WHERE player_id=q.player_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Wallet missing'; END IF;
 PERFORM 1 FROM rewards.reward_catalog WHERE id=q.reward_id FOR UPDATE;
 PERFORM 1 FROM rewards.reward_budgets WHERE id=q.budget_id FOR UPDATE;
 SELECT * INTO q FROM rewards.reward_requests WHERE id=p_request FOR UPDATE;
 IF q.status=p_target THEN RETURN; END IF;
 IF NOT ((q.status='pending' AND p_target IN ('approved','rejected','cancelled')) OR (q.status='approved' AND p_target IN ('delivered','rejected','cancelled'))) THEN RAISE EXCEPTION 'Invalid transition'; END IF;
 IF p_target='delivered' THEN
  PERFORM rewards.post_delta(q.player_id,'reward:deliver:'||q.id,0,0,-q.points_snapshot,q.points_snapshot,p_reason,p_actor,NULL,NULL);
 ELSIF p_target IN ('rejected','cancelled') THEN
  PERFORM rewards.post_delta(q.player_id,'reward:release:'||q.id,0,q.points_snapshot,-q.points_snapshot,0,p_reason,p_actor,NULL,NULL);
 END IF;
 UPDATE rewards.reward_requests SET status=p_target,delivered_at=CASE WHEN p_target='delivered' THEN now() ELSE NULL END WHERE id=q.id;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(p_actor,p_target,'reward_request',q.id,p_reason,jsonb_build_object('previous_status',q.status));
END; $$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA rewards FROM PUBLIC, anon, authenticated, service_role;

-- v0.5: restricted scoring prototype for timestamped events only.
-- Date-only Telegram reports, calendar frequencies, caps and custom conditions
-- deliberately fail closed until their policies are specified.
CREATE FUNCTION rewards.score_event(p_event uuid,p_rule uuid)
RETURNS TABLE(outcome text, calculated_points bigint)
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE e rewards.activity_events%ROWTYPE; v rewards.scoring_rule_versions%ROWTYPE;
 m text; n bigint; k text; account_count bigint;
BEGIN
 SELECT mode INTO m FROM rewards.system_settings WHERE id=1 FOR SHARE;
 IF m IS NULL OR m='paused' THEN RETURN QUERY SELECT 'paused'::text,0::bigint; RETURN; END IF;
 SELECT * INTO e FROM rewards.activity_events WHERE id=p_event FOR SHARE;
 IF NOT FOUND OR e.status<>'eligible' OR e.occurred_at IS NULL OR e.occurred_at>now() OR e.event_type='daily_activity' THEN RAISE EXCEPTION 'Event requires eligibility review'; END IF;
 PERFORM 1 FROM rewards.players WHERE id=e.player_id AND status='active' FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Member inactive'; END IF;
 SELECT count(*) INTO account_count FROM rewards.identity_links l JOIN rewards.auth_account_projection u ON u.id=l.auth_user_id AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp())
 WHERE l.player_id=e.player_id AND l.valid_from<=e.occurred_at AND (l.valid_until IS NULL OR l.valid_until>e.occurred_at)
 AND l.verified_at<=e.occurred_at AND u.created_at<=e.occurred_at;
 IF account_count<>1 THEN RAISE EXCEPTION 'Account eligibility unresolved'; END IF;
 PERFORM 1 FROM rewards.wallets WHERE player_id=e.player_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Wallet missing'; END IF;
 -- Only explicit event-type rule keys supported in this prototype.
 PERFORM 1 FROM rewards.scoring_rules WHERE id=p_rule AND enabled AND rule_key=e.event_type FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Rule not applicable'; END IF;
 k:='score:'||e.id||':'||p_rule;
 IF EXISTS(SELECT 1 FROM rewards.point_transactions WHERE operation_key=k) THEN RETURN QUERY SELECT 'already_awarded'::text,0::bigint; RETURN; END IF;
 SELECT count(*) INTO n FROM rewards.scoring_rule_versions WHERE rule_id=p_rule AND effective_from<=e.occurred_at AND (effective_until IS NULL OR effective_until>e.occurred_at);
 IF n<>1 THEN RAISE EXCEPTION 'Rule version missing or ambiguous'; END IF;
 SELECT * INTO v FROM rewards.scoring_rule_versions WHERE rule_id=p_rule AND effective_from<=e.occurred_at AND (effective_until IS NULL OR effective_until>e.occurred_at) FOR SHARE;
 IF v.frequency NOT IN ('once','event') OR v.cap IS NOT NULL OR v.conditions<>'{}'::jsonb THEN RAISE EXCEPTION 'Rule policy not implemented'; END IF;
 IF v.frequency='once' AND EXISTS(SELECT 1 FROM rewards.point_transactions t JOIN rewards.scoring_rule_versions rv ON rv.id=t.rule_version_id WHERE t.player_id=e.player_id AND rv.rule_id=p_rule AND t.delta_earned>0) THEN RETURN QUERY SELECT 'already_awarded'::text,0::bigint; RETURN; END IF;
 IF m='test' THEN RETURN QUERY SELECT 'simulation'::text,v.points; RETURN; END IF;
 -- No active award until launch/pause history and trusted event ingestion are implemented.
 RAISE EXCEPTION 'Live scoring not authorized in this draft';
END; $$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA rewards FROM PUBLIC, anon, authenticated, service_role;

-- v0.6: read-only daily report matching preview. No events or awards written.
-- Date conversion and ownership interval policy are not yet approved.
-- Current identity match is not historical eligibility. No inferred Gregorian date,
-- no event creation, no wallet changes, no automatic trigger or scheduled job.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA rewards FROM PUBLIC, anon, authenticated, service_role;

-- v0.7: private identity approval primitive. Trusted server must generate and
-- verify a keyed digest, authenticate reviewer, enforce attempt limits and
-- confirm the actual Plato sender. No public API or grants.
ALTER TABLE rewards.identity_verifications ADD COLUMN auth_user_id uuid NOT NULL;

ALTER TABLE rewards.identity_verifications ADD COLUMN created_at timestamptz NOT NULL DEFAULT now();

ALTER TABLE rewards.identity_verifications ADD CHECK (expires_at > created_at);

ALTER TABLE rewards.identity_verifications ADD CHECK (btrim(requested_id) <> '' AND btrim(code_digest) <> '');

CREATE UNIQUE INDEX identity_pending_challenge ON rewards.identity_verifications(player_id) WHERE status='pending';

CREATE FUNCTION rewards.approve_identity(p_challenge uuid,p_reviewer uuid,p_digest text,p_observed_id text)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE c rewards.identity_verifications%ROWTYPE; old_link rewards.identity_links%ROWTYPE; new_id uuid; stamp timestamptz;
BEGIN
 IF p_reviewer IS NULL OR p_digest IS NULL OR p_observed_id IS NULL THEN RAISE EXCEPTION 'Missing verification evidence'; END IF;
 PERFORM rewards.require_manager_permission(p_reviewer,'identity.verify');
 -- Serialize identity changes, including first links where no row exists yet.
 LOCK TABLE rewards.identity_links IN SHARE ROW EXCLUSIVE MODE;
 SELECT * INTO c FROM rewards.identity_verifications WHERE id=p_challenge FOR UPDATE;
 stamp:=clock_timestamp();
 IF NOT FOUND OR c.status<>'pending' OR c.consumed_at IS NOT NULL OR c.expires_at<=stamp OR c.code_digest<>p_digest OR lower(btrim(c.requested_id))<>lower(btrim(p_observed_id)) THEN RAISE EXCEPTION 'Invalid challenge'; END IF;
 PERFORM 1 FROM rewards.auth_account_projection WHERE id=c.auth_user_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Account missing'; END IF;
 PERFORM 1 FROM rewards.players WHERE id=c.player_id AND status IN ('pending','active') FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Member unavailable'; END IF;
 SELECT * INTO old_link FROM rewards.identity_links WHERE player_id=c.player_id AND valid_until IS NULL FOR UPDATE;
 IF FOUND AND old_link.auth_user_id<>c.auth_user_id THEN RAISE EXCEPTION 'Account transfer requires review'; END IF;
 IF EXISTS(SELECT 1 FROM rewards.identity_links WHERE player_id<>c.player_id AND (auth_user_id=c.auth_user_id OR normalized_id=lower(btrim(c.requested_id)))) THEN RAISE EXCEPTION 'Identity conflict requires review'; END IF;
 IF old_link.id IS NOT NULL THEN
  IF old_link.valid_from>=stamp THEN RAISE EXCEPTION 'Invalid identity interval'; END IF;
  UPDATE rewards.identity_links SET valid_until=stamp WHERE id=old_link.id;
 END IF;
 INSERT INTO rewards.identity_links(player_id,auth_user_id,plato_id,valid_from,verified_at) VALUES(c.player_id,c.auth_user_id,btrim(c.requested_id),stamp,stamp) RETURNING id INTO new_id;
 UPDATE rewards.identity_verifications SET status='approved',consumed_at=stamp,reviewer_id=p_reviewer WHERE id=c.id;
 INSERT INTO rewards.wallets(player_id) VALUES(c.player_id) ON CONFLICT(player_id) DO NOTHING;
 UPDATE rewards.players SET status='active' WHERE id=c.player_id AND status='pending';
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(p_reviewer,'approve_identity','identity_link',new_id,'Manager verified Plato sender');
 RETURN new_id;
END; $$;

-- Pending: challenge issuance, keyed digest generation, rate limiting, reviewer
-- authorization, historical interval constraints, account deletion and recovery.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA rewards FROM PUBLIC, anon, authenticated, service_role;

-- No user cancellation endpoint, owner bypass, grant management or server JWT
-- propagation implemented. These guards are draft only; rewards.current_actor() must come
-- from a trusted verified session. Internal primitives remain inaccessible.
REVOKE ALL ON SCHEMA rewards FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON ALL TABLES IN SCHEMA rewards FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA rewards FROM PUBLIC, anon, authenticated, service_role;

ALTER TABLE rewards.reward_requests ADD CONSTRAINT reward_budget_snapshot_pair CHECK ((budget_id IS NULL) = (cost_snapshot IS NULL));

-- Budget timezone and rollover remain undecided. Fail closed for new reservations
-- until a trusted calendar policy is approved and implemented.
CREATE TABLE rewards.persian_calendar(archive_date text PRIMARY KEY, gregorian_date date NOT NULL UNIQUE);

ALTER TABLE rewards.persian_calendar ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON rewards.persian_calendar FROM PUBLIC,anon,authenticated,service_role;

INSERT INTO rewards.persian_calendar VALUES ('1403-10-12','2025-01-01'),('1403-10-13','2025-01-02'),('1403-10-14','2025-01-03'),('1403-10-15','2025-01-04'),('1403-10-16','2025-01-05'),('1403-10-17','2025-01-06'),('1403-10-18','2025-01-07'),('1403-10-19','2025-01-08'),('1403-10-20','2025-01-09'),('1403-10-21','2025-01-10'),('1403-10-22','2025-01-11'),('1403-10-23','2025-01-12'),('1403-10-24','2025-01-13'),('1403-10-25','2025-01-14'),('1403-10-26','2025-01-15'),('1403-10-27','2025-01-16'),('1403-10-28','2025-01-17'),('1403-10-29','2025-01-18'),('1403-10-30','2025-01-19'),('1403-11-01','2025-01-20'),('1403-11-02','2025-01-21'),('1403-11-03','2025-01-22'),('1403-11-04','2025-01-23'),('1403-11-05','2025-01-24'),('1403-11-06','2025-01-25'),('1403-11-07','2025-01-26'),('1403-11-08','2025-01-27'),('1403-11-09','2025-01-28'),('1403-11-10','2025-01-29'),('1403-11-11','2025-01-30'),('1403-11-12','2025-01-31'),('1403-11-13','2025-02-01'),('1403-11-14','2025-02-02'),('1403-11-15','2025-02-03'),('1403-11-16','2025-02-04'),('1403-11-17','2025-02-05'),('1403-11-18','2025-02-06'),('1403-11-19','2025-02-07'),('1403-11-20','2025-02-08'),('1403-11-21','2025-02-09'),('1403-11-22','2025-02-10'),('1403-11-23','2025-02-11'),('1403-11-24','2025-02-12'),('1403-11-25','2025-02-13'),('1403-11-26','2025-02-14'),('1403-11-27','2025-02-15'),('1403-11-28','2025-02-16'),('1403-11-29','2025-02-17'),('1403-11-30','2025-02-18'),('1403-12-01','2025-02-19'),('1403-12-02','2025-02-20'),('1403-12-03','2025-02-21'),('1403-12-04','2025-02-22'),('1403-12-05','2025-02-23'),('1403-12-06','2025-02-24'),('1403-12-07','2025-02-25'),('1403-12-08','2025-02-26'),('1403-12-09','2025-02-27'),('1403-12-10','2025-02-28'),('1403-12-11','2025-03-01'),('1403-12-12','2025-03-02'),('1403-12-13','2025-03-03'),('1403-12-14','2025-03-04'),('1403-12-15','2025-03-05'),('1403-12-16','2025-03-06'),('1403-12-17','2025-03-07'),('1403-12-18','2025-03-08'),('1403-12-19','2025-03-09'),('1403-12-20','2025-03-10'),('1403-12-21','2025-03-11'),('1403-12-22','2025-03-12'),('1403-12-23','2025-03-13'),('1403-12-24','2025-03-14'),('1403-12-25','2025-03-15'),('1403-12-26','2025-03-16'),('1403-12-27','2025-03-17'),('1403-12-28','2025-03-18'),('1403-12-29','2025-03-19'),('1403-12-30','2025-03-20'),('1404-01-01','2025-03-21'),('1404-01-02','2025-03-22'),('1404-01-03','2025-03-23'),('1404-01-04','2025-03-24'),('1404-01-05','2025-03-25'),('1404-01-06','2025-03-26'),('1404-01-07','2025-03-27'),('1404-01-08','2025-03-28'),('1404-01-09','2025-03-29'),('1404-01-10','2025-03-30'),('1404-01-11','2025-03-31'),('1404-01-12','2025-04-01'),('1404-01-13','2025-04-02'),('1404-01-14','2025-04-03'),('1404-01-15','2025-04-04'),('1404-01-16','2025-04-05'),('1404-01-17','2025-04-06'),('1404-01-18','2025-04-07'),('1404-01-19','2025-04-08'),('1404-01-20','2025-04-09'),('1404-01-21','2025-04-10'),('1404-01-22','2025-04-11'),('1404-01-23','2025-04-12'),('1404-01-24','2025-04-13'),('1404-01-25','2025-04-14'),('1404-01-26','2025-04-15'),('1404-01-27','2025-04-16'),('1404-01-28','2025-04-17'),('1404-01-29','2025-04-18'),('1404-01-30','2025-04-19'),('1404-01-31','2025-04-20'),('1404-02-01','2025-04-21'),('1404-02-02','2025-04-22'),('1404-02-03','2025-04-23'),('1404-02-04','2025-04-24'),('1404-02-05','2025-04-25'),('1404-02-06','2025-04-26'),('1404-02-07','2025-04-27'),('1404-02-08','2025-04-28'),('1404-02-09','2025-04-29'),('1404-02-10','2025-04-30'),('1404-02-11','2025-05-01'),('1404-02-12','2025-05-02'),('1404-02-13','2025-05-03'),('1404-02-14','2025-05-04'),('1404-02-15','2025-05-05'),('1404-02-16','2025-05-06'),('1404-02-17','2025-05-07'),('1404-02-18','2025-05-08'),('1404-02-19','2025-05-09'),('1404-02-20','2025-05-10'),('1404-02-21','2025-05-11'),('1404-02-22','2025-05-12'),('1404-02-23','2025-05-13'),('1404-02-24','2025-05-14'),('1404-02-25','2025-05-15'),('1404-02-26','2025-05-16'),('1404-02-27','2025-05-17'),('1404-02-28','2025-05-18'),('1404-02-29','2025-05-19'),('1404-02-30','2025-05-20'),('1404-02-31','2025-05-21'),('1404-03-01','2025-05-22'),('1404-03-02','2025-05-23'),('1404-03-03','2025-05-24'),('1404-03-04','2025-05-25'),('1404-03-05','2025-05-26'),('1404-03-06','2025-05-27'),('1404-03-07','2025-05-28'),('1404-03-08','2025-05-29'),('1404-03-09','2025-05-30'),('1404-03-10','2025-05-31'),('1404-03-11','2025-06-01'),('1404-03-12','2025-06-02'),('1404-03-13','2025-06-03'),('1404-03-14','2025-06-04'),('1404-03-15','2025-06-05'),('1404-03-16','2025-06-06'),('1404-03-17','2025-06-07'),('1404-03-18','2025-06-08'),('1404-03-19','2025-06-09'),('1404-03-20','2025-06-10'),('1404-03-21','2025-06-11'),('1404-03-22','2025-06-12'),('1404-03-23','2025-06-13'),('1404-03-24','2025-06-14'),('1404-03-25','2025-06-15'),('1404-03-26','2025-06-16'),('1404-03-27','2025-06-17'),('1404-03-28','2025-06-18'),('1404-03-29','2025-06-19'),('1404-03-30','2025-06-20'),('1404-03-31','2025-06-21'),('1404-04-01','2025-06-22'),('1404-04-02','2025-06-23'),('1404-04-03','2025-06-24'),('1404-04-04','2025-06-25'),('1404-04-05','2025-06-26'),('1404-04-06','2025-06-27'),('1404-04-07','2025-06-28'),('1404-04-08','2025-06-29'),('1404-04-09','2025-06-30'),('1404-04-10','2025-07-01'),('1404-04-11','2025-07-02'),('1404-04-12','2025-07-03'),('1404-04-13','2025-07-04'),('1404-04-14','2025-07-05'),('1404-04-15','2025-07-06'),('1404-04-16','2025-07-07'),('1404-04-17','2025-07-08'),('1404-04-18','2025-07-09'),('1404-04-19','2025-07-10'),('1404-04-20','2025-07-11'),('1404-04-21','2025-07-12'),('1404-04-22','2025-07-13'),('1404-04-23','2025-07-14'),('1404-04-24','2025-07-15'),('1404-04-25','2025-07-16'),('1404-04-26','2025-07-17'),('1404-04-27','2025-07-18'),('1404-04-28','2025-07-19'),('1404-04-29','2025-07-20'),('1404-04-30','2025-07-21'),('1404-04-31','2025-07-22'),('1404-05-01','2025-07-23'),('1404-05-02','2025-07-24'),('1404-05-03','2025-07-25'),('1404-05-04','2025-07-26'),('1404-05-05','2025-07-27'),('1404-05-06','2025-07-28'),('1404-05-07','2025-07-29'),('1404-05-08','2025-07-30'),('1404-05-09','2025-07-31'),('1404-05-10','2025-08-01'),('1404-05-11','2025-08-02'),('1404-05-12','2025-08-03'),('1404-05-13','2025-08-04'),('1404-05-14','2025-08-05'),('1404-05-15','2025-08-06'),('1404-05-16','2025-08-07'),('1404-05-17','2025-08-08'),('1404-05-18','2025-08-09'),('1404-05-19','2025-08-10'),('1404-05-20','2025-08-11'),('1404-05-21','2025-08-12'),('1404-05-22','2025-08-13'),('1404-05-23','2025-08-14'),('1404-05-24','2025-08-15'),('1404-05-25','2025-08-16'),('1404-05-26','2025-08-17'),('1404-05-27','2025-08-18'),('1404-05-28','2025-08-19'),('1404-05-29','2025-08-20'),('1404-05-30','2025-08-21'),('1404-05-31','2025-08-22'),('1404-06-01','2025-08-23'),('1404-06-02','2025-08-24'),('1404-06-03','2025-08-25'),('1404-06-04','2025-08-26'),('1404-06-05','2025-08-27'),('1404-06-06','2025-08-28'),('1404-06-07','2025-08-29'),('1404-06-08','2025-08-30'),('1404-06-09','2025-08-31'),('1404-06-10','2025-09-01'),('1404-06-11','2025-09-02'),('1404-06-12','2025-09-03'),('1404-06-13','2025-09-04'),('1404-06-14','2025-09-05'),('1404-06-15','2025-09-06'),('1404-06-16','2025-09-07'),('1404-06-17','2025-09-08'),('1404-06-18','2025-09-09'),('1404-06-19','2025-09-10'),('1404-06-20','2025-09-11'),('1404-06-21','2025-09-12'),('1404-06-22','2025-09-13'),('1404-06-23','2025-09-14'),('1404-06-24','2025-09-15'),('1404-06-25','2025-09-16'),('1404-06-26','2025-09-17'),('1404-06-27','2025-09-18'),('1404-06-28','2025-09-19'),('1404-06-29','2025-09-20'),('1404-06-30','2025-09-21'),('1404-06-31','2025-09-22'),('1404-07-01','2025-09-23'),('1404-07-02','2025-09-24'),('1404-07-03','2025-09-25'),('1404-07-04','2025-09-26'),('1404-07-05','2025-09-27'),('1404-07-06','2025-09-28'),('1404-07-07','2025-09-29'),('1404-07-08','2025-09-30'),('1404-07-09','2025-10-01'),('1404-07-10','2025-10-02'),('1404-07-11','2025-10-03'),('1404-07-12','2025-10-04'),('1404-07-13','2025-10-05'),('1404-07-14','2025-10-06'),('1404-07-15','2025-10-07'),('1404-07-16','2025-10-08'),('1404-07-17','2025-10-09'),('1404-07-18','2025-10-10'),('1404-07-19','2025-10-11'),('1404-07-20','2025-10-12'),('1404-07-21','2025-10-13'),('1404-07-22','2025-10-14'),('1404-07-23','2025-10-15'),('1404-07-24','2025-10-16'),('1404-07-25','2025-10-17'),('1404-07-26','2025-10-18'),('1404-07-27','2025-10-19'),('1404-07-28','2025-10-20'),('1404-07-29','2025-10-21'),('1404-07-30','2025-10-22'),('1404-08-01','2025-10-23'),('1404-08-02','2025-10-24'),('1404-08-03','2025-10-25'),('1404-08-04','2025-10-26'),('1404-08-05','2025-10-27'),('1404-08-06','2025-10-28'),('1404-08-07','2025-10-29'),('1404-08-08','2025-10-30'),('1404-08-09','2025-10-31'),('1404-08-10','2025-11-01'),('1404-08-11','2025-11-02'),('1404-08-12','2025-11-03'),('1404-08-13','2025-11-04'),('1404-08-14','2025-11-05'),('1404-08-15','2025-11-06'),('1404-08-16','2025-11-07'),('1404-08-17','2025-11-08'),('1404-08-18','2025-11-09'),('1404-08-19','2025-11-10'),('1404-08-20','2025-11-11'),('1404-08-21','2025-11-12'),('1404-08-22','2025-11-13'),('1404-08-23','2025-11-14'),('1404-08-24','2025-11-15'),('1404-08-25','2025-11-16'),('1404-08-26','2025-11-17'),('1404-08-27','2025-11-18'),('1404-08-28','2025-11-19'),('1404-08-29','2025-11-20'),('1404-08-30','2025-11-21'),('1404-09-01','2025-11-22'),('1404-09-02','2025-11-23'),('1404-09-03','2025-11-24'),('1404-09-04','2025-11-25'),('1404-09-05','2025-11-26'),('1404-09-06','2025-11-27'),('1404-09-07','2025-11-28'),('1404-09-08','2025-11-29'),('1404-09-09','2025-11-30'),('1404-09-10','2025-12-01'),('1404-09-11','2025-12-02'),('1404-09-12','2025-12-03'),('1404-09-13','2025-12-04'),('1404-09-14','2025-12-05'),('1404-09-15','2025-12-06'),('1404-09-16','2025-12-07'),('1404-09-17','2025-12-08'),('1404-09-18','2025-12-09'),('1404-09-19','2025-12-10'),('1404-09-20','2025-12-11'),('1404-09-21','2025-12-12'),('1404-09-22','2025-12-13'),('1404-09-23','2025-12-14'),('1404-09-24','2025-12-15'),('1404-09-25','2025-12-16'),('1404-09-26','2025-12-17'),('1404-09-27','2025-12-18'),('1404-09-28','2025-12-19'),('1404-09-29','2025-12-20'),('1404-09-30','2025-12-21'),('1404-10-01','2025-12-22'),('1404-10-02','2025-12-23'),('1404-10-03','2025-12-24'),('1404-10-04','2025-12-25'),('1404-10-05','2025-12-26'),('1404-10-06','2025-12-27'),('1404-10-07','2025-12-28'),('1404-10-08','2025-12-29'),('1404-10-09','2025-12-30'),('1404-10-10','2025-12-31'),('1404-10-11','2026-01-01'),('1404-10-12','2026-01-02'),('1404-10-13','2026-01-03'),('1404-10-14','2026-01-04'),('1404-10-15','2026-01-05'),('1404-10-16','2026-01-06'),('1404-10-17','2026-01-07'),('1404-10-18','2026-01-08'),('1404-10-19','2026-01-09'),('1404-10-20','2026-01-10'),('1404-10-21','2026-01-11'),('1404-10-22','2026-01-12'),('1404-10-23','2026-01-13'),('1404-10-24','2026-01-14'),('1404-10-25','2026-01-15'),('1404-10-26','2026-01-16'),('1404-10-27','2026-01-17'),('1404-10-28','2026-01-18'),('1404-10-29','2026-01-19'),('1404-10-30','2026-01-20'),('1404-11-01','2026-01-21'),('1404-11-02','2026-01-22'),('1404-11-03','2026-01-23'),('1404-11-04','2026-01-24'),('1404-11-05','2026-01-25'),('1404-11-06','2026-01-26'),('1404-11-07','2026-01-27'),('1404-11-08','2026-01-28'),('1404-11-09','2026-01-29'),('1404-11-10','2026-01-30'),('1404-11-11','2026-01-31'),('1404-11-12','2026-02-01'),('1404-11-13','2026-02-02'),('1404-11-14','2026-02-03'),('1404-11-15','2026-02-04'),('1404-11-16','2026-02-05'),('1404-11-17','2026-02-06'),('1404-11-18','2026-02-07'),('1404-11-19','2026-02-08'),('1404-11-20','2026-02-09'),('1404-11-21','2026-02-10'),('1404-11-22','2026-02-11'),('1404-11-23','2026-02-12'),('1404-11-24','2026-02-13'),('1404-11-25','2026-02-14'),('1404-11-26','2026-02-15'),('1404-11-27','2026-02-16'),('1404-11-28','2026-02-17'),('1404-11-29','2026-02-18'),('1404-11-30','2026-02-19'),('1404-12-01','2026-02-20'),('1404-12-02','2026-02-21'),('1404-12-03','2026-02-22'),('1404-12-04','2026-02-23'),('1404-12-05','2026-02-24'),('1404-12-06','2026-02-25'),('1404-12-07','2026-02-26'),('1404-12-08','2026-02-27'),('1404-12-09','2026-02-28'),('1404-12-10','2026-03-01'),('1404-12-11','2026-03-02'),('1404-12-12','2026-03-03'),('1404-12-13','2026-03-04'),('1404-12-14','2026-03-05'),('1404-12-15','2026-03-06'),('1404-12-16','2026-03-07'),('1404-12-17','2026-03-08'),('1404-12-18','2026-03-09'),('1404-12-19','2026-03-10'),('1404-12-20','2026-03-11'),('1404-12-21','2026-03-12'),('1404-12-22','2026-03-13'),('1404-12-23','2026-03-14'),('1404-12-24','2026-03-15'),('1404-12-25','2026-03-16'),('1404-12-26','2026-03-17'),('1404-12-27','2026-03-18'),('1404-12-28','2026-03-19'),('1404-12-29','2026-03-20'),('1405-01-01','2026-03-21'),('1405-01-02','2026-03-22'),('1405-01-03','2026-03-23'),('1405-01-04','2026-03-24'),('1405-01-05','2026-03-25'),('1405-01-06','2026-03-26'),('1405-01-07','2026-03-27'),('1405-01-08','2026-03-28'),('1405-01-09','2026-03-29'),('1405-01-10','2026-03-30'),('1405-01-11','2026-03-31'),('1405-01-12','2026-04-01'),('1405-01-13','2026-04-02'),('1405-01-14','2026-04-03'),('1405-01-15','2026-04-04'),('1405-01-16','2026-04-05'),('1405-01-17','2026-04-06'),('1405-01-18','2026-04-07'),('1405-01-19','2026-04-08'),('1405-01-20','2026-04-09'),('1405-01-21','2026-04-10'),('1405-01-22','2026-04-11'),('1405-01-23','2026-04-12'),('1405-01-24','2026-04-13'),('1405-01-25','2026-04-14'),('1405-01-26','2026-04-15'),('1405-01-27','2026-04-16'),('1405-01-28','2026-04-17'),('1405-01-29','2026-04-18'),('1405-01-30','2026-04-19'),('1405-01-31','2026-04-20'),('1405-02-01','2026-04-21'),('1405-02-02','2026-04-22'),('1405-02-03','2026-04-23'),('1405-02-04','2026-04-24'),('1405-02-05','2026-04-25'),('1405-02-06','2026-04-26'),('1405-02-07','2026-04-27'),('1405-02-08','2026-04-28'),('1405-02-09','2026-04-29'),('1405-02-10','2026-04-30'),('1405-02-11','2026-05-01'),('1405-02-12','2026-05-02'),('1405-02-13','2026-05-03'),('1405-02-14','2026-05-04'),('1405-02-15','2026-05-05'),('1405-02-16','2026-05-06'),('1405-02-17','2026-05-07'),('1405-02-18','2026-05-08'),('1405-02-19','2026-05-09'),('1405-02-20','2026-05-10'),('1405-02-21','2026-05-11'),('1405-02-22','2026-05-12'),('1405-02-23','2026-05-13'),('1405-02-24','2026-05-14'),('1405-02-25','2026-05-15'),('1405-02-26','2026-05-16'),('1405-02-27','2026-05-17'),('1405-02-28','2026-05-18'),('1405-02-29','2026-05-19'),('1405-02-30','2026-05-20'),('1405-02-31','2026-05-21'),('1405-03-01','2026-05-22'),('1405-03-02','2026-05-23'),('1405-03-03','2026-05-24'),('1405-03-04','2026-05-25'),('1405-03-05','2026-05-26'),('1405-03-06','2026-05-27'),('1405-03-07','2026-05-28'),('1405-03-08','2026-05-29'),('1405-03-09','2026-05-30'),('1405-03-10','2026-05-31'),('1405-03-11','2026-06-01'),('1405-03-12','2026-06-02'),('1405-03-13','2026-06-03'),('1405-03-14','2026-06-04'),('1405-03-15','2026-06-05'),('1405-03-16','2026-06-06'),('1405-03-17','2026-06-07'),('1405-03-18','2026-06-08'),('1405-03-19','2026-06-09'),('1405-03-20','2026-06-10'),('1405-03-21','2026-06-11'),('1405-03-22','2026-06-12'),('1405-03-23','2026-06-13'),('1405-03-24','2026-06-14'),('1405-03-25','2026-06-15'),('1405-03-26','2026-06-16'),('1405-03-27','2026-06-17'),('1405-03-28','2026-06-18'),('1405-03-29','2026-06-19'),('1405-03-30','2026-06-20'),('1405-03-31','2026-06-21'),('1405-04-01','2026-06-22'),('1405-04-02','2026-06-23'),('1405-04-03','2026-06-24'),('1405-04-04','2026-06-25'),('1405-04-05','2026-06-26'),('1405-04-06','2026-06-27'),('1405-04-07','2026-06-28'),('1405-04-08','2026-06-29'),('1405-04-09','2026-06-30'),('1405-04-10','2026-07-01'),('1405-04-11','2026-07-02'),('1405-04-12','2026-07-03'),('1405-04-13','2026-07-04'),('1405-04-14','2026-07-05'),('1405-04-15','2026-07-06'),('1405-04-16','2026-07-07'),('1405-04-17','2026-07-08'),('1405-04-18','2026-07-09'),('1405-04-19','2026-07-10'),('1405-04-20','2026-07-11'),('1405-04-21','2026-07-12'),('1405-04-22','2026-07-13'),('1405-04-23','2026-07-14'),('1405-04-24','2026-07-15'),('1405-04-25','2026-07-16'),('1405-04-26','2026-07-17'),('1405-04-27','2026-07-18'),('1405-04-28','2026-07-19'),('1405-04-29','2026-07-20'),('1405-04-30','2026-07-21'),('1405-04-31','2026-07-22'),('1405-05-01','2026-07-23'),('1405-05-02','2026-07-24'),('1405-05-03','2026-07-25'),('1405-05-04','2026-07-26'),('1405-05-05','2026-07-27'),('1405-05-06','2026-07-28'),('1405-05-07','2026-07-29'),('1405-05-08','2026-07-30'),('1405-05-09','2026-07-31'),('1405-05-10','2026-08-01'),('1405-05-11','2026-08-02'),('1405-05-12','2026-08-03'),('1405-05-13','2026-08-04'),('1405-05-14','2026-08-05'),('1405-05-15','2026-08-06'),('1405-05-16','2026-08-07'),('1405-05-17','2026-08-08'),('1405-05-18','2026-08-09'),('1405-05-19','2026-08-10'),('1405-05-20','2026-08-11'),('1405-05-21','2026-08-12'),('1405-05-22','2026-08-13'),('1405-05-23','2026-08-14'),('1405-05-24','2026-08-15'),('1405-05-25','2026-08-16'),('1405-05-26','2026-08-17'),('1405-05-27','2026-08-18'),('1405-05-28','2026-08-19'),('1405-05-29','2026-08-20'),('1405-05-30','2026-08-21'),('1405-05-31','2026-08-22'),('1405-06-01','2026-08-23'),('1405-06-02','2026-08-24'),('1405-06-03','2026-08-25'),('1405-06-04','2026-08-26'),('1405-06-05','2026-08-27'),('1405-06-06','2026-08-28'),('1405-06-07','2026-08-29'),('1405-06-08','2026-08-30'),('1405-06-09','2026-08-31'),('1405-06-10','2026-09-01'),('1405-06-11','2026-09-02'),('1405-06-12','2026-09-03'),('1405-06-13','2026-09-04'),('1405-06-14','2026-09-05'),('1405-06-15','2026-09-06'),('1405-06-16','2026-09-07'),('1405-06-17','2026-09-08'),('1405-06-18','2026-09-09'),('1405-06-19','2026-09-10'),('1405-06-20','2026-09-11'),('1405-06-21','2026-09-12'),('1405-06-22','2026-09-13'),('1405-06-23','2026-09-14'),('1405-06-24','2026-09-15'),('1405-06-25','2026-09-16'),('1405-06-26','2026-09-17'),('1405-06-27','2026-09-18'),('1405-06-28','2026-09-19'),('1405-06-29','2026-09-20'),('1405-06-30','2026-09-21'),('1405-06-31','2026-09-22'),('1405-07-01','2026-09-23'),('1405-07-02','2026-09-24'),('1405-07-03','2026-09-25'),('1405-07-04','2026-09-26'),('1405-07-05','2026-09-27'),('1405-07-06','2026-09-28'),('1405-07-07','2026-09-29'),('1405-07-08','2026-09-30'),('1405-07-09','2026-10-01'),('1405-07-10','2026-10-02'),('1405-07-11','2026-10-03'),('1405-07-12','2026-10-04'),('1405-07-13','2026-10-05'),('1405-07-14','2026-10-06'),('1405-07-15','2026-10-07'),('1405-07-16','2026-10-08'),('1405-07-17','2026-10-09'),('1405-07-18','2026-10-10'),('1405-07-19','2026-10-11'),('1405-07-20','2026-10-12'),('1405-07-21','2026-10-13'),('1405-07-22','2026-10-14'),('1405-07-23','2026-10-15'),('1405-07-24','2026-10-16'),('1405-07-25','2026-10-17'),('1405-07-26','2026-10-18'),('1405-07-27','2026-10-19'),('1405-07-28','2026-10-20'),('1405-07-29','2026-10-21'),('1405-07-30','2026-10-22'),('1405-08-01','2026-10-23'),('1405-08-02','2026-10-24'),('1405-08-03','2026-10-25'),('1405-08-04','2026-10-26'),('1405-08-05','2026-10-27'),('1405-08-06','2026-10-28'),('1405-08-07','2026-10-29'),('1405-08-08','2026-10-30'),('1405-08-09','2026-10-31'),('1405-08-10','2026-11-01'),('1405-08-11','2026-11-02'),('1405-08-12','2026-11-03'),('1405-08-13','2026-11-04'),('1405-08-14','2026-11-05'),('1405-08-15','2026-11-06'),('1405-08-16','2026-11-07'),('1405-08-17','2026-11-08'),('1405-08-18','2026-11-09'),('1405-08-19','2026-11-10'),('1405-08-20','2026-11-11'),('1405-08-21','2026-11-12'),('1405-08-22','2026-11-13'),('1405-08-23','2026-11-14'),('1405-08-24','2026-11-15'),('1405-08-25','2026-11-16'),('1405-08-26','2026-11-17'),('1405-08-27','2026-11-18'),('1405-08-28','2026-11-19'),('1405-08-29','2026-11-20'),('1405-08-30','2026-11-21'),('1405-09-01','2026-11-22'),('1405-09-02','2026-11-23'),('1405-09-03','2026-11-24'),('1405-09-04','2026-11-25'),('1405-09-05','2026-11-26'),('1405-09-06','2026-11-27'),('1405-09-07','2026-11-28'),('1405-09-08','2026-11-29'),('1405-09-09','2026-11-30'),('1405-09-10','2026-12-01'),('1405-09-11','2026-12-02'),('1405-09-12','2026-12-03'),('1405-09-13','2026-12-04'),('1405-09-14','2026-12-05'),('1405-09-15','2026-12-06'),('1405-09-16','2026-12-07'),('1405-09-17','2026-12-08'),('1405-09-18','2026-12-09'),('1405-09-19','2026-12-10'),('1405-09-20','2026-12-11'),('1405-09-21','2026-12-12'),('1405-09-22','2026-12-13'),('1405-09-23','2026-12-14'),('1405-09-24','2026-12-15'),('1405-09-25','2026-12-16'),('1405-09-26','2026-12-17'),('1405-09-27','2026-12-18'),('1405-09-28','2026-12-19'),('1405-09-29','2026-12-20'),('1405-09-30','2026-12-21'),('1405-10-01','2026-12-22'),('1405-10-02','2026-12-23'),('1405-10-03','2026-12-24'),('1405-10-04','2026-12-25'),('1405-10-05','2026-12-26'),('1405-10-06','2026-12-27'),('1405-10-07','2026-12-28'),('1405-10-08','2026-12-29'),('1405-10-09','2026-12-30'),('1405-10-10','2026-12-31'),('1405-10-11','2027-01-01'),('1405-10-12','2027-01-02'),('1405-10-13','2027-01-03'),('1405-10-14','2027-01-04'),('1405-10-15','2027-01-05'),('1405-10-16','2027-01-06'),('1405-10-17','2027-01-07'),('1405-10-18','2027-01-08'),('1405-10-19','2027-01-09'),('1405-10-20','2027-01-10'),('1405-10-21','2027-01-11'),('1405-10-22','2027-01-12'),('1405-10-23','2027-01-13'),('1405-10-24','2027-01-14'),('1405-10-25','2027-01-15'),('1405-10-26','2027-01-16'),('1405-10-27','2027-01-17'),('1405-10-28','2027-01-18'),('1405-10-29','2027-01-19'),('1405-10-30','2027-01-20'),('1405-11-01','2027-01-21'),('1405-11-02','2027-01-22'),('1405-11-03','2027-01-23'),('1405-11-04','2027-01-24'),('1405-11-05','2027-01-25'),('1405-11-06','2027-01-26'),('1405-11-07','2027-01-27'),('1405-11-08','2027-01-28'),('1405-11-09','2027-01-29'),('1405-11-10','2027-01-30'),('1405-11-11','2027-01-31'),('1405-11-12','2027-02-01'),('1405-11-13','2027-02-02'),('1405-11-14','2027-02-03'),('1405-11-15','2027-02-04'),('1405-11-16','2027-02-05'),('1405-11-17','2027-02-06'),('1405-11-18','2027-02-07'),('1405-11-19','2027-02-08'),('1405-11-20','2027-02-09'),('1405-11-21','2027-02-10'),('1405-11-22','2027-02-11'),('1405-11-23','2027-02-12'),('1405-11-24','2027-02-13'),('1405-11-25','2027-02-14'),('1405-11-26','2027-02-15'),('1405-11-27','2027-02-16'),('1405-11-28','2027-02-17'),('1405-11-29','2027-02-18'),('1405-11-30','2027-02-19'),('1405-12-01','2027-02-20'),('1405-12-02','2027-02-21'),('1405-12-03','2027-02-22'),('1405-12-04','2027-02-23'),('1405-12-05','2027-02-24'),('1405-12-06','2027-02-25'),('1405-12-07','2027-02-26'),('1405-12-08','2027-02-27'),('1405-12-09','2027-02-28'),('1405-12-10','2027-03-01'),('1405-12-11','2027-03-02'),('1405-12-12','2027-03-03'),('1405-12-13','2027-03-04'),('1405-12-14','2027-03-05'),('1405-12-15','2027-03-06'),('1405-12-16','2027-03-07'),('1405-12-17','2027-03-08'),('1405-12-18','2027-03-09'),('1405-12-19','2027-03-10'),('1405-12-20','2027-03-11'),('1405-12-21','2027-03-12'),('1405-12-22','2027-03-13'),('1405-12-23','2027-03-14'),('1405-12-24','2027-03-15'),('1405-12-25','2027-03-16'),('1405-12-26','2027-03-17'),('1405-12-27','2027-03-18'),('1405-12-28','2027-03-19'),('1405-12-29','2027-03-20'),('1406-01-01','2027-03-21'),('1406-01-02','2027-03-22'),('1406-01-03','2027-03-23'),('1406-01-04','2027-03-24'),('1406-01-05','2027-03-25'),('1406-01-06','2027-03-26'),('1406-01-07','2027-03-27'),('1406-01-08','2027-03-28'),('1406-01-09','2027-03-29'),('1406-01-10','2027-03-30'),('1406-01-11','2027-03-31'),('1406-01-12','2027-04-01'),('1406-01-13','2027-04-02'),('1406-01-14','2027-04-03'),('1406-01-15','2027-04-04'),('1406-01-16','2027-04-05'),('1406-01-17','2027-04-06'),('1406-01-18','2027-04-07'),('1406-01-19','2027-04-08'),('1406-01-20','2027-04-09'),('1406-01-21','2027-04-10'),('1406-01-22','2027-04-11'),('1406-01-23','2027-04-12'),('1406-01-24','2027-04-13'),('1406-01-25','2027-04-14'),('1406-01-26','2027-04-15'),('1406-01-27','2027-04-16'),('1406-01-28','2027-04-17'),('1406-01-29','2027-04-18'),('1406-01-30','2027-04-19'),('1406-01-31','2027-04-20'),('1406-02-01','2027-04-21'),('1406-02-02','2027-04-22'),('1406-02-03','2027-04-23'),('1406-02-04','2027-04-24'),('1406-02-05','2027-04-25'),('1406-02-06','2027-04-26'),('1406-02-07','2027-04-27'),('1406-02-08','2027-04-28'),('1406-02-09','2027-04-29'),('1406-02-10','2027-04-30'),('1406-02-11','2027-05-01'),('1406-02-12','2027-05-02'),('1406-02-13','2027-05-03'),('1406-02-14','2027-05-04'),('1406-02-15','2027-05-05'),('1406-02-16','2027-05-06'),('1406-02-17','2027-05-07'),('1406-02-18','2027-05-08'),('1406-02-19','2027-05-09'),('1406-02-20','2027-05-10'),('1406-02-21','2027-05-11'),('1406-02-22','2027-05-12'),('1406-02-23','2027-05-13'),('1406-02-24','2027-05-14'),('1406-02-25','2027-05-15'),('1406-02-26','2027-05-16'),('1406-02-27','2027-05-17'),('1406-02-28','2027-05-18'),('1406-02-29','2027-05-19'),('1406-02-30','2027-05-20'),('1406-02-31','2027-05-21'),('1406-03-01','2027-05-22'),('1406-03-02','2027-05-23'),('1406-03-03','2027-05-24'),('1406-03-04','2027-05-25'),('1406-03-05','2027-05-26'),('1406-03-06','2027-05-27'),('1406-03-07','2027-05-28'),('1406-03-08','2027-05-29'),('1406-03-09','2027-05-30'),('1406-03-10','2027-05-31'),('1406-03-11','2027-06-01'),('1406-03-12','2027-06-02'),('1406-03-13','2027-06-03'),('1406-03-14','2027-06-04'),('1406-03-15','2027-06-05'),('1406-03-16','2027-06-06'),('1406-03-17','2027-06-07'),('1406-03-18','2027-06-08'),('1406-03-19','2027-06-09'),('1406-03-20','2027-06-10'),('1406-03-21','2027-06-11'),('1406-03-22','2027-06-12'),('1406-03-23','2027-06-13'),('1406-03-24','2027-06-14'),('1406-03-25','2027-06-15'),('1406-03-26','2027-06-16'),('1406-03-27','2027-06-17'),('1406-03-28','2027-06-18'),('1406-03-29','2027-06-19'),('1406-03-30','2027-06-20'),('1406-03-31','2027-06-21'),('1406-04-01','2027-06-22'),('1406-04-02','2027-06-23'),('1406-04-03','2027-06-24'),('1406-04-04','2027-06-25'),('1406-04-05','2027-06-26'),('1406-04-06','2027-06-27'),('1406-04-07','2027-06-28'),('1406-04-08','2027-06-29'),('1406-04-09','2027-06-30'),('1406-04-10','2027-07-01'),('1406-04-11','2027-07-02'),('1406-04-12','2027-07-03'),('1406-04-13','2027-07-04'),('1406-04-14','2027-07-05'),('1406-04-15','2027-07-06'),('1406-04-16','2027-07-07'),('1406-04-17','2027-07-08'),('1406-04-18','2027-07-09'),('1406-04-19','2027-07-10'),('1406-04-20','2027-07-11'),('1406-04-21','2027-07-12'),('1406-04-22','2027-07-13'),('1406-04-23','2027-07-14'),('1406-04-24','2027-07-15'),('1406-04-25','2027-07-16'),('1406-04-26','2027-07-17'),('1406-04-27','2027-07-18'),('1406-04-28','2027-07-19'),('1406-04-29','2027-07-20'),('1406-04-30','2027-07-21'),('1406-04-31','2027-07-22'),('1406-05-01','2027-07-23'),('1406-05-02','2027-07-24'),('1406-05-03','2027-07-25'),('1406-05-04','2027-07-26'),('1406-05-05','2027-07-27'),('1406-05-06','2027-07-28'),('1406-05-07','2027-07-29'),('1406-05-08','2027-07-30'),('1406-05-09','2027-07-31'),('1406-05-10','2027-08-01'),('1406-05-11','2027-08-02'),('1406-05-12','2027-08-03'),('1406-05-13','2027-08-04'),('1406-05-14','2027-08-05'),('1406-05-15','2027-08-06'),('1406-05-16','2027-08-07'),('1406-05-17','2027-08-08'),('1406-05-18','2027-08-09'),('1406-05-19','2027-08-10'),('1406-05-20','2027-08-11'),('1406-05-21','2027-08-12'),('1406-05-22','2027-08-13'),('1406-05-23','2027-08-14'),('1406-05-24','2027-08-15'),('1406-05-25','2027-08-16'),('1406-05-26','2027-08-17'),('1406-05-27','2027-08-18'),('1406-05-28','2027-08-19'),('1406-05-29','2027-08-20'),('1406-05-30','2027-08-21'),('1406-05-31','2027-08-22'),('1406-06-01','2027-08-23'),('1406-06-02','2027-08-24'),('1406-06-03','2027-08-25'),('1406-06-04','2027-08-26'),('1406-06-05','2027-08-27'),('1406-06-06','2027-08-28'),('1406-06-07','2027-08-29'),('1406-06-08','2027-08-30'),('1406-06-09','2027-08-31'),('1406-06-10','2027-09-01'),('1406-06-11','2027-09-02'),('1406-06-12','2027-09-03'),('1406-06-13','2027-09-04'),('1406-06-14','2027-09-05'),('1406-06-15','2027-09-06'),('1406-06-16','2027-09-07'),('1406-06-17','2027-09-08'),('1406-06-18','2027-09-09'),('1406-06-19','2027-09-10'),('1406-06-20','2027-09-11'),('1406-06-21','2027-09-12'),('1406-06-22','2027-09-13'),('1406-06-23','2027-09-14'),('1406-06-24','2027-09-15'),('1406-06-25','2027-09-16'),('1406-06-26','2027-09-17'),('1406-06-27','2027-09-18'),('1406-06-28','2027-09-19'),('1406-06-29','2027-09-20'),('1406-06-30','2027-09-21'),('1406-06-31','2027-09-22'),('1406-07-01','2027-09-23'),('1406-07-02','2027-09-24'),('1406-07-03','2027-09-25'),('1406-07-04','2027-09-26'),('1406-07-05','2027-09-27'),('1406-07-06','2027-09-28'),('1406-07-07','2027-09-29'),('1406-07-08','2027-09-30'),('1406-07-09','2027-10-01'),('1406-07-10','2027-10-02'),('1406-07-11','2027-10-03'),('1406-07-12','2027-10-04'),('1406-07-13','2027-10-05'),('1406-07-14','2027-10-06'),('1406-07-15','2027-10-07'),('1406-07-16','2027-10-08'),('1406-07-17','2027-10-09'),('1406-07-18','2027-10-10'),('1406-07-19','2027-10-11'),('1406-07-20','2027-10-12'),('1406-07-21','2027-10-13'),('1406-07-22','2027-10-14'),('1406-07-23','2027-10-15'),('1406-07-24','2027-10-16'),('1406-07-25','2027-10-17'),('1406-07-26','2027-10-18'),('1406-07-27','2027-10-19'),('1406-07-28','2027-10-20'),('1406-07-29','2027-10-21'),('1406-07-30','2027-10-22'),('1406-08-01','2027-10-23'),('1406-08-02','2027-10-24'),('1406-08-03','2027-10-25'),('1406-08-04','2027-10-26'),('1406-08-05','2027-10-27'),('1406-08-06','2027-10-28'),('1406-08-07','2027-10-29'),('1406-08-08','2027-10-30'),('1406-08-09','2027-10-31'),('1406-08-10','2027-11-01'),('1406-08-11','2027-11-02'),('1406-08-12','2027-11-03'),('1406-08-13','2027-11-04'),('1406-08-14','2027-11-05'),('1406-08-15','2027-11-06'),('1406-08-16','2027-11-07'),('1406-08-17','2027-11-08'),('1406-08-18','2027-11-09'),('1406-08-19','2027-11-10'),('1406-08-20','2027-11-11'),('1406-08-21','2027-11-12'),('1406-08-22','2027-11-13'),('1406-08-23','2027-11-14'),('1406-08-24','2027-11-15'),('1406-08-25','2027-11-16'),('1406-08-26','2027-11-17'),('1406-08-27','2027-11-18'),('1406-08-28','2027-11-19'),('1406-08-29','2027-11-20'),('1406-08-30','2027-11-21'),('1406-09-01','2027-11-22'),('1406-09-02','2027-11-23'),('1406-09-03','2027-11-24'),('1406-09-04','2027-11-25'),('1406-09-05','2027-11-26'),('1406-09-06','2027-11-27'),('1406-09-07','2027-11-28'),('1406-09-08','2027-11-29'),('1406-09-09','2027-11-30'),('1406-09-10','2027-12-01'),('1406-09-11','2027-12-02'),('1406-09-12','2027-12-03'),('1406-09-13','2027-12-04'),('1406-09-14','2027-12-05'),('1406-09-15','2027-12-06'),('1406-09-16','2027-12-07'),('1406-09-17','2027-12-08'),('1406-09-18','2027-12-09'),('1406-09-19','2027-12-10'),('1406-09-20','2027-12-11'),('1406-09-21','2027-12-12'),('1406-09-22','2027-12-13'),('1406-09-23','2027-12-14'),('1406-09-24','2027-12-15'),('1406-09-25','2027-12-16'),('1406-09-26','2027-12-17'),('1406-09-27','2027-12-18'),('1406-09-28','2027-12-19'),('1406-09-29','2027-12-20'),('1406-09-30','2027-12-21'),('1406-10-01','2027-12-22'),('1406-10-02','2027-12-23'),('1406-10-03','2027-12-24'),('1406-10-04','2027-12-25'),('1406-10-05','2027-12-26'),('1406-10-06','2027-12-27'),('1406-10-07','2027-12-28'),('1406-10-08','2027-12-29'),('1406-10-09','2027-12-30'),('1406-10-10','2027-12-31'),('1406-10-11','2028-01-01'),('1406-10-12','2028-01-02'),('1406-10-13','2028-01-03'),('1406-10-14','2028-01-04'),('1406-10-15','2028-01-05'),('1406-10-16','2028-01-06'),('1406-10-17','2028-01-07'),('1406-10-18','2028-01-08'),('1406-10-19','2028-01-09'),('1406-10-20','2028-01-10'),('1406-10-21','2028-01-11'),('1406-10-22','2028-01-12'),('1406-10-23','2028-01-13'),('1406-10-24','2028-01-14'),('1406-10-25','2028-01-15'),('1406-10-26','2028-01-16'),('1406-10-27','2028-01-17'),('1406-10-28','2028-01-18'),('1406-10-29','2028-01-19'),('1406-10-30','2028-01-20'),('1406-11-01','2028-01-21'),('1406-11-02','2028-01-22'),('1406-11-03','2028-01-23'),('1406-11-04','2028-01-24'),('1406-11-05','2028-01-25'),('1406-11-06','2028-01-26'),('1406-11-07','2028-01-27'),('1406-11-08','2028-01-28'),('1406-11-09','2028-01-29'),('1406-11-10','2028-01-30'),('1406-11-11','2028-01-31'),('1406-11-12','2028-02-01'),('1406-11-13','2028-02-02'),('1406-11-14','2028-02-03'),('1406-11-15','2028-02-04'),('1406-11-16','2028-02-05'),('1406-11-17','2028-02-06'),('1406-11-18','2028-02-07'),('1406-11-19','2028-02-08'),('1406-11-20','2028-02-09'),('1406-11-21','2028-02-10'),('1406-11-22','2028-02-11'),('1406-11-23','2028-02-12'),('1406-11-24','2028-02-13'),('1406-11-25','2028-02-14'),('1406-11-26','2028-02-15'),('1406-11-27','2028-02-16'),('1406-11-28','2028-02-17'),('1406-11-29','2028-02-18'),('1406-11-30','2028-02-19'),('1406-12-01','2028-02-20'),('1406-12-02','2028-02-21'),('1406-12-03','2028-02-22'),('1406-12-04','2028-02-23'),('1406-12-05','2028-02-24'),('1406-12-06','2028-02-25'),('1406-12-07','2028-02-26'),('1406-12-08','2028-02-27'),('1406-12-09','2028-02-28'),('1406-12-10','2028-02-29'),('1406-12-11','2028-03-01'),('1406-12-12','2028-03-02'),('1406-12-13','2028-03-03'),('1406-12-14','2028-03-04'),('1406-12-15','2028-03-05'),('1406-12-16','2028-03-06'),('1406-12-17','2028-03-07'),('1406-12-18','2028-03-08'),('1406-12-19','2028-03-09'),('1406-12-20','2028-03-10'),('1406-12-21','2028-03-11'),('1406-12-22','2028-03-12'),('1406-12-23','2028-03-13'),('1406-12-24','2028-03-14'),('1406-12-25','2028-03-15'),('1406-12-26','2028-03-16'),('1406-12-27','2028-03-17'),('1406-12-28','2028-03-18'),('1406-12-29','2028-03-19'),('1407-01-01','2028-03-20'),('1407-01-02','2028-03-21'),('1407-01-03','2028-03-22'),('1407-01-04','2028-03-23'),('1407-01-05','2028-03-24'),('1407-01-06','2028-03-25'),('1407-01-07','2028-03-26'),('1407-01-08','2028-03-27'),('1407-01-09','2028-03-28'),('1407-01-10','2028-03-29'),('1407-01-11','2028-03-30'),('1407-01-12','2028-03-31'),('1407-01-13','2028-04-01'),('1407-01-14','2028-04-02'),('1407-01-15','2028-04-03'),('1407-01-16','2028-04-04'),('1407-01-17','2028-04-05'),('1407-01-18','2028-04-06'),('1407-01-19','2028-04-07'),('1407-01-20','2028-04-08'),('1407-01-21','2028-04-09'),('1407-01-22','2028-04-10'),('1407-01-23','2028-04-11'),('1407-01-24','2028-04-12'),('1407-01-25','2028-04-13'),('1407-01-26','2028-04-14'),('1407-01-27','2028-04-15'),('1407-01-28','2028-04-16'),('1407-01-29','2028-04-17'),('1407-01-30','2028-04-18'),('1407-01-31','2028-04-19'),('1407-02-01','2028-04-20'),('1407-02-02','2028-04-21'),('1407-02-03','2028-04-22'),('1407-02-04','2028-04-23'),('1407-02-05','2028-04-24'),('1407-02-06','2028-04-25'),('1407-02-07','2028-04-26'),('1407-02-08','2028-04-27'),('1407-02-09','2028-04-28'),('1407-02-10','2028-04-29'),('1407-02-11','2028-04-30'),('1407-02-12','2028-05-01'),('1407-02-13','2028-05-02'),('1407-02-14','2028-05-03'),('1407-02-15','2028-05-04'),('1407-02-16','2028-05-05'),('1407-02-17','2028-05-06'),('1407-02-18','2028-05-07'),('1407-02-19','2028-05-08'),('1407-02-20','2028-05-09'),('1407-02-21','2028-05-10'),('1407-02-22','2028-05-11'),('1407-02-23','2028-05-12'),('1407-02-24','2028-05-13'),('1407-02-25','2028-05-14'),('1407-02-26','2028-05-15'),('1407-02-27','2028-05-16'),('1407-02-28','2028-05-17'),('1407-02-29','2028-05-18'),('1407-02-30','2028-05-19'),('1407-02-31','2028-05-20'),('1407-03-01','2028-05-21'),('1407-03-02','2028-05-22'),('1407-03-03','2028-05-23'),('1407-03-04','2028-05-24'),('1407-03-05','2028-05-25'),('1407-03-06','2028-05-26'),('1407-03-07','2028-05-27'),('1407-03-08','2028-05-28'),('1407-03-09','2028-05-29'),('1407-03-10','2028-05-30'),('1407-03-11','2028-05-31'),('1407-03-12','2028-06-01'),('1407-03-13','2028-06-02'),('1407-03-14','2028-06-03'),('1407-03-15','2028-06-04'),('1407-03-16','2028-06-05'),('1407-03-17','2028-06-06'),('1407-03-18','2028-06-07'),('1407-03-19','2028-06-08'),('1407-03-20','2028-06-09'),('1407-03-21','2028-06-10'),('1407-03-22','2028-06-11'),('1407-03-23','2028-06-12'),('1407-03-24','2028-06-13'),('1407-03-25','2028-06-14'),('1407-03-26','2028-06-15'),('1407-03-27','2028-06-16'),('1407-03-28','2028-06-17'),('1407-03-29','2028-06-18'),('1407-03-30','2028-06-19'),('1407-03-31','2028-06-20'),('1407-04-01','2028-06-21'),('1407-04-02','2028-06-22'),('1407-04-03','2028-06-23'),('1407-04-04','2028-06-24'),('1407-04-05','2028-06-25'),('1407-04-06','2028-06-26'),('1407-04-07','2028-06-27'),('1407-04-08','2028-06-28'),('1407-04-09','2028-06-29'),('1407-04-10','2028-06-30'),('1407-04-11','2028-07-01'),('1407-04-12','2028-07-02'),('1407-04-13','2028-07-03'),('1407-04-14','2028-07-04'),('1407-04-15','2028-07-05'),('1407-04-16','2028-07-06'),('1407-04-17','2028-07-07'),('1407-04-18','2028-07-08'),('1407-04-19','2028-07-09'),('1407-04-20','2028-07-10'),('1407-04-21','2028-07-11'),('1407-04-22','2028-07-12'),('1407-04-23','2028-07-13'),('1407-04-24','2028-07-14'),('1407-04-25','2028-07-15'),('1407-04-26','2028-07-16'),('1407-04-27','2028-07-17'),('1407-04-28','2028-07-18'),('1407-04-29','2028-07-19'),('1407-04-30','2028-07-20'),('1407-04-31','2028-07-21'),('1407-05-01','2028-07-22'),('1407-05-02','2028-07-23'),('1407-05-03','2028-07-24'),('1407-05-04','2028-07-25'),('1407-05-05','2028-07-26'),('1407-05-06','2028-07-27'),('1407-05-07','2028-07-28'),('1407-05-08','2028-07-29'),('1407-05-09','2028-07-30'),('1407-05-10','2028-07-31'),('1407-05-11','2028-08-01'),('1407-05-12','2028-08-02'),('1407-05-13','2028-08-03'),('1407-05-14','2028-08-04'),('1407-05-15','2028-08-05'),('1407-05-16','2028-08-06'),('1407-05-17','2028-08-07'),('1407-05-18','2028-08-08'),('1407-05-19','2028-08-09'),('1407-05-20','2028-08-10'),('1407-05-21','2028-08-11'),('1407-05-22','2028-08-12'),('1407-05-23','2028-08-13'),('1407-05-24','2028-08-14'),('1407-05-25','2028-08-15'),('1407-05-26','2028-08-16'),('1407-05-27','2028-08-17'),('1407-05-28','2028-08-18'),('1407-05-29','2028-08-19'),('1407-05-30','2028-08-20'),('1407-05-31','2028-08-21'),('1407-06-01','2028-08-22'),('1407-06-02','2028-08-23'),('1407-06-03','2028-08-24'),('1407-06-04','2028-08-25'),('1407-06-05','2028-08-26'),('1407-06-06','2028-08-27'),('1407-06-07','2028-08-28'),('1407-06-08','2028-08-29'),('1407-06-09','2028-08-30'),('1407-06-10','2028-08-31'),('1407-06-11','2028-09-01'),('1407-06-12','2028-09-02'),('1407-06-13','2028-09-03'),('1407-06-14','2028-09-04'),('1407-06-15','2028-09-05'),('1407-06-16','2028-09-06'),('1407-06-17','2028-09-07'),('1407-06-18','2028-09-08'),('1407-06-19','2028-09-09'),('1407-06-20','2028-09-10'),('1407-06-21','2028-09-11'),('1407-06-22','2028-09-12'),('1407-06-23','2028-09-13'),('1407-06-24','2028-09-14'),('1407-06-25','2028-09-15'),('1407-06-26','2028-09-16'),('1407-06-27','2028-09-17'),('1407-06-28','2028-09-18'),('1407-06-29','2028-09-19'),('1407-06-30','2028-09-20'),('1407-06-31','2028-09-21'),('1407-07-01','2028-09-22'),('1407-07-02','2028-09-23'),('1407-07-03','2028-09-24'),('1407-07-04','2028-09-25'),('1407-07-05','2028-09-26'),('1407-07-06','2028-09-27'),('1407-07-07','2028-09-28'),('1407-07-08','2028-09-29'),('1407-07-09','2028-09-30'),('1407-07-10','2028-10-01'),('1407-07-11','2028-10-02'),('1407-07-12','2028-10-03'),('1407-07-13','2028-10-04'),('1407-07-14','2028-10-05'),('1407-07-15','2028-10-06'),('1407-07-16','2028-10-07'),('1407-07-17','2028-10-08'),('1407-07-18','2028-10-09'),('1407-07-19','2028-10-10'),('1407-07-20','2028-10-11'),('1407-07-21','2028-10-12'),('1407-07-22','2028-10-13'),('1407-07-23','2028-10-14'),('1407-07-24','2028-10-15'),('1407-07-25','2028-10-16'),('1407-07-26','2028-10-17'),('1407-07-27','2028-10-18'),('1407-07-28','2028-10-19'),('1407-07-29','2028-10-20'),('1407-07-30','2028-10-21'),('1407-08-01','2028-10-22'),('1407-08-02','2028-10-23'),('1407-08-03','2028-10-24'),('1407-08-04','2028-10-25'),('1407-08-05','2028-10-26'),('1407-08-06','2028-10-27'),('1407-08-07','2028-10-28'),('1407-08-08','2028-10-29'),('1407-08-09','2028-10-30'),('1407-08-10','2028-10-31'),('1407-08-11','2028-11-01'),('1407-08-12','2028-11-02'),('1407-08-13','2028-11-03'),('1407-08-14','2028-11-04'),('1407-08-15','2028-11-05'),('1407-08-16','2028-11-06'),('1407-08-17','2028-11-07'),('1407-08-18','2028-11-08'),('1407-08-19','2028-11-09'),('1407-08-20','2028-11-10'),('1407-08-21','2028-11-11'),('1407-08-22','2028-11-12'),('1407-08-23','2028-11-13'),('1407-08-24','2028-11-14'),('1407-08-25','2028-11-15'),('1407-08-26','2028-11-16'),('1407-08-27','2028-11-17'),('1407-08-28','2028-11-18'),('1407-08-29','2028-11-19'),('1407-08-30','2028-11-20'),('1407-09-01','2028-11-21'),('1407-09-02','2028-11-22'),('1407-09-03','2028-11-23'),('1407-09-04','2028-11-24'),('1407-09-05','2028-11-25'),('1407-09-06','2028-11-26'),('1407-09-07','2028-11-27'),('1407-09-08','2028-11-28'),('1407-09-09','2028-11-29'),('1407-09-10','2028-11-30'),('1407-09-11','2028-12-01'),('1407-09-12','2028-12-02'),('1407-09-13','2028-12-03'),('1407-09-14','2028-12-04'),('1407-09-15','2028-12-05'),('1407-09-16','2028-12-06'),('1407-09-17','2028-12-07'),('1407-09-18','2028-12-08'),('1407-09-19','2028-12-09'),('1407-09-20','2028-12-10'),('1407-09-21','2028-12-11'),('1407-09-22','2028-12-12'),('1407-09-23','2028-12-13'),('1407-09-24','2028-12-14'),('1407-09-25','2028-12-15'),('1407-09-26','2028-12-16'),('1407-09-27','2028-12-17'),('1407-09-28','2028-12-18'),('1407-09-29','2028-12-19'),('1407-09-30','2028-12-20'),('1407-10-01','2028-12-21'),('1407-10-02','2028-12-22'),('1407-10-03','2028-12-23'),('1407-10-04','2028-12-24'),('1407-10-05','2028-12-25'),('1407-10-06','2028-12-26'),('1407-10-07','2028-12-27'),('1407-10-08','2028-12-28'),('1407-10-09','2028-12-29'),('1407-10-10','2028-12-30'),('1407-10-11','2028-12-31'),('1407-10-12','2029-01-01'),('1407-10-13','2029-01-02'),('1407-10-14','2029-01-03'),('1407-10-15','2029-01-04'),('1407-10-16','2029-01-05'),('1407-10-17','2029-01-06'),('1407-10-18','2029-01-07'),('1407-10-19','2029-01-08'),('1407-10-20','2029-01-09'),('1407-10-21','2029-01-10'),('1407-10-22','2029-01-11'),('1407-10-23','2029-01-12'),('1407-10-24','2029-01-13'),('1407-10-25','2029-01-14'),('1407-10-26','2029-01-15'),('1407-10-27','2029-01-16'),('1407-10-28','2029-01-17'),('1407-10-29','2029-01-18'),('1407-10-30','2029-01-19'),('1407-11-01','2029-01-20'),('1407-11-02','2029-01-21'),('1407-11-03','2029-01-22'),('1407-11-04','2029-01-23'),('1407-11-05','2029-01-24'),('1407-11-06','2029-01-25'),('1407-11-07','2029-01-26'),('1407-11-08','2029-01-27'),('1407-11-09','2029-01-28'),('1407-11-10','2029-01-29'),('1407-11-11','2029-01-30'),('1407-11-12','2029-01-31'),('1407-11-13','2029-02-01'),('1407-11-14','2029-02-02'),('1407-11-15','2029-02-03'),('1407-11-16','2029-02-04'),('1407-11-17','2029-02-05'),('1407-11-18','2029-02-06'),('1407-11-19','2029-02-07'),('1407-11-20','2029-02-08'),('1407-11-21','2029-02-09'),('1407-11-22','2029-02-10'),('1407-11-23','2029-02-11'),('1407-11-24','2029-02-12'),('1407-11-25','2029-02-13'),('1407-11-26','2029-02-14'),('1407-11-27','2029-02-15'),('1407-11-28','2029-02-16'),('1407-11-29','2029-02-17'),('1407-11-30','2029-02-18'),('1407-12-01','2029-02-19'),('1407-12-02','2029-02-20'),('1407-12-03','2029-02-21'),('1407-12-04','2029-02-22'),('1407-12-05','2029-02-23'),('1407-12-06','2029-02-24'),('1407-12-07','2029-02-25'),('1407-12-08','2029-02-26'),('1407-12-09','2029-02-27'),('1407-12-10','2029-02-28'),('1407-12-11','2029-03-01'),('1407-12-12','2029-03-02'),('1407-12-13','2029-03-03'),('1407-12-14','2029-03-04'),('1407-12-15','2029-03-05'),('1407-12-16','2029-03-06'),('1407-12-17','2029-03-07'),('1407-12-18','2029-03-08'),('1407-12-19','2029-03-09'),('1407-12-20','2029-03-10'),('1407-12-21','2029-03-11'),('1407-12-22','2029-03-12'),('1407-12-23','2029-03-13'),('1407-12-24','2029-03-14'),('1407-12-25','2029-03-15'),('1407-12-26','2029-03-16'),('1407-12-27','2029-03-17'),('1407-12-28','2029-03-18'),('1407-12-29','2029-03-19'),('1408-01-01','2029-03-20'),('1408-01-02','2029-03-21'),('1408-01-03','2029-03-22'),('1408-01-04','2029-03-23'),('1408-01-05','2029-03-24'),('1408-01-06','2029-03-25'),('1408-01-07','2029-03-26'),('1408-01-08','2029-03-27'),('1408-01-09','2029-03-28'),('1408-01-10','2029-03-29'),('1408-01-11','2029-03-30'),('1408-01-12','2029-03-31'),('1408-01-13','2029-04-01'),('1408-01-14','2029-04-02'),('1408-01-15','2029-04-03'),('1408-01-16','2029-04-04'),('1408-01-17','2029-04-05'),('1408-01-18','2029-04-06'),('1408-01-19','2029-04-07'),('1408-01-20','2029-04-08'),('1408-01-21','2029-04-09'),('1408-01-22','2029-04-10'),('1408-01-23','2029-04-11'),('1408-01-24','2029-04-12'),('1408-01-25','2029-04-13'),('1408-01-26','2029-04-14'),('1408-01-27','2029-04-15'),('1408-01-28','2029-04-16'),('1408-01-29','2029-04-17'),('1408-01-30','2029-04-18'),('1408-01-31','2029-04-19'),('1408-02-01','2029-04-20'),('1408-02-02','2029-04-21'),('1408-02-03','2029-04-22'),('1408-02-04','2029-04-23'),('1408-02-05','2029-04-24'),('1408-02-06','2029-04-25'),('1408-02-07','2029-04-26'),('1408-02-08','2029-04-27'),('1408-02-09','2029-04-28'),('1408-02-10','2029-04-29'),('1408-02-11','2029-04-30'),('1408-02-12','2029-05-01'),('1408-02-13','2029-05-02'),('1408-02-14','2029-05-03'),('1408-02-15','2029-05-04'),('1408-02-16','2029-05-05'),('1408-02-17','2029-05-06'),('1408-02-18','2029-05-07'),('1408-02-19','2029-05-08'),('1408-02-20','2029-05-09'),('1408-02-21','2029-05-10'),('1408-02-22','2029-05-11'),('1408-02-23','2029-05-12'),('1408-02-24','2029-05-13'),('1408-02-25','2029-05-14'),('1408-02-26','2029-05-15'),('1408-02-27','2029-05-16'),('1408-02-28','2029-05-17'),('1408-02-29','2029-05-18'),('1408-02-30','2029-05-19'),('1408-02-31','2029-05-20'),('1408-03-01','2029-05-21'),('1408-03-02','2029-05-22'),('1408-03-03','2029-05-23'),('1408-03-04','2029-05-24'),('1408-03-05','2029-05-25'),('1408-03-06','2029-05-26'),('1408-03-07','2029-05-27'),('1408-03-08','2029-05-28'),('1408-03-09','2029-05-29'),('1408-03-10','2029-05-30'),('1408-03-11','2029-05-31'),('1408-03-12','2029-06-01'),('1408-03-13','2029-06-02'),('1408-03-14','2029-06-03'),('1408-03-15','2029-06-04'),('1408-03-16','2029-06-05'),('1408-03-17','2029-06-06'),('1408-03-18','2029-06-07'),('1408-03-19','2029-06-08'),('1408-03-20','2029-06-09'),('1408-03-21','2029-06-10'),('1408-03-22','2029-06-11'),('1408-03-23','2029-06-12'),('1408-03-24','2029-06-13'),('1408-03-25','2029-06-14'),('1408-03-26','2029-06-15'),('1408-03-27','2029-06-16'),('1408-03-28','2029-06-17'),('1408-03-29','2029-06-18'),('1408-03-30','2029-06-19'),('1408-03-31','2029-06-20'),('1408-04-01','2029-06-21'),('1408-04-02','2029-06-22'),('1408-04-03','2029-06-23'),('1408-04-04','2029-06-24'),('1408-04-05','2029-06-25'),('1408-04-06','2029-06-26'),('1408-04-07','2029-06-27'),('1408-04-08','2029-06-28'),('1408-04-09','2029-06-29'),('1408-04-10','2029-06-30'),('1408-04-11','2029-07-01'),('1408-04-12','2029-07-02'),('1408-04-13','2029-07-03'),('1408-04-14','2029-07-04'),('1408-04-15','2029-07-05'),('1408-04-16','2029-07-06'),('1408-04-17','2029-07-07'),('1408-04-18','2029-07-08'),('1408-04-19','2029-07-09'),('1408-04-20','2029-07-10'),('1408-04-21','2029-07-11'),('1408-04-22','2029-07-12'),('1408-04-23','2029-07-13'),('1408-04-24','2029-07-14'),('1408-04-25','2029-07-15'),('1408-04-26','2029-07-16'),('1408-04-27','2029-07-17'),('1408-04-28','2029-07-18'),('1408-04-29','2029-07-19'),('1408-04-30','2029-07-20'),('1408-04-31','2029-07-21'),('1408-05-01','2029-07-22'),('1408-05-02','2029-07-23'),('1408-05-03','2029-07-24'),('1408-05-04','2029-07-25'),('1408-05-05','2029-07-26'),('1408-05-06','2029-07-27'),('1408-05-07','2029-07-28'),('1408-05-08','2029-07-29'),('1408-05-09','2029-07-30'),('1408-05-10','2029-07-31'),('1408-05-11','2029-08-01'),('1408-05-12','2029-08-02'),('1408-05-13','2029-08-03'),('1408-05-14','2029-08-04'),('1408-05-15','2029-08-05'),('1408-05-16','2029-08-06'),('1408-05-17','2029-08-07'),('1408-05-18','2029-08-08'),('1408-05-19','2029-08-09'),('1408-05-20','2029-08-10'),('1408-05-21','2029-08-11'),('1408-05-22','2029-08-12'),('1408-05-23','2029-08-13'),('1408-05-24','2029-08-14'),('1408-05-25','2029-08-15'),('1408-05-26','2029-08-16'),('1408-05-27','2029-08-17'),('1408-05-28','2029-08-18'),('1408-05-29','2029-08-19'),('1408-05-30','2029-08-20'),('1408-05-31','2029-08-21'),('1408-06-01','2029-08-22'),('1408-06-02','2029-08-23'),('1408-06-03','2029-08-24'),('1408-06-04','2029-08-25'),('1408-06-05','2029-08-26'),('1408-06-06','2029-08-27'),('1408-06-07','2029-08-28'),('1408-06-08','2029-08-29'),('1408-06-09','2029-08-30'),('1408-06-10','2029-08-31'),('1408-06-11','2029-09-01'),('1408-06-12','2029-09-02'),('1408-06-13','2029-09-03'),('1408-06-14','2029-09-04'),('1408-06-15','2029-09-05'),('1408-06-16','2029-09-06'),('1408-06-17','2029-09-07'),('1408-06-18','2029-09-08'),('1408-06-19','2029-09-09'),('1408-06-20','2029-09-10'),('1408-06-21','2029-09-11'),('1408-06-22','2029-09-12'),('1408-06-23','2029-09-13'),('1408-06-24','2029-09-14'),('1408-06-25','2029-09-15'),('1408-06-26','2029-09-16'),('1408-06-27','2029-09-17'),('1408-06-28','2029-09-18'),('1408-06-29','2029-09-19'),('1408-06-30','2029-09-20'),('1408-06-31','2029-09-21'),('1408-07-01','2029-09-22'),('1408-07-02','2029-09-23'),('1408-07-03','2029-09-24'),('1408-07-04','2029-09-25'),('1408-07-05','2029-09-26'),('1408-07-06','2029-09-27'),('1408-07-07','2029-09-28'),('1408-07-08','2029-09-29'),('1408-07-09','2029-09-30'),('1408-07-10','2029-10-01'),('1408-07-11','2029-10-02'),('1408-07-12','2029-10-03'),('1408-07-13','2029-10-04'),('1408-07-14','2029-10-05'),('1408-07-15','2029-10-06'),('1408-07-16','2029-10-07'),('1408-07-17','2029-10-08'),('1408-07-18','2029-10-09'),('1408-07-19','2029-10-10'),('1408-07-20','2029-10-11'),('1408-07-21','2029-10-12'),('1408-07-22','2029-10-13'),('1408-07-23','2029-10-14'),('1408-07-24','2029-10-15'),('1408-07-25','2029-10-16'),('1408-07-26','2029-10-17'),('1408-07-27','2029-10-18'),('1408-07-28','2029-10-19'),('1408-07-29','2029-10-20'),('1408-07-30','2029-10-21'),('1408-08-01','2029-10-22'),('1408-08-02','2029-10-23'),('1408-08-03','2029-10-24'),('1408-08-04','2029-10-25'),('1408-08-05','2029-10-26'),('1408-08-06','2029-10-27'),('1408-08-07','2029-10-28'),('1408-08-08','2029-10-29'),('1408-08-09','2029-10-30'),('1408-08-10','2029-10-31'),('1408-08-11','2029-11-01'),('1408-08-12','2029-11-02'),('1408-08-13','2029-11-03'),('1408-08-14','2029-11-04'),('1408-08-15','2029-11-05'),('1408-08-16','2029-11-06'),('1408-08-17','2029-11-07'),('1408-08-18','2029-11-08'),('1408-08-19','2029-11-09'),('1408-08-20','2029-11-10'),('1408-08-21','2029-11-11'),('1408-08-22','2029-11-12'),('1408-08-23','2029-11-13'),('1408-08-24','2029-11-14'),('1408-08-25','2029-11-15'),('1408-08-26','2029-11-16'),('1408-08-27','2029-11-17'),('1408-08-28','2029-11-18'),('1408-08-29','2029-11-19'),('1408-08-30','2029-11-20'),('1408-09-01','2029-11-21'),('1408-09-02','2029-11-22'),('1408-09-03','2029-11-23'),('1408-09-04','2029-11-24'),('1408-09-05','2029-11-25'),('1408-09-06','2029-11-26'),('1408-09-07','2029-11-27'),('1408-09-08','2029-11-28'),('1408-09-09','2029-11-29'),('1408-09-10','2029-11-30'),('1408-09-11','2029-12-01'),('1408-09-12','2029-12-02'),('1408-09-13','2029-12-03'),('1408-09-14','2029-12-04'),('1408-09-15','2029-12-05'),('1408-09-16','2029-12-06'),('1408-09-17','2029-12-07'),('1408-09-18','2029-12-08'),('1408-09-19','2029-12-09'),('1408-09-20','2029-12-10'),('1408-09-21','2029-12-11'),('1408-09-22','2029-12-12'),('1408-09-23','2029-12-13'),('1408-09-24','2029-12-14'),('1408-09-25','2029-12-15'),('1408-09-26','2029-12-16'),('1408-09-27','2029-12-17'),('1408-09-28','2029-12-18'),('1408-09-29','2029-12-19'),('1408-09-30','2029-12-20'),('1408-10-01','2029-12-21'),('1408-10-02','2029-12-22'),('1408-10-03','2029-12-23'),('1408-10-04','2029-12-24'),('1408-10-05','2029-12-25'),('1408-10-06','2029-12-26'),('1408-10-07','2029-12-27'),('1408-10-08','2029-12-28'),('1408-10-09','2029-12-29'),('1408-10-10','2029-12-30'),('1408-10-11','2029-12-31'),('1408-10-12','2030-01-01'),('1408-10-13','2030-01-02'),('1408-10-14','2030-01-03'),('1408-10-15','2030-01-04'),('1408-10-16','2030-01-05'),('1408-10-17','2030-01-06'),('1408-10-18','2030-01-07'),('1408-10-19','2030-01-08'),('1408-10-20','2030-01-09'),('1408-10-21','2030-01-10'),('1408-10-22','2030-01-11'),('1408-10-23','2030-01-12'),('1408-10-24','2030-01-13'),('1408-10-25','2030-01-14'),('1408-10-26','2030-01-15'),('1408-10-27','2030-01-16'),('1408-10-28','2030-01-17'),('1408-10-29','2030-01-18'),('1408-10-30','2030-01-19'),('1408-11-01','2030-01-20'),('1408-11-02','2030-01-21'),('1408-11-03','2030-01-22'),('1408-11-04','2030-01-23'),('1408-11-05','2030-01-24'),('1408-11-06','2030-01-25'),('1408-11-07','2030-01-26'),('1408-11-08','2030-01-27'),('1408-11-09','2030-01-28'),('1408-11-10','2030-01-29'),('1408-11-11','2030-01-30'),('1408-11-12','2030-01-31'),('1408-11-13','2030-02-01'),('1408-11-14','2030-02-02'),('1408-11-15','2030-02-03'),('1408-11-16','2030-02-04'),('1408-11-17','2030-02-05'),('1408-11-18','2030-02-06'),('1408-11-19','2030-02-07'),('1408-11-20','2030-02-08'),('1408-11-21','2030-02-09'),('1408-11-22','2030-02-10'),('1408-11-23','2030-02-11'),('1408-11-24','2030-02-12'),('1408-11-25','2030-02-13'),('1408-11-26','2030-02-14'),('1408-11-27','2030-02-15'),('1408-11-28','2030-02-16'),('1408-11-29','2030-02-17'),('1408-11-30','2030-02-18'),('1408-12-01','2030-02-19'),('1408-12-02','2030-02-20'),('1408-12-03','2030-02-21'),('1408-12-04','2030-02-22'),('1408-12-05','2030-02-23'),('1408-12-06','2030-02-24'),('1408-12-07','2030-02-25'),('1408-12-08','2030-02-26'),('1408-12-09','2030-02-27'),('1408-12-10','2030-02-28'),('1408-12-11','2030-03-01'),('1408-12-12','2030-03-02'),('1408-12-13','2030-03-03'),('1408-12-14','2030-03-04'),('1408-12-15','2030-03-05'),('1408-12-16','2030-03-06'),('1408-12-17','2030-03-07'),('1408-12-18','2030-03-08'),('1408-12-19','2030-03-09'),('1408-12-20','2030-03-10'),('1408-12-21','2030-03-11'),('1408-12-22','2030-03-12'),('1408-12-23','2030-03-13'),('1408-12-24','2030-03-14'),('1408-12-25','2030-03-15'),('1408-12-26','2030-03-16'),('1408-12-27','2030-03-17'),('1408-12-28','2030-03-18'),('1408-12-29','2030-03-19'),('1408-12-30','2030-03-20'),('1409-01-01','2030-03-21'),('1409-01-02','2030-03-22'),('1409-01-03','2030-03-23'),('1409-01-04','2030-03-24'),('1409-01-05','2030-03-25'),('1409-01-06','2030-03-26'),('1409-01-07','2030-03-27'),('1409-01-08','2030-03-28'),('1409-01-09','2030-03-29'),('1409-01-10','2030-03-30'),('1409-01-11','2030-03-31'),('1409-01-12','2030-04-01'),('1409-01-13','2030-04-02'),('1409-01-14','2030-04-03'),('1409-01-15','2030-04-04'),('1409-01-16','2030-04-05'),('1409-01-17','2030-04-06'),('1409-01-18','2030-04-07'),('1409-01-19','2030-04-08'),('1409-01-20','2030-04-09'),('1409-01-21','2030-04-10'),('1409-01-22','2030-04-11'),('1409-01-23','2030-04-12'),('1409-01-24','2030-04-13'),('1409-01-25','2030-04-14'),('1409-01-26','2030-04-15'),('1409-01-27','2030-04-16'),('1409-01-28','2030-04-17'),('1409-01-29','2030-04-18'),('1409-01-30','2030-04-19'),('1409-01-31','2030-04-20'),('1409-02-01','2030-04-21'),('1409-02-02','2030-04-22'),('1409-02-03','2030-04-23'),('1409-02-04','2030-04-24'),('1409-02-05','2030-04-25'),('1409-02-06','2030-04-26'),('1409-02-07','2030-04-27'),('1409-02-08','2030-04-28'),('1409-02-09','2030-04-29'),('1409-02-10','2030-04-30'),('1409-02-11','2030-05-01'),('1409-02-12','2030-05-02'),('1409-02-13','2030-05-03'),('1409-02-14','2030-05-04'),('1409-02-15','2030-05-05'),('1409-02-16','2030-05-06'),('1409-02-17','2030-05-07'),('1409-02-18','2030-05-08'),('1409-02-19','2030-05-09'),('1409-02-20','2030-05-10'),('1409-02-21','2030-05-11'),('1409-02-22','2030-05-12'),('1409-02-23','2030-05-13'),('1409-02-24','2030-05-14'),('1409-02-25','2030-05-15'),('1409-02-26','2030-05-16'),('1409-02-27','2030-05-17'),('1409-02-28','2030-05-18'),('1409-02-29','2030-05-19'),('1409-02-30','2030-05-20'),('1409-02-31','2030-05-21'),('1409-03-01','2030-05-22'),('1409-03-02','2030-05-23'),('1409-03-03','2030-05-24'),('1409-03-04','2030-05-25'),('1409-03-05','2030-05-26'),('1409-03-06','2030-05-27'),('1409-03-07','2030-05-28'),('1409-03-08','2030-05-29'),('1409-03-09','2030-05-30'),('1409-03-10','2030-05-31'),('1409-03-11','2030-06-01'),('1409-03-12','2030-06-02'),('1409-03-13','2030-06-03'),('1409-03-14','2030-06-04'),('1409-03-15','2030-06-05'),('1409-03-16','2030-06-06'),('1409-03-17','2030-06-07'),('1409-03-18','2030-06-08'),('1409-03-19','2030-06-09'),('1409-03-20','2030-06-10'),('1409-03-21','2030-06-11'),('1409-03-22','2030-06-12'),('1409-03-23','2030-06-13'),('1409-03-24','2030-06-14'),('1409-03-25','2030-06-15'),('1409-03-26','2030-06-16'),('1409-03-27','2030-06-17'),('1409-03-28','2030-06-18'),('1409-03-29','2030-06-19'),('1409-03-30','2030-06-20'),('1409-03-31','2030-06-21'),('1409-04-01','2030-06-22'),('1409-04-02','2030-06-23'),('1409-04-03','2030-06-24'),('1409-04-04','2030-06-25'),('1409-04-05','2030-06-26'),('1409-04-06','2030-06-27'),('1409-04-07','2030-06-28'),('1409-04-08','2030-06-29'),('1409-04-09','2030-06-30'),('1409-04-10','2030-07-01'),('1409-04-11','2030-07-02'),('1409-04-12','2030-07-03'),('1409-04-13','2030-07-04'),('1409-04-14','2030-07-05'),('1409-04-15','2030-07-06'),('1409-04-16','2030-07-07'),('1409-04-17','2030-07-08'),('1409-04-18','2030-07-09'),('1409-04-19','2030-07-10'),('1409-04-20','2030-07-11'),('1409-04-21','2030-07-12'),('1409-04-22','2030-07-13'),('1409-04-23','2030-07-14'),('1409-04-24','2030-07-15'),('1409-04-25','2030-07-16'),('1409-04-26','2030-07-17'),('1409-04-27','2030-07-18'),('1409-04-28','2030-07-19'),('1409-04-29','2030-07-20'),('1409-04-30','2030-07-21'),('1409-04-31','2030-07-22'),('1409-05-01','2030-07-23'),('1409-05-02','2030-07-24'),('1409-05-03','2030-07-25'),('1409-05-04','2030-07-26'),('1409-05-05','2030-07-27'),('1409-05-06','2030-07-28'),('1409-05-07','2030-07-29'),('1409-05-08','2030-07-30'),('1409-05-09','2030-07-31'),('1409-05-10','2030-08-01'),('1409-05-11','2030-08-02'),('1409-05-12','2030-08-03'),('1409-05-13','2030-08-04'),('1409-05-14','2030-08-05'),('1409-05-15','2030-08-06'),('1409-05-16','2030-08-07'),('1409-05-17','2030-08-08'),('1409-05-18','2030-08-09'),('1409-05-19','2030-08-10'),('1409-05-20','2030-08-11'),('1409-05-21','2030-08-12'),('1409-05-22','2030-08-13'),('1409-05-23','2030-08-14'),('1409-05-24','2030-08-15'),('1409-05-25','2030-08-16'),('1409-05-26','2030-08-17'),('1409-05-27','2030-08-18'),('1409-05-28','2030-08-19'),('1409-05-29','2030-08-20'),('1409-05-30','2030-08-21'),('1409-05-31','2030-08-22'),('1409-06-01','2030-08-23'),('1409-06-02','2030-08-24'),('1409-06-03','2030-08-25'),('1409-06-04','2030-08-26'),('1409-06-05','2030-08-27'),('1409-06-06','2030-08-28'),('1409-06-07','2030-08-29'),('1409-06-08','2030-08-30'),('1409-06-09','2030-08-31'),('1409-06-10','2030-09-01'),('1409-06-11','2030-09-02'),('1409-06-12','2030-09-03'),('1409-06-13','2030-09-04'),('1409-06-14','2030-09-05'),('1409-06-15','2030-09-06'),('1409-06-16','2030-09-07'),('1409-06-17','2030-09-08'),('1409-06-18','2030-09-09'),('1409-06-19','2030-09-10'),('1409-06-20','2030-09-11'),('1409-06-21','2030-09-12'),('1409-06-22','2030-09-13'),('1409-06-23','2030-09-14'),('1409-06-24','2030-09-15'),('1409-06-25','2030-09-16'),('1409-06-26','2030-09-17'),('1409-06-27','2030-09-18'),('1409-06-28','2030-09-19'),('1409-06-29','2030-09-20'),('1409-06-30','2030-09-21'),('1409-06-31','2030-09-22'),('1409-07-01','2030-09-23'),('1409-07-02','2030-09-24'),('1409-07-03','2030-09-25'),('1409-07-04','2030-09-26'),('1409-07-05','2030-09-27'),('1409-07-06','2030-09-28'),('1409-07-07','2030-09-29'),('1409-07-08','2030-09-30'),('1409-07-09','2030-10-01'),('1409-07-10','2030-10-02'),('1409-07-11','2030-10-03'),('1409-07-12','2030-10-04'),('1409-07-13','2030-10-05'),('1409-07-14','2030-10-06'),('1409-07-15','2030-10-07'),('1409-07-16','2030-10-08'),('1409-07-17','2030-10-09'),('1409-07-18','2030-10-10'),('1409-07-19','2030-10-11'),('1409-07-20','2030-10-12'),('1409-07-21','2030-10-13'),('1409-07-22','2030-10-14'),('1409-07-23','2030-10-15'),('1409-07-24','2030-10-16'),('1409-07-25','2030-10-17'),('1409-07-26','2030-10-18'),('1409-07-27','2030-10-19'),('1409-07-28','2030-10-20'),('1409-07-29','2030-10-21'),('1409-07-30','2030-10-22'),('1409-08-01','2030-10-23'),('1409-08-02','2030-10-24'),('1409-08-03','2030-10-25'),('1409-08-04','2030-10-26'),('1409-08-05','2030-10-27'),('1409-08-06','2030-10-28'),('1409-08-07','2030-10-29'),('1409-08-08','2030-10-30'),('1409-08-09','2030-10-31'),('1409-08-10','2030-11-01'),('1409-08-11','2030-11-02'),('1409-08-12','2030-11-03'),('1409-08-13','2030-11-04'),('1409-08-14','2030-11-05'),('1409-08-15','2030-11-06'),('1409-08-16','2030-11-07'),('1409-08-17','2030-11-08'),('1409-08-18','2030-11-09'),('1409-08-19','2030-11-10'),('1409-08-20','2030-11-11'),('1409-08-21','2030-11-12'),('1409-08-22','2030-11-13'),('1409-08-23','2030-11-14'),('1409-08-24','2030-11-15'),('1409-08-25','2030-11-16'),('1409-08-26','2030-11-17'),('1409-08-27','2030-11-18'),('1409-08-28','2030-11-19'),('1409-08-29','2030-11-20'),('1409-08-30','2030-11-21'),('1409-09-01','2030-11-22'),('1409-09-02','2030-11-23'),('1409-09-03','2030-11-24'),('1409-09-04','2030-11-25'),('1409-09-05','2030-11-26'),('1409-09-06','2030-11-27'),('1409-09-07','2030-11-28'),('1409-09-08','2030-11-29'),('1409-09-09','2030-11-30'),('1409-09-10','2030-12-01'),('1409-09-11','2030-12-02'),('1409-09-12','2030-12-03'),('1409-09-13','2030-12-04'),('1409-09-14','2030-12-05'),('1409-09-15','2030-12-06'),('1409-09-16','2030-12-07'),('1409-09-17','2030-12-08'),('1409-09-18','2030-12-09'),('1409-09-19','2030-12-10'),('1409-09-20','2030-12-11'),('1409-09-21','2030-12-12'),('1409-09-22','2030-12-13'),('1409-09-23','2030-12-14'),('1409-09-24','2030-12-15'),('1409-09-25','2030-12-16'),('1409-09-26','2030-12-17'),('1409-09-27','2030-12-18'),('1409-09-28','2030-12-19'),('1409-09-29','2030-12-20'),('1409-09-30','2030-12-21'),('1409-10-01','2030-12-22'),('1409-10-02','2030-12-23'),('1409-10-03','2030-12-24'),('1409-10-04','2030-12-25'),('1409-10-05','2030-12-26'),('1409-10-06','2030-12-27'),('1409-10-07','2030-12-28'),('1409-10-08','2030-12-29'),('1409-10-09','2030-12-30'),('1409-10-10','2030-12-31');

CREATE FUNCTION rewards.resolve_archive_date(p_date text) RETURNS date LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $cal$
DECLARE d date; BEGIN SELECT gregorian_date INTO d FROM rewards.persian_calendar WHERE archive_date=p_date; IF NOT FOUND THEN RAISE EXCEPTION 'Invalid or unsupported Persian date'; END IF; RETURN d; END; $cal$;

REVOKE ALL ON FUNCTION rewards.resolve_archive_date(text) FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE rewards.daily_review_queue (
 report_id uuid NOT NULL, normalized_id text NOT NULL, activity_date date NOT NULL,
 reason text NOT NULL, created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(report_id,normalized_id,activity_date));

ALTER TABLE rewards.daily_review_queue ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON rewards.daily_review_queue FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.queue_daily_review(p_report uuid,p_id text,p_day date,p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $queue$
BEGIN
 IF p_id IS NULL OR btrim(p_id)='' OR p_reason IS NULL OR btrim(p_reason)='' THEN RAISE EXCEPTION 'Invalid review'; END IF;
 INSERT INTO rewards.daily_review_queue(report_id,normalized_id,activity_date,reason)
 VALUES(p_report,lower(btrim(p_id)),p_day,p_reason) ON CONFLICT DO NOTHING;
END; $queue$;

REVOKE ALL ON FUNCTION rewards.queue_daily_review(uuid,text,date,text) FROM PUBLIC,anon,authenticated,service_role;

ALTER TABLE rewards.daily_review_queue ADD COLUMN status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','resolved','rejected')), ADD COLUMN reviewed_by uuid, ADD COLUMN reviewed_at timestamptz, ADD COLUMN resolution_reason text;

ALTER TABLE rewards.daily_review_queue ADD CHECK ((status='pending' AND reviewed_by IS NULL AND reviewed_at IS NULL AND resolution_reason IS NULL) OR (status<>'pending' AND reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL AND btrim(resolution_reason)<>'' AND resolution_reason IS NOT NULL));

CREATE FUNCTION rewards.resolve_daily_review(p_report uuid,p_id text,p_day date,p_actor uuid,p_status text,p_reason text) RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $resolve$
BEGIN
PERFORM rewards.require_manager_permission(p_actor,'activity.review');
IF p_status NOT IN ('resolved','rejected') OR p_status IS NULL OR p_reason IS NULL OR btrim(p_reason)='' THEN RAISE EXCEPTION 'Invalid resolution'; END IF;
UPDATE rewards.daily_review_queue SET status=p_status,reviewed_by=p_actor,reviewed_at=clock_timestamp(),resolution_reason=p_reason WHERE report_id=p_report AND normalized_id=lower(btrim(p_id)) AND activity_date=p_day AND status='pending';
IF NOT FOUND THEN RAISE EXCEPTION 'Pending review missing'; END IF;
INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(p_actor,'daily_review_'||p_status,'daily_report',p_report,p_reason,jsonb_build_object('id',lower(btrim(p_id)),'day',p_day));
END; $resolve$;

REVOKE ALL ON FUNCTION rewards.resolve_daily_review(uuid,text,date,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE rewards.trusted_report_sources(bot_id bigint NOT NULL,sender_id bigint NOT NULL,enabled boolean NOT NULL DEFAULT false,PRIMARY KEY(bot_id,sender_id));

ALTER TABLE rewards.trusted_report_sources ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON rewards.trusted_report_sources FROM PUBLIC,anon,authenticated,service_role;

-- Trust only source pairs already recorded by the existing authenticated Receiver.
-- Do not read, print, or copy Telegram identifiers outside the private database.
INSERT INTO rewards.trusted_report_sources(bot_id,sender_id,enabled)
SELECT DISTINCT source_bot_id,sender_telegram_id,true
  FROM public.plato_land_active_ids_reports
 WHERE source_bot_id IS NOT NULL AND sender_telegram_id IS NOT NULL;

CREATE FUNCTION rewards.validate_report_source(p_report uuid) RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $source$
DECLARE r public.plato_land_active_ids_reports%ROWTYPE;
BEGIN
SELECT * INTO r FROM public.plato_land_active_ids_reports WHERE id=p_report FOR SHARE;
IF NOT FOUND OR r.source_bot_id IS NULL OR r.sender_telegram_id IS NULL OR r.telegram_update_id IS NULL OR r.received_at IS NULL THEN RAISE EXCEPTION 'Missing provenance'; END IF;
PERFORM 1 FROM rewards.trusted_report_sources WHERE bot_id=r.source_bot_id AND sender_id=r.sender_telegram_id AND enabled FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Untrusted source'; END IF;
IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports x WHERE x.id<>r.id AND x.source_bot_id=r.source_bot_id AND x.telegram_update_id=r.telegram_update_id) THEN RAISE EXCEPTION 'Duplicate source update'; END IF;
END; $source$;

REVOKE ALL ON FUNCTION rewards.validate_report_source(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE rewards.daily_identity_claims(normalized_id text NOT NULL,activity_date date NOT NULL,player_id uuid NOT NULL REFERENCES rewards.players,PRIMARY KEY(normalized_id,activity_date));

ALTER TABLE rewards.daily_identity_claims ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON rewards.daily_identity_claims FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.claim_daily_identity(p_id text,p_day date,p_player uuid) RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $claim$
BEGIN
INSERT INTO rewards.daily_identity_claims VALUES(lower(btrim(p_id)),p_day,p_player) ON CONFLICT DO NOTHING;
PERFORM 1 FROM rewards.daily_identity_claims WHERE normalized_id=lower(btrim(p_id)) AND activity_date=p_day AND player_id=p_player FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Conflicting daily owner'; END IF;
END; $claim$;

REVOKE ALL ON FUNCTION rewards.claim_daily_identity(text,date,uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.ingest_daily_candidate(p_id text,p_day date,p_source text) RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $daily$
DECLARE a timestamptz; b timestamptz; p uuid; n integer;
BEGIN
IF p_day IS NULL OR p_id IS NULL OR btrim(p_id)='' OR p_source IS NULL OR btrim(p_source)='' THEN RAISE EXCEPTION 'Invalid input'; END IF;
a:=p_day::timestamp AT TIME ZONE 'Asia/Tehran'; b:=(p_day+1)::timestamp AT TIME ZONE 'Asia/Tehran';
IF b>now() THEN RETURN 'review'; END IF;
LOCK TABLE rewards.identity_links IN SHARE MODE;
SELECT count(*) INTO n FROM rewards.identity_links l WHERE l.normalized_id=lower(btrim(p_id)) AND l.valid_from<b AND (l.valid_until IS NULL OR l.valid_until>a);
IF n<>1 THEN RETURN 'review'; END IF;
SELECT l.player_id INTO p FROM rewards.identity_links l JOIN rewards.auth_account_projection u ON u.id=l.auth_user_id AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp()) JOIN rewards.players m ON m.id=l.player_id WHERE l.normalized_id=lower(btrim(p_id)) AND l.valid_from<=a AND (l.valid_until IS NULL OR l.valid_until>=b) AND l.verified_at<=a AND u.created_at<=a AND m.status='active';
IF NOT FOUND THEN RETURN 'review'; END IF;
PERFORM rewards.claim_daily_identity(p_id,p_day,p);
INSERT INTO rewards.activity_events(player_id,event_type,event_key,activity_date,source_ref,status) VALUES(p,'daily_activity',p_day::text,p_day,p_source,'eligible') ON CONFLICT DO NOTHING;
IF FOUND THEN RETURN 'eligible'; ELSE RETURN 'duplicate'; END IF;
END; $daily$;

REVOKE ALL ON FUNCTION rewards.ingest_daily_candidate(text,date,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.approve_review_event(p_report uuid,p_id text,p_day date,p_actor uuid,p_player uuid,p_evidence text) RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $approval$
DECLARE a timestamptz; b timestamptz; e uuid;
BEGIN
PERFORM rewards.require_manager_permission(p_actor,'activity.review');
IF p_evidence IS NULL OR btrim(p_evidence)='' OR p_day IS NULL THEN RAISE EXCEPTION 'Evidence required'; END IF;
PERFORM rewards.validate_report_source(p_report);
IF p_day IS DISTINCT FROM (SELECT rewards.resolve_archive_date(archive_date) FROM public.plato_land_active_ids_reports WHERE id=p_report) THEN RAISE EXCEPTION 'Date mismatch'; END IF;
a:=p_day::timestamp AT TIME ZONE 'Asia/Tehran'; b:=(p_day+1)::timestamp AT TIME ZONE 'Asia/Tehran';
IF b>now() THEN RAISE EXCEPTION 'Day incomplete'; END IF;
PERFORM 1 FROM rewards.daily_review_queue WHERE report_id=p_report AND normalized_id=lower(btrim(p_id)) AND activity_date=p_day AND status='pending' FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Pending review missing'; END IF;
PERFORM 1 FROM public.plato_land_active_ids_reports r WHERE r.id=p_report AND EXISTS(SELECT 1 FROM unnest(r.plato_ids) x WHERE lower(btrim(x))=lower(btrim(p_id))) FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Source missing'; END IF;
LOCK TABLE rewards.identity_links IN SHARE MODE;
PERFORM 1 FROM rewards.identity_links l JOIN rewards.auth_account_projection u ON u.id=l.auth_user_id AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp()) JOIN rewards.players m ON m.id=l.player_id WHERE l.player_id=p_player AND l.normalized_id=lower(btrim(p_id)) AND l.valid_from<b AND (l.valid_until IS NULL OR l.valid_until>a) AND l.verified_at<b AND u.created_at<b AND m.status='active';
IF NOT FOUND THEN RAISE EXCEPTION 'Historical ownership missing'; END IF;
PERFORM rewards.claim_daily_identity(p_id,p_day,p_player);
INSERT INTO rewards.activity_events(player_id,event_type,event_key,activity_date,source_ref,status) VALUES(p_player,'daily_activity',p_day::text,p_day,p_report::text,'eligible') ON CONFLICT DO NOTHING RETURNING id INTO e;
IF e IS NULL THEN SELECT id INTO e FROM rewards.activity_events WHERE player_id=p_player AND event_type='daily_activity' AND activity_date=p_day AND status='eligible'; END IF;
IF e IS NULL THEN RAISE EXCEPTION 'Existing event requires review'; END IF;
PERFORM rewards.resolve_daily_review(p_report,p_id,p_day,p_actor,'resolved',p_evidence);
INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(p_actor,'daily_review_event','activity_event',e,p_evidence,jsonb_build_object('report',p_report,'player',p_player));
RETURN e;
END; $approval$;

REVOKE ALL ON FUNCTION rewards.approve_review_event(uuid,text,date,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.process_daily_report(p_report uuid,p_day date,p_verified_archive_date text) RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $report$
DECLARE r public.plato_land_active_ids_reports%ROWTYPE; x text; outcome text; n integer:=0;
BEGIN
PERFORM rewards.validate_report_source(p_report);
SELECT * INTO r FROM public.plato_land_active_ids_reports WHERE id=p_report FOR SHARE;
IF NOT FOUND OR p_day IS NULL OR r.archive_date IS DISTINCT FROM p_verified_archive_date OR r.archive_date IS NULL OR r.plato_ids IS NULL OR r.declared_count IS DISTINCT FROM cardinality(r.plato_ids) OR EXISTS(SELECT 1 FROM unnest(r.plato_ids) z WHERE z IS NULL OR btrim(z)='') OR (SELECT count(DISTINCT lower(btrim(z))) FROM unnest(r.plato_ids) z)<>r.declared_count THEN RAISE EXCEPTION 'Invalid report'; END IF;
IF p_day IS DISTINCT FROM rewards.resolve_archive_date(r.archive_date) THEN RAISE EXCEPTION 'Date mismatch'; END IF;
IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports t WHERE t.archive_date=r.archive_date AND t.id<>r.id AND ARRAY(SELECT lower(btrim(z)) FROM unnest(t.plato_ids) z ORDER BY 1) IS DISTINCT FROM ARRAY(SELECT lower(btrim(z)) FROM unnest(r.plato_ids) z ORDER BY 1)) THEN RAISE EXCEPTION 'Conflicting reports'; END IF;
FOREACH x IN ARRAY r.plato_ids LOOP
outcome:=rewards.ingest_daily_candidate(x,p_day,p_report::text);
IF outcome='review' THEN PERFORM rewards.queue_daily_review(p_report,x,p_day,'Eligibility unresolved'); ELSIF outcome='eligible' THEN n:=n+1; END IF;
END LOOP;
RETURN n;
END; $report$;

REVOKE ALL ON FUNCTION rewards.process_daily_report(uuid,date,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.cap_remaining(p_player uuid,p_rule uuid,p_start date,p_end date,p_cap bigint) RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $cap$
DECLARE used numeric;
BEGIN
IF p_start IS NULL OR p_end IS NULL OR p_end<=p_start OR p_cap IS NULL OR p_cap<0 THEN RAISE EXCEPTION 'Invalid cap period'; END IF;
PERFORM 1 FROM rewards.wallets WHERE player_id=p_player FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Missing wallet'; END IF;
SELECT coalesce(sum(t.delta_earned),0) INTO used FROM rewards.point_transactions t JOIN rewards.scoring_rule_versions v ON v.id=t.rule_version_id JOIN rewards.activity_events e ON e.id=t.event_id WHERE t.player_id=p_player AND v.rule_id=p_rule AND e.activity_date>=p_start AND e.activity_date<p_end AND t.delta_earned>0;
RETURN greatest(0,p_cap-used)::bigint;
END; $cap$;

REVOKE ALL ON FUNCTION rewards.cap_remaining(uuid,uuid,date,date,bigint) FROM PUBLIC,anon,authenticated,service_role;

ALTER TABLE rewards.scoring_rule_versions ADD COLUMN daily_cap bigint CHECK(daily_cap>=0), ADD COLUMN weekly_cap bigint CHECK(weekly_cap>=0), ADD COLUMN monthly_cap bigint CHECK(monthly_cap>=0);

CREATE FUNCTION rewards.limit_daily_award(p_player uuid,p_version uuid,p_day date) RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $limit$
DECLARE v rewards.scoring_rule_versions%ROWTYPE; n bigint; w date; m date; z date;
BEGIN
SELECT * INTO v FROM rewards.scoring_rule_versions WHERE id=p_version FOR SHARE;
IF NOT FOUND OR p_day IS NULL OR v.cap IS NOT NULL THEN RAISE EXCEPTION 'Invalid or legacy cap configuration'; END IF;
PERFORM 1 FROM rewards.wallets WHERE player_id=p_player FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Missing wallet'; END IF;
n:=v.points;
IF v.daily_cap IS NOT NULL THEN n:=least(n,rewards.cap_remaining(p_player,v.rule_id,p_day,p_day+1,v.daily_cap)); END IF;
IF v.weekly_cap IS NOT NULL THEN w:=p_day-((extract(dow FROM p_day)::integer+1)%7); n:=least(n,rewards.cap_remaining(p_player,v.rule_id,w,w+7,v.weekly_cap)); END IF;
IF v.monthly_cap IS NOT NULL THEN
SELECT a.gregorian_date INTO m FROM rewards.persian_calendar c JOIN rewards.persian_calendar a ON left(a.archive_date,7)=left(c.archive_date,7) AND right(a.archive_date,2)='01' WHERE c.gregorian_date=p_day;
SELECT min(gregorian_date) INTO z FROM rewards.persian_calendar WHERE gregorian_date>m AND right(archive_date,2)='01';
IF m IS NULL OR z IS NULL THEN RAISE EXCEPTION 'Calendar coverage missing'; END IF;
n:=least(n,rewards.cap_remaining(p_player,v.rule_id,m,z,v.monthly_cap)); END IF;
RETURN n;
END; $limit$;

REVOKE ALL ON FUNCTION rewards.limit_daily_award(uuid,uuid,date) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.guard_late_daily(p_player uuid,p_day date) RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $late$
BEGIN
PERFORM 1 FROM rewards.wallets WHERE player_id=p_player FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Missing wallet'; END IF;
IF EXISTS(SELECT 1 FROM rewards.point_transactions t JOIN rewards.activity_events e ON e.id=t.event_id WHERE t.player_id=p_player AND e.event_type='daily_activity' AND e.activity_date>p_day AND t.operation_key LIKE 'daily-award:%') THEN RAISE EXCEPTION 'Late event requires review'; END IF;
END; $late$;

REVOKE ALL ON FUNCTION rewards.guard_late_daily(uuid,date) FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE rewards.late_event_reviews(event_id uuid PRIMARY KEY REFERENCES rewards.activity_events,created_at timestamptz NOT NULL DEFAULT now(),reason text NOT NULL);

ALTER TABLE rewards.late_event_reviews ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON rewards.late_event_reviews FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.award_daily_candidate(p_event uuid) RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $award$
DECLARE e rewards.activity_events%ROWTYPE; v rewards.scoring_rule_versions%ROWTYPE; a timestamptz; b timestamptz; n bigint; k text; mode_now text;
BEGIN
SELECT mode INTO mode_now FROM rewards.system_settings WHERE id=1 FOR SHARE;
IF mode_now IS DISTINCT FROM 'active' THEN RETURN 0; END IF;
SELECT * INTO e FROM rewards.activity_events WHERE id=p_event AND event_type='daily_activity' AND status='eligible' FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Invalid event'; END IF;
PERFORM 1 FROM rewards.players WHERE id=e.player_id AND status='active' FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Inactive player'; END IF;
PERFORM 1 FROM rewards.wallets WHERE player_id=e.player_id FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Missing wallet'; END IF;
k:='daily-award:'||e.id;
IF EXISTS(SELECT 1 FROM rewards.point_transactions WHERE operation_key=k OR (event_id=e.id AND delta_earned>0)) THEN RETURN 0; END IF;
a:=e.activity_date::timestamp AT TIME ZONE 'Asia/Tehran'; b:=(e.activity_date+1)::timestamp AT TIME ZONE 'Asia/Tehran';
IF b>now() THEN RAISE EXCEPTION 'Day incomplete'; END IF;
SELECT rv.* INTO v FROM rewards.scoring_rule_versions rv JOIN rewards.scoring_rules r ON r.id=rv.rule_id WHERE r.enabled AND r.rule_key='daily_activity' AND rv.effective_from<=a AND (rv.effective_until IS NULL OR rv.effective_until>=b) FOR SHARE OF rv,r;
IF NOT FOUND OR v.frequency<>'daily' OR v.conditions<>'{}'::jsonb THEN RAISE EXCEPTION 'Rule requires review'; END IF;
BEGIN
PERFORM rewards.guard_late_daily(e.player_id,e.activity_date);
EXCEPTION WHEN raise_exception THEN
IF SQLERRM<>'Late event requires review' THEN RAISE; END IF;
INSERT INTO rewards.late_event_reviews(event_id,reason) VALUES(e.id,'Late event requires review') ON CONFLICT DO NOTHING;
RETURN 0;
END;
n:=rewards.limit_daily_award(e.player_id,v.id,e.activity_date);
PERFORM rewards.post_delta(e.player_id,k,n,n,0,0,'Daily activity award',NULL,e.id,v.id);
RETURN n;
END; $award$;

REVOKE ALL ON FUNCTION rewards.award_daily_candidate(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION rewards.reserve_reward(p_player uuid,p_reward uuid,p_budget uuid,p_key text,p_actor uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE r rewards.reward_catalog%ROWTYPE; b rewards.reward_budgets%ROWTYPE; q rewards.reward_requests%ROWTYPE; used numeric; n bigint; rid uuid;
BEGIN
 IF p_key IS NULL OR btrim(p_key)='' OR p_actor IS NULL OR rewards.current_actor() IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'Missing operation identity'; END IF;
 PERFORM 1 FROM rewards.identity_links l JOIN rewards.auth_account_projection u ON u.id=l.auth_user_id AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp()) WHERE l.player_id=p_player AND l.auth_user_id=p_actor AND l.valid_until IS NULL AND l.valid_from<=now() AND l.verified_at<=now() FOR SHARE OF l;
 IF NOT FOUND THEN RAISE EXCEPTION 'Account ownership required'; END IF;
 PERFORM 1 FROM rewards.system_settings WHERE id=1 AND mode='active' FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Club not active'; END IF;
 PERFORM 1 FROM rewards.players WHERE id=p_player AND status='active' FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Member not active'; END IF;
 PERFORM 1 FROM rewards.identity_links WHERE player_id=p_player AND valid_until IS NULL AND valid_from<=now() AND verified_at<=now() FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Identity not verified'; END IF;
 PERFORM 1 FROM rewards.wallets WHERE player_id=p_player FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Wallet missing'; END IF;
 SELECT * INTO q FROM rewards.reward_requests WHERE request_key=p_key;
 IF FOUND THEN
  IF ROW(q.player_id,q.reward_id,q.budget_id) IS DISTINCT FROM ROW(p_player,p_reward,p_budget) THEN RAISE EXCEPTION 'Request key conflict'; END IF;
  RETURN q.id;
 END IF;
 SELECT * INTO r FROM rewards.reward_catalog WHERE id=p_reward FOR UPDATE;
 IF NOT FOUND OR NOT r.enabled OR (r.starts_at IS NOT NULL AND now()<r.starts_at) OR (r.ends_at IS NOT NULL AND now()>=r.ends_at) THEN RAISE EXCEPTION 'Reward unavailable'; END IF;
 SELECT count(*) INTO n FROM rewards.reward_requests WHERE reward_id=p_reward AND status IN ('pending','approved','delivered');
 IF n>=r.stock_total THEN RAISE EXCEPTION 'Out of stock'; END IF;
 SELECT count(*) INTO n FROM rewards.reward_requests WHERE reward_id=p_reward AND player_id=p_player AND status IN ('pending','approved','delivered');
 IF r.per_player_limit IS NOT NULL AND n>=r.per_player_limit THEN RAISE EXCEPTION 'Player limit'; END IF;
 -- Fail closed until a priced reward and explicit budget are supplied.
 SELECT * INTO b FROM rewards.reward_budgets WHERE id=p_budget FOR UPDATE;
 IF NOT FOUND OR r.unit_cost IS NULL OR b.currency IS DISTINCT FROM r.currency THEN RAISE EXCEPTION 'Budget configuration missing'; END IF;
 -- v0.9: do not accept arbitrary historical/future budget periods.
 IF NOT EXISTS(SELECT 1 FROM rewards.persian_calendar c JOIN rewards.persian_calendar m ON left(m.archive_date,7)=left(c.archive_date,7) AND right(m.archive_date,2)='01' JOIN rewards.persian_calendar n ON n.gregorian_date=(SELECT min(k.gregorian_date) FROM rewards.persian_calendar k WHERE k.gregorian_date>m.gregorian_date AND right(k.archive_date,2)='01') WHERE c.gregorian_date=(now() AT TIME ZONE 'Asia/Tehran')::date AND b.period_start=m.gregorian_date AND b.period_end=n.gregorian_date) THEN RAISE EXCEPTION 'Invalid current Persian budget period'; END IF;
 SELECT coalesce(sum(cost_snapshot),0) INTO used FROM rewards.reward_requests WHERE budget_id=p_budget AND status IN ('pending','approved','delivered');
 IF used+r.unit_cost>b.limit_amount THEN RAISE EXCEPTION 'Budget exceeded'; END IF;
 INSERT INTO rewards.reward_requests(player_id,reward_id,status,points_snapshot,cost_snapshot,budget_id,request_key)
 VALUES(p_player,p_reward,'pending',r.points_required,r.unit_cost,p_budget,p_key) RETURNING id INTO rid;
 PERFORM rewards.post_delta(p_player,'reward:reserve:'||rid,0,-r.points_required,r.points_required,0,'Reward reservation',p_actor,NULL,NULL);
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(p_actor,'reserve','reward_request',rid,'Reward reservation');
 RETURN rid;
END; $$;

CREATE OR REPLACE FUNCTION rewards.require_manager_permission(p_actor uuid,p_permission text)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF p_actor IS NULL OR coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'Actor mismatch'; END IF;
 PERFORM 1 WHERE rewards.session_account_exists(p_actor);
 IF NOT FOUND THEN RAISE EXCEPTION 'Account missing'; END IF;
 PERFORM 1 FROM rewards.manager_permissions WHERE auth_user_id=p_actor AND permission_key=p_permission AND revoked_at IS NULL AND granted_at<=clock_timestamp() FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Permission denied'; END IF;
END; $$;

-- v0.4: internal reservation prototype. Explicit budget period supplied by trusted caller;
-- calendar/timezone, cross-period accounting and authorization remain unapproved.
CREATE OR REPLACE FUNCTION rewards.reserve_reward(p_player uuid,p_reward uuid,p_budget uuid,p_key text,p_actor uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE r rewards.reward_catalog%ROWTYPE; b rewards.reward_budgets%ROWTYPE; q rewards.reward_requests%ROWTYPE; used numeric; n bigint; rid uuid;
BEGIN
 IF p_key IS NULL OR btrim(p_key)='' OR p_actor IS NULL OR coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'Missing operation identity'; END IF;
 PERFORM 1 FROM rewards.identity_links l  WHERE rewards.session_account_exists(p_actor) AND l.player_id=p_player AND l.auth_user_id=p_actor AND l.valid_until IS NULL AND l.valid_from<=now() AND l.verified_at<=now() FOR SHARE OF l;
 IF NOT FOUND THEN RAISE EXCEPTION 'Account ownership required'; END IF;
 PERFORM 1 FROM rewards.system_settings WHERE id=1 AND mode='active' FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Club not active'; END IF;
 PERFORM 1 FROM rewards.players WHERE id=p_player AND status='active' FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Member not active'; END IF;
 PERFORM 1 FROM rewards.identity_links WHERE player_id=p_player AND valid_until IS NULL AND valid_from<=now() AND verified_at<=now() FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Identity not verified'; END IF;
 PERFORM 1 FROM rewards.wallets WHERE player_id=p_player FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Wallet missing'; END IF;
 SELECT * INTO q FROM rewards.reward_requests WHERE request_key=p_key;
 IF FOUND THEN
  IF ROW(q.player_id,q.reward_id,q.budget_id) IS DISTINCT FROM ROW(p_player,p_reward,p_budget) THEN RAISE EXCEPTION 'Request key conflict'; END IF;
  RETURN q.id;
 END IF;
 SELECT * INTO r FROM rewards.reward_catalog WHERE id=p_reward FOR UPDATE;
 IF NOT FOUND OR NOT r.enabled OR (r.starts_at IS NOT NULL AND now()<r.starts_at) OR (r.ends_at IS NOT NULL AND now()>=r.ends_at) THEN RAISE EXCEPTION 'Reward unavailable'; END IF;
 SELECT count(*) INTO n FROM rewards.reward_requests WHERE reward_id=p_reward AND status IN ('pending','approved','delivered');
 IF n>=r.stock_total THEN RAISE EXCEPTION 'Out of stock'; END IF;
 SELECT count(*) INTO n FROM rewards.reward_requests WHERE reward_id=p_reward AND player_id=p_player AND status IN ('pending','approved','delivered');
 IF r.per_player_limit IS NOT NULL AND n>=r.per_player_limit THEN RAISE EXCEPTION 'Player limit'; END IF;
 -- Fail closed until a priced reward and explicit budget are supplied.
 SELECT * INTO b FROM rewards.reward_budgets WHERE id=p_budget FOR UPDATE;
 IF NOT FOUND OR r.unit_cost IS NULL OR b.currency IS DISTINCT FROM r.currency THEN RAISE EXCEPTION 'Budget configuration missing'; END IF;
 -- v0.9: do not accept arbitrary historical/future budget periods.
 IF NOT EXISTS(SELECT 1 FROM rewards.persian_calendar c JOIN rewards.persian_calendar m ON left(m.archive_date,7)=left(c.archive_date,7) AND right(m.archive_date,2)='01' JOIN rewards.persian_calendar n ON n.gregorian_date=(SELECT min(k.gregorian_date) FROM rewards.persian_calendar k WHERE k.gregorian_date>m.gregorian_date AND right(k.archive_date,2)='01') WHERE c.gregorian_date=(now() AT TIME ZONE 'Asia/Tehran')::date AND b.period_start=m.gregorian_date AND b.period_end=n.gregorian_date) THEN RAISE EXCEPTION 'Invalid current Persian budget period'; END IF;
 SELECT coalesce(sum(cost_snapshot),0) INTO used FROM rewards.reward_requests WHERE budget_id=p_budget AND status IN ('pending','approved','delivered');
 IF used+r.unit_cost>b.limit_amount THEN RAISE EXCEPTION 'Budget exceeded'; END IF;
 INSERT INTO rewards.reward_requests(player_id,reward_id,status,points_snapshot,cost_snapshot,budget_id,request_key)
 VALUES(p_player,p_reward,'pending',r.points_required,r.unit_cost,p_budget,p_key) RETURNING id INTO rid;
 PERFORM rewards.post_delta(p_player,'reward:reserve:'||rid,0,-r.points_required,r.points_required,0,'Reward reservation',p_actor,NULL,NULL);
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(p_actor,'reserve','reward_request',rid,'Reward reservation');
 RETURN rid;
END; $$;

CREATE FUNCTION public.rewards_my_wallet() RETURNS TABLE(lifetime_earned bigint,available bigint,reserved bigint,spent bigint) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $api$
DECLARE actor uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
BEGIN
IF actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
RETURN QUERY SELECT w.lifetime_earned,w.available,w.reserved,w.spent FROM rewards.wallets w JOIN rewards.players p ON p.id=w.player_id WHERE p.status='active' AND EXISTS(SELECT 1 FROM rewards.identity_links l WHERE l.player_id=p.id AND l.auth_user_id=actor AND l.valid_from<=clock_timestamp() AND l.verified_at<=clock_timestamp() AND (l.valid_until IS NULL OR l.valid_until>clock_timestamp()));
END; $api$;

REVOKE ALL ON FUNCTION public.rewards_my_wallet() FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_my_wallet() TO authenticated;

CREATE FUNCTION public.rewards_my_history(p_limit integer DEFAULT 50,p_offset integer DEFAULT 0) RETURNS TABLE(transaction_id uuid,earned bigint,available_change bigint,reserved_change bigint,spent_change bigint,created_at timestamptz) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $api$
DECLARE actor uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
BEGIN
IF actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000 THEN RAISE EXCEPTION 'Invalid pagination'; END IF;
RETURN QUERY SELECT t.id,t.delta_earned,t.delta_available,t.delta_reserved,t.delta_spent,t.created_at FROM rewards.point_transactions t WHERE EXISTS(SELECT 1 FROM rewards.identity_links l WHERE l.player_id=t.player_id AND l.auth_user_id=actor AND l.valid_from<=clock_timestamp() AND l.verified_at<=clock_timestamp() AND (l.valid_until IS NULL OR l.valid_until>clock_timestamp())) ORDER BY t.created_at DESC,t.id DESC LIMIT p_limit OFFSET p_offset;
END; $api$;

REVOKE ALL ON FUNCTION public.rewards_my_history(integer,integer) FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_my_history(integer,integer) TO authenticated;

CREATE FUNCTION public.rewards_my_requests(p_limit integer DEFAULT 50,p_offset integer DEFAULT 0) RETURNS TABLE(request_id uuid,reward_name text,status text,points bigint,created_at timestamptz,delivered_at timestamptz) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $api$
DECLARE actor uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
BEGIN
IF actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000 THEN RAISE EXCEPTION 'Invalid pagination'; END IF;
RETURN QUERY SELECT r.id,c.name,r.status,r.points_snapshot,r.created_at,r.delivered_at FROM rewards.reward_requests r JOIN rewards.reward_catalog c ON c.id=r.reward_id WHERE EXISTS(SELECT 1 FROM rewards.identity_links l WHERE l.player_id=r.player_id AND l.auth_user_id=actor AND l.valid_from<=clock_timestamp() AND l.verified_at<=clock_timestamp() AND (l.valid_until IS NULL OR l.valid_until>clock_timestamp())) ORDER BY r.created_at DESC,r.id DESC LIMIT p_limit OFFSET p_offset;
END; $api$;

REVOKE ALL ON FUNCTION public.rewards_my_requests(integer,integer) FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_my_requests(integer,integer) TO authenticated;

CREATE FUNCTION public.rewards_catalog_list() RETURNS TABLE(reward_id uuid,name text,description text,image_ref text,points_required bigint,stock_remaining bigint) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $api$
BEGIN
IF coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
IF NOT EXISTS(SELECT 1 FROM rewards.system_settings WHERE id=1 AND mode='active') THEN RETURN; END IF;
RETURN QUERY SELECT c.id,c.name,c.description,c.image_ref,c.points_required,greatest(0,c.stock_total-(SELECT count(*) FROM rewards.reward_requests r WHERE r.reward_id=c.id AND r.status IN ('pending','approved','delivered'))) FROM rewards.reward_catalog c WHERE c.enabled AND (c.starts_at IS NULL OR c.starts_at<=now()) AND (c.ends_at IS NULL OR c.ends_at>now()) ORDER BY c.name,c.id LIMIT 100;
END; $api$;

REVOKE ALL ON FUNCTION public.rewards_catalog_list() FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_catalog_list() TO authenticated;

CREATE FUNCTION public.rewards_request_reward(p_reward uuid,p_token uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $api$
DECLARE actor uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid; p uuid; b uuid; k text; old rewards.reward_requests%ROWTYPE;
BEGIN
IF actor IS NULL OR p_token IS NULL OR p_reward IS NULL THEN RAISE EXCEPTION 'Invalid request'; END IF;
SELECT DISTINCT l.player_id INTO STRICT p FROM rewards.identity_links l JOIN rewards.players m ON m.id=l.player_id WHERE l.auth_user_id=actor AND l.valid_until IS NULL AND l.valid_from<=clock_timestamp() AND l.verified_at<=clock_timestamp() AND m.status='active';
k:='member:'||actor||':'||p_token;
PERFORM 1 FROM rewards.identity_links WHERE player_id=p AND auth_user_id=actor AND valid_until IS NULL AND valid_from<=clock_timestamp() AND verified_at<=clock_timestamp() FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Account ownership required'; END IF;
PERFORM 1 FROM rewards.system_settings WHERE id=1 AND mode='active' FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Club not active'; END IF;
PERFORM 1 FROM rewards.players WHERE id=p AND status='active' FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Member not active'; END IF;
PERFORM 1 FROM rewards.wallets WHERE player_id=p FOR UPDATE;
SELECT * INTO old FROM rewards.reward_requests WHERE request_key=k;
IF FOUND THEN IF old.player_id<>p OR old.reward_id<>p_reward THEN RAISE EXCEPTION 'Request key conflict'; END IF; RETURN old.id; END IF;
SELECT x.id INTO STRICT b FROM rewards.reward_budgets x JOIN rewards.reward_catalog c ON c.currency=x.currency JOIN rewards.persian_calendar d ON d.gregorian_date=(now() AT TIME ZONE 'Asia/Tehran')::date JOIN rewards.persian_calendar m ON left(m.archive_date,7)=left(d.archive_date,7) AND right(m.archive_date,2)='01' WHERE c.id=p_reward AND x.period_start=m.gregorian_date AND x.period_end=(SELECT min(gregorian_date) FROM rewards.persian_calendar WHERE gregorian_date>m.gregorian_date AND right(archive_date,2)='01');
RETURN rewards.reserve_reward(p,p_reward,b,k,actor);
END; $api$;

REVOKE ALL ON FUNCTION public.rewards_request_reward(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_request_reward(uuid,uuid) TO authenticated;

CREATE FUNCTION public.rewards_manage_request(p_request uuid,p_target text,p_reason text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $api$
BEGIN
IF coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid IS NULL OR p_request IS NULL OR p_target IS NULL OR p_target NOT IN ('approved','rejected','cancelled','delivered') OR p_reason IS NULL OR length(btrim(p_reason)) NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'Invalid request'; END IF;
PERFORM rewards.transition_reward(p_request,p_target,coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid,p_reason);
END; $api$;

REVOKE ALL ON FUNCTION public.rewards_manage_request(uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_manage_request(uuid,text,text) TO authenticated;

CREATE FUNCTION public.rewards_manage_requests(p_limit integer DEFAULT 50,p_offset integer DEFAULT 0) RETURNS TABLE(request_id uuid,reward_name text,plato_id text,status text,points bigint,created_at timestamptz) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $api$
BEGIN
PERFORM rewards.require_manager_read(coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid,'requests.review');
IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000 THEN RAISE EXCEPTION 'Invalid pagination'; END IF;
RETURN QUERY SELECT r.id,c.name,l.plato_id,r.status,r.points_snapshot,r.created_at FROM rewards.reward_requests r JOIN rewards.reward_catalog c ON c.id=r.reward_id LEFT JOIN LATERAL (SELECT i.plato_id FROM rewards.identity_links i WHERE i.player_id=r.player_id AND i.valid_until IS NULL AND i.valid_from<=clock_timestamp() AND i.verified_at<=clock_timestamp() ORDER BY i.valid_from DESC,i.id LIMIT 1) l ON true ORDER BY r.created_at DESC,r.id DESC LIMIT p_limit OFFSET p_offset;
END; $api$;

REVOKE ALL ON FUNCTION public.rewards_manage_requests(integer,integer) FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_manage_requests(integer,integer) TO authenticated;

CREATE FUNCTION public.rewards_delivery_queue() RETURNS TABLE(request_id uuid,reward_name text,plato_id text,points bigint) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $api$
BEGIN
PERFORM rewards.require_manager_read(coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid,'requests.deliver');
RETURN QUERY SELECT r.id,c.name,l.plato_id,r.points_snapshot FROM rewards.reward_requests r JOIN rewards.reward_catalog c ON c.id=r.reward_id LEFT JOIN LATERAL (SELECT i.plato_id FROM rewards.identity_links i WHERE i.player_id=r.player_id AND i.valid_until IS NULL AND i.valid_from<=clock_timestamp() AND i.verified_at<=clock_timestamp() ORDER BY i.valid_from DESC,i.id LIMIT 1) l ON true WHERE r.status='approved' ORDER BY r.created_at,r.id LIMIT 100;
END; $api$;

REVOKE ALL ON FUNCTION public.rewards_delivery_queue() FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_delivery_queue() TO authenticated;

CREATE ROLE rewards_api_reader NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_api_reader TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_api_reader;

GRANT SELECT ON rewards.wallets,rewards.players,rewards.identity_links,rewards.point_transactions,rewards.reward_requests,rewards.reward_catalog,rewards.system_settings TO rewards_api_reader;

DO $policy$ DECLARE n text; BEGIN FOREACH n IN ARRAY ARRAY['wallets','players','identity_links','point_transactions','reward_requests','reward_catalog','system_settings'] LOOP EXECUTE format('CREATE POLICY api_reader ON rewards.%I FOR SELECT TO rewards_api_reader USING (true)',n); END LOOP; END $policy$;

GRANT CREATE ON SCHEMA public TO rewards_api_reader;

ALTER FUNCTION public.rewards_my_wallet() OWNER TO rewards_api_reader;

ALTER FUNCTION public.rewards_my_history(integer,integer) OWNER TO rewards_api_reader;

ALTER FUNCTION public.rewards_my_requests(integer,integer) OWNER TO rewards_api_reader;

ALTER FUNCTION public.rewards_catalog_list() OWNER TO rewards_api_reader;

REVOKE CREATE ON SCHEMA public FROM rewards_api_reader;

CREATE ROLE rewards_api_writer NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_api_writer TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_api_writer;

CREATE FUNCTION rewards.session_account_exists(p_actor uuid) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $helper$ SELECT p_actor IS NOT NULL AND p_actor=rewards.current_actor() AND EXISTS(SELECT 1 FROM rewards.auth_account_projection WHERE id=p_actor AND (banned_until IS NULL OR banned_until<=clock_timestamp())) $helper$;

REVOKE ALL ON FUNCTION rewards.session_account_exists(uuid) FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION rewards.session_account_exists(uuid) TO rewards_api_writer;

GRANT SELECT ON rewards.wallets,rewards.players,rewards.identity_links,rewards.point_transactions,rewards.reward_requests,rewards.reward_catalog,rewards.system_settings,rewards.reward_budgets,rewards.persian_calendar,rewards.manager_permissions TO rewards_api_writer;

GRANT UPDATE(updated_at,lifetime_earned,available,reserved,spent) ON rewards.wallets TO rewards_api_writer;

GRANT UPDATE(status,delivered_at) ON rewards.reward_requests TO rewards_api_writer;

GRANT UPDATE(id) ON rewards.players,rewards.identity_links,rewards.reward_catalog,rewards.system_settings,rewards.reward_budgets TO rewards_api_writer;

GRANT UPDATE(permission_key) ON rewards.manager_permissions TO rewards_api_writer;

GRANT INSERT ON rewards.point_transactions,rewards.reward_requests,rewards.audit_logs TO rewards_api_writer;

DO $pol$ DECLARE n text; BEGIN FOREACH n IN ARRAY ARRAY['wallets','players','identity_links','point_transactions','reward_requests','reward_catalog','system_settings','reward_budgets','persian_calendar','manager_permissions'] LOOP EXECUTE format('CREATE POLICY writer_select ON rewards.%I FOR SELECT TO rewards_api_writer USING (true)',n); END LOOP; FOREACH n IN ARRAY ARRAY['wallets','reward_requests'] LOOP EXECUTE format('CREATE POLICY writer_update ON rewards.%I FOR UPDATE TO rewards_api_writer USING (true) WITH CHECK (true)',n); END LOOP; FOREACH n IN ARRAY ARRAY['players','identity_links','reward_catalog','system_settings','reward_budgets','manager_permissions'] LOOP EXECUTE format('CREATE POLICY writer_lock ON rewards.%I FOR UPDATE TO rewards_api_writer USING (true) WITH CHECK (false)',n); END LOOP; FOREACH n IN ARRAY ARRAY['point_transactions','reward_requests','audit_logs'] LOOP EXECUTE format('CREATE POLICY writer_insert ON rewards.%I FOR INSERT TO rewards_api_writer WITH CHECK (true)',n); END LOOP; END $pol$;

GRANT EXECUTE ON FUNCTION rewards.post_delta(uuid,text,bigint,bigint,bigint,bigint,text,uuid,uuid,uuid),rewards.require_manager_permission(uuid,text),rewards.reserve_reward(uuid,uuid,uuid,text,uuid),rewards.transition_reward(uuid,text,uuid,text) TO rewards_api_writer;

GRANT CREATE ON SCHEMA public TO rewards_api_writer;

ALTER FUNCTION public.rewards_request_reward(uuid,uuid) OWNER TO rewards_api_writer;

ALTER FUNCTION public.rewards_manage_request(uuid,text,text) OWNER TO rewards_api_writer;

REVOKE CREATE ON SCHEMA public FROM rewards_api_writer;

GRANT CREATE ON SCHEMA public TO rewards_api_writer;

ALTER FUNCTION public.rewards_manage_requests(integer,integer) OWNER TO rewards_api_writer;

ALTER FUNCTION public.rewards_delivery_queue() OWNER TO rewards_api_writer;

REVOKE CREATE ON SCHEMA public FROM rewards_api_writer;

CREATE ROLE rewards_manager_reader NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_manager_reader TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_manager_reader;

GRANT SELECT ON rewards.reward_requests,rewards.reward_catalog,rewards.identity_links,rewards.manager_permissions TO rewards_manager_reader;

DO $p$ DECLARE n text; BEGIN FOREACH n IN ARRAY ARRAY['reward_requests','reward_catalog','identity_links','manager_permissions'] LOOP EXECUTE format('CREATE POLICY manager_reader ON rewards.%I FOR SELECT TO rewards_manager_reader USING (true)',n); END LOOP; END $p$;

GRANT EXECUTE ON FUNCTION rewards.session_account_exists(uuid) TO rewards_manager_reader;

CREATE FUNCTION rewards.require_manager_read(p_actor uuid,p_permission text) RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $r$ BEGIN IF NOT rewards.session_account_exists(p_actor) OR NOT EXISTS(SELECT 1 FROM rewards.manager_permissions WHERE auth_user_id=p_actor AND permission_key=p_permission AND revoked_at IS NULL AND granted_at<=clock_timestamp()) THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF; END $r$;

REVOKE ALL ON FUNCTION rewards.require_manager_read(uuid,text) FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION rewards.require_manager_read(uuid,text) TO rewards_manager_reader;

GRANT CREATE ON SCHEMA public TO rewards_manager_reader;

ALTER FUNCTION public.rewards_manage_requests(integer,integer) OWNER TO rewards_manager_reader;

ALTER FUNCTION public.rewards_delivery_queue() OWNER TO rewards_manager_reader;

REVOKE CREATE ON SCHEMA public FROM rewards_manager_reader;

CREATE ROLE rewards_status_reader NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_status_reader TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_status_reader;

GRANT SELECT ON rewards.system_settings,rewards.identity_links,rewards.players TO rewards_status_reader;

GRANT SELECT(auth_user_id,status,expires_at,consumed_at) ON rewards.identity_verifications TO rewards_status_reader;

CREATE POLICY status_read ON rewards.system_settings FOR SELECT TO rewards_status_reader USING(true);

CREATE POLICY status_read ON rewards.identity_links FOR SELECT TO rewards_status_reader USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid);

CREATE POLICY status_read ON rewards.players FOR SELECT TO rewards_status_reader USING(EXISTS(SELECT 1 FROM rewards.identity_links l WHERE l.player_id=players.id));

CREATE POLICY status_read ON rewards.identity_verifications FOR SELECT TO rewards_status_reader USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid);

CREATE FUNCTION public.rewards_my_status() RETURNS TABLE(mode text,identity_status text,verified_plato_id text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE actor uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
BEGIN
IF actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
RETURN QUERY SELECT s.mode,coalesce(p.status,CASE WHEN EXISTS(SELECT 1 FROM rewards.identity_verifications v WHERE v.auth_user_id=actor AND v.status='pending' AND v.consumed_at IS NULL AND v.expires_at>now()) THEN 'pending' ELSE 'unverified' END),l.plato_id FROM rewards.system_settings s LEFT JOIN rewards.identity_links l ON l.auth_user_id=actor AND l.valid_from<=clock_timestamp() AND l.verified_at<=clock_timestamp() AND (l.valid_until IS NULL OR l.valid_until>clock_timestamp()) LEFT JOIN rewards.players p ON p.id=l.player_id WHERE s.id=1;
END $f$;

REVOKE ALL ON FUNCTION public.rewards_my_status() FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_my_status() TO authenticated;

GRANT CREATE ON SCHEMA public TO rewards_status_reader;

ALTER FUNCTION public.rewards_my_status() OWNER TO rewards_status_reader;

REVOKE CREATE ON SCHEMA public FROM rewards_status_reader;

CREATE ROLE rewards_capability_reader NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_capability_reader TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_capability_reader;

GRANT SELECT(auth_user_id,permission_key,granted_at,revoked_at) ON rewards.manager_permissions TO rewards_capability_reader;

CREATE POLICY capability_read ON rewards.manager_permissions FOR SELECT TO rewards_capability_reader USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid);

CREATE FUNCTION public.rewards_manager_capabilities() RETURNS TABLE(permission_key text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE actor uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
BEGIN
IF actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
RETURN QUERY SELECT DISTINCT m.permission_key FROM rewards.manager_permissions m WHERE m.auth_user_id=actor AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp() ORDER BY m.permission_key;
END $f$;

REVOKE ALL ON FUNCTION public.rewards_manager_capabilities() FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_manager_capabilities() TO authenticated;

GRANT CREATE ON SCHEMA public TO rewards_capability_reader;

ALTER FUNCTION public.rewards_manager_capabilities() OWNER TO rewards_capability_reader;

REVOKE CREATE ON SCHEMA public FROM rewards_capability_reader;

CREATE ROLE rewards_rules_reader NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_rules_reader TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_rules_reader;

GRANT SELECT ON rewards.scoring_rules,rewards.scoring_rule_versions TO rewards_rules_reader;

GRANT SELECT(auth_user_id,permission_key,granted_at,revoked_at) ON rewards.manager_permissions TO rewards_rules_reader;

CREATE POLICY rules_read ON rewards.manager_permissions FOR SELECT TO rewards_rules_reader USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid);

CREATE POLICY rules_read ON rewards.scoring_rules FOR SELECT TO rewards_rules_reader USING(EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.permission_key='rules.manage' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()));

CREATE POLICY rules_read ON rewards.scoring_rule_versions FOR SELECT TO rewards_rules_reader USING(EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.permission_key='rules.manage' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()));

CREATE FUNCTION public.rewards_manager_rules(p_limit integer DEFAULT 50,p_offset integer DEFAULT 0) RETURNS TABLE(rule_id uuid,version_id uuid,rule_key text,enabled boolean,version integer,points bigint,daily_cap bigint,weekly_cap bigint,monthly_cap bigint,effective_from timestamptz,effective_until timestamptz) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE actor uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
BEGIN
IF actor IS NULL OR NOT EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.auth_user_id=actor AND m.permission_key='rules.manage' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()) THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset<0 THEN RAISE EXCEPTION 'Invalid pagination' USING ERRCODE='22023'; END IF;
RETURN QUERY SELECT r.id,v.id,r.rule_key,r.enabled,v.version,v.points,v.daily_cap,v.weekly_cap,v.monthly_cap,v.effective_from,v.effective_until FROM rewards.scoring_rules r LEFT JOIN rewards.scoring_rule_versions v ON v.rule_id=r.id ORDER BY r.rule_key,v.version DESC NULLS LAST,r.id LIMIT p_limit OFFSET p_offset;
END $f$;

REVOKE ALL ON FUNCTION public.rewards_manager_rules(integer,integer) FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_manager_rules(integer,integer) TO authenticated;

GRANT CREATE ON SCHEMA public TO rewards_rules_reader;

ALTER FUNCTION public.rewards_manager_rules(integer,integer) OWNER TO rewards_rules_reader;

REVOKE CREATE ON SCHEMA public FROM rewards_rules_reader;

CREATE ROLE rewards_budget_reader NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_budget_reader TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_budget_reader;

GRANT SELECT ON rewards.reward_budgets TO rewards_budget_reader;

GRANT SELECT(budget_id,status,cost_snapshot) ON rewards.reward_requests TO rewards_budget_reader;

GRANT SELECT(auth_user_id,permission_key,granted_at,revoked_at) ON rewards.manager_permissions TO rewards_budget_reader;

CREATE POLICY budget_read ON rewards.manager_permissions FOR SELECT TO rewards_budget_reader USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid);

CREATE POLICY budget_read ON rewards.reward_budgets FOR SELECT TO rewards_budget_reader USING(EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.permission_key='budget.manage' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()));

CREATE POLICY budget_read ON rewards.reward_requests FOR SELECT TO rewards_budget_reader USING(EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.permission_key='budget.manage' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()));

CREATE FUNCTION public.rewards_manager_budgets(p_limit integer DEFAULT 50,p_offset integer DEFAULT 0) RETURNS TABLE(budget_id uuid,period_start date,period_end date,currency text,limit_amount numeric,committed numeric,remaining numeric) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE actor uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
BEGIN
IF actor IS NULL OR NOT EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.auth_user_id=actor AND m.permission_key='budget.manage' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()) THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset<0 THEN RAISE EXCEPTION 'Invalid pagination' USING ERRCODE='22023'; END IF;
RETURN QUERY SELECT b.id,b.period_start,b.period_end,b.currency,b.limit_amount,x.used,b.limit_amount-x.used FROM rewards.reward_budgets b CROSS JOIN LATERAL(SELECT coalesce(sum(r.cost_snapshot),0) AS used FROM rewards.reward_requests r WHERE r.budget_id=b.id AND r.status IN ('pending','approved','delivered')) x ORDER BY b.period_start DESC,b.currency,b.id LIMIT p_limit OFFSET p_offset;
END $f$;

REVOKE ALL ON FUNCTION public.rewards_manager_budgets(integer,integer) FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_manager_budgets(integer,integer) TO authenticated;

GRANT CREATE ON SCHEMA public TO rewards_budget_reader;

ALTER FUNCTION public.rewards_manager_budgets(integer,integer) OWNER TO rewards_budget_reader;

REVOKE CREATE ON SCHEMA public FROM rewards_budget_reader;

CREATE ROLE rewards_catalog_reader NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_catalog_reader TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_catalog_reader;

GRANT SELECT ON rewards.reward_catalog TO rewards_catalog_reader;

GRANT SELECT(reward_id,status) ON rewards.reward_requests TO rewards_catalog_reader;

GRANT SELECT(auth_user_id,permission_key,granted_at,revoked_at) ON rewards.manager_permissions TO rewards_catalog_reader;

CREATE POLICY catalog_read ON rewards.manager_permissions FOR SELECT TO rewards_catalog_reader USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid);

CREATE POLICY catalog_read ON rewards.reward_catalog FOR SELECT TO rewards_catalog_reader USING(EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.permission_key='catalog.manage' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()));

CREATE POLICY catalog_read ON rewards.reward_requests FOR SELECT TO rewards_catalog_reader USING(EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.permission_key='catalog.manage' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()));

CREATE FUNCTION public.rewards_manager_catalog(p_limit integer DEFAULT 50,p_offset integer DEFAULT 0) RETURNS TABLE(reward_id uuid,name text,description text,image_ref text,points_required bigint,stock_total integer,reserved bigint,delivered bigint,stock_remaining bigint,enabled boolean,per_player_limit integer,starts_at timestamptz,ends_at timestamptz,delivery_method text,unit_cost numeric,currency text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE actor uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
BEGIN
IF actor IS NULL OR NOT EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.auth_user_id=actor AND m.permission_key='catalog.manage' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()) THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset<0 THEN RAISE EXCEPTION 'Invalid pagination' USING ERRCODE='22023'; END IF;
RETURN QUERY SELECT c.id,c.name,c.description,c.image_ref,c.points_required,c.stock_total,x.reserved,x.delivered,c.stock_total-x.reserved-x.delivered,c.enabled,c.per_player_limit,c.starts_at,c.ends_at,c.delivery_method,c.unit_cost,c.currency FROM rewards.reward_catalog c CROSS JOIN LATERAL(SELECT count(*) FILTER(WHERE r.status IN ('pending','approved')) AS reserved,count(*) FILTER(WHERE r.status='delivered') AS delivered FROM rewards.reward_requests r WHERE r.reward_id=c.id) x ORDER BY c.name,c.id LIMIT p_limit OFFSET p_offset;
END $f$;

REVOKE ALL ON FUNCTION public.rewards_manager_catalog(integer,integer) FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_manager_catalog(integer,integer) TO authenticated;

GRANT CREATE ON SCHEMA public TO rewards_catalog_reader;

ALTER FUNCTION public.rewards_manager_catalog(integer,integer) OWNER TO rewards_catalog_reader;

REVOKE CREATE ON SCHEMA public FROM rewards_catalog_reader;

CREATE ROLE rewards_review_reader NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_review_reader TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_review_reader;

GRANT SELECT(report_id,normalized_id,activity_date,reason,created_at,status) ON rewards.daily_review_queue TO rewards_review_reader;

GRANT SELECT(event_id,created_at,reason) ON rewards.late_event_reviews TO rewards_review_reader;

GRANT SELECT(id,activity_date) ON rewards.activity_events TO rewards_review_reader;

GRANT SELECT(auth_user_id,permission_key,granted_at,revoked_at) ON rewards.manager_permissions TO rewards_review_reader;

CREATE POLICY review_read ON rewards.manager_permissions FOR SELECT TO rewards_review_reader USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid);

DO $p$ DECLARE n text; BEGIN FOREACH n IN ARRAY ARRAY['daily_review_queue','late_event_reviews','activity_events'] LOOP EXECUTE format('CREATE POLICY review_read ON rewards.%I FOR SELECT TO rewards_review_reader USING(EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.permission_key=''activity.review'' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()))',n); END LOOP; END $p$;

CREATE FUNCTION public.rewards_manager_reviews(p_limit integer DEFAULT 50,p_offset integer DEFAULT 0) RETURNS TABLE(review_type text,report_id uuid,event_id uuid,normalized_id text,activity_date date,reason text,created_at timestamptz) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE actor uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
BEGIN
IF actor IS NULL OR NOT EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.auth_user_id=actor AND m.permission_key='activity.review' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()) THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset<0 THEN RAISE EXCEPTION 'Invalid pagination' USING ERRCODE='22023'; END IF;
RETURN QUERY SELECT x.kind,x.rid,x.eid,x.nid,x.day,x.why,x.ts FROM (SELECT 'daily'::text AS kind,d.report_id AS rid,NULL::uuid AS eid,d.normalized_id AS nid,d.activity_date AS day,d.reason AS why,d.created_at AS ts FROM rewards.daily_review_queue d WHERE d.status='pending' UNION ALL SELECT 'late',NULL::uuid,l.event_id,NULL::text,e.activity_date,l.reason,l.created_at FROM rewards.late_event_reviews l JOIN rewards.activity_events e ON e.id=l.event_id) x ORDER BY x.ts DESC,x.kind,x.rid,x.eid,x.nid,x.day LIMIT p_limit OFFSET p_offset;
END $f$;

REVOKE ALL ON FUNCTION public.rewards_manager_reviews(integer,integer) FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_manager_reviews(integer,integer) TO authenticated;

GRANT CREATE ON SCHEMA public TO rewards_review_reader;

ALTER FUNCTION public.rewards_manager_reviews(integer,integer) OWNER TO rewards_review_reader;

REVOKE CREATE ON SCHEMA public FROM rewards_review_reader;

CREATE TABLE rewards.report_job_runs(report_id uuid PRIMARY KEY,status text NOT NULL CHECK(status IN ('processed','failed')),attempts integer NOT NULL DEFAULT 1,last_run_at timestamptz NOT NULL DEFAULT clock_timestamp(),result jsonb,error_state text);

ALTER TABLE rewards.report_job_runs ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON rewards.report_job_runs FROM PUBLIC,anon,authenticated,service_role;

CREATE ROLE rewards_jobs_reader NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_jobs_reader TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_jobs_reader;

GRANT SELECT(report_id,status,attempts,last_run_at,error_state) ON rewards.report_job_runs TO rewards_jobs_reader;

GRANT SELECT(auth_user_id,permission_key,granted_at,revoked_at) ON rewards.manager_permissions TO rewards_jobs_reader;

CREATE POLICY jobs_read ON rewards.manager_permissions FOR SELECT TO rewards_jobs_reader USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid);

CREATE POLICY jobs_read ON rewards.report_job_runs FOR SELECT TO rewards_jobs_reader USING(EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.permission_key='activity.review' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()));

CREATE FUNCTION public.rewards_manager_jobs(p_limit integer DEFAULT 50,p_offset integer DEFAULT 0) RETURNS TABLE(report_id uuid,status text,attempts integer,last_run_at timestamptz,error_state text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE actor uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
BEGIN
IF actor IS NULL OR NOT EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.auth_user_id=actor AND m.permission_key='activity.review' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()) THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset<0 THEN RAISE EXCEPTION 'Invalid pagination' USING ERRCODE='22023'; END IF;
RETURN QUERY SELECT j.report_id,j.status,j.attempts,j.last_run_at,CASE WHEN j.error_state ~ '^[0-9A-Z]{5}$' THEN j.error_state ELSE NULL END FROM rewards.report_job_runs j ORDER BY j.last_run_at DESC,j.report_id LIMIT p_limit OFFSET p_offset;
END $f$;

REVOKE ALL ON FUNCTION public.rewards_manager_jobs(integer,integer) FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.rewards_manager_jobs(integer,integer) TO authenticated;

GRANT CREATE ON SCHEMA public TO rewards_jobs_reader;

ALTER FUNCTION public.rewards_manager_jobs(integer,integer) OWNER TO rewards_jobs_reader;

REVOKE CREATE ON SCHEMA public FROM rewards_jobs_reader;

CREATE FUNCTION rewards.add_rule_version_candidate(p_actor uuid,p_key text,p_points bigint,p_daily bigint,p_weekly bigint,p_monthly bigint,p_start timestamptz,p_reason text) RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $f$
DECLARE rid uuid; old rewards.scoring_rule_versions%ROWTYPE; vid uuid;
BEGIN
PERFORM rewards.require_manager_permission(p_actor,'rules.manage');
IF p_key IS DISTINCT FROM 'daily_activity' OR p_points IS NULL OR p_points<0 OR p_start IS NULL OR p_start<=clock_timestamp() OR nullif(btrim(p_reason),'') IS NULL OR p_daily<0 OR p_weekly<0 OR p_monthly<0 THEN RAISE EXCEPTION 'Invalid rule configuration' USING ERRCODE='22023'; END IF;
INSERT INTO rewards.scoring_rules(rule_key,enabled) VALUES(p_key,false) ON CONFLICT(rule_key) DO NOTHING;
SELECT id INTO STRICT rid FROM rewards.scoring_rules WHERE rule_key=p_key FOR UPDATE;
SELECT * INTO old FROM rewards.scoring_rule_versions WHERE rule_id=rid ORDER BY version DESC LIMIT 1;
IF FOUND THEN
IF old.effective_until IS NOT NULL OR p_start<=old.effective_from THEN RAISE EXCEPTION 'Invalid version boundary' USING ERRCODE='22023'; END IF;
UPDATE rewards.scoring_rule_versions SET effective_until=p_start WHERE id=old.id;
END IF;
INSERT INTO rewards.scoring_rule_versions(rule_id,version,points,frequency,daily_cap,weekly_cap,monthly_cap,effective_from) VALUES(rid,coalesce(old.version,0)+1,p_points,'daily',p_daily,p_weekly,p_monthly,p_start) RETURNING id INTO vid;
INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(p_actor,'rule.version.create','scoring_rule_version',vid,p_reason,jsonb_build_object('previous',old.id,'points',p_points,'daily_cap',p_daily,'weekly_cap',p_weekly,'monthly_cap',p_monthly,'effective_from',p_start));
RETURN vid;
END $f$;

REVOKE ALL ON FUNCTION rewards.add_rule_version_candidate(uuid,text,bigint,bigint,bigint,bigint,timestamptz,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.set_budget_candidate(p_actor uuid,p_start date,p_end date,p_currency text,p_limit numeric,p_reason text) RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $f$
DECLARE bid uuid; old_limit numeric; used numeric; a text; z text;
BEGIN
PERFORM rewards.require_manager_permission(p_actor,'budget.manage');
IF p_start IS NULL OR p_end IS NULL OR p_end-p_start NOT BETWEEN 29 AND 31 OR p_currency IS NULL OR p_currency !~ '^[A-Z]{3}$' OR p_limit IS NULL OR p_limit::text IN ('NaN','Infinity','-Infinity') OR p_limit<0 OR nullif(btrim(p_reason),'') IS NULL THEN RAISE EXCEPTION 'Invalid budget' USING ERRCODE='22023'; END IF;
SELECT archive_date INTO a FROM rewards.persian_calendar WHERE gregorian_date=p_start;
SELECT archive_date INTO z FROM rewards.persian_calendar WHERE gregorian_date=p_end;
IF a IS NULL OR z IS NULL OR right(a,2)<>'01' OR right(z,2)<>'01' OR EXISTS(SELECT 1 FROM rewards.persian_calendar WHERE gregorian_date>p_start AND gregorian_date<p_end AND right(archive_date,2)='01') THEN RAISE EXCEPTION 'Invalid Persian month' USING ERRCODE='22023'; END IF;
INSERT INTO rewards.reward_budgets(period_start,period_end,currency,limit_amount) VALUES(p_start,p_end,p_currency,0) ON CONFLICT(period_start,period_end,currency) DO NOTHING;
SELECT id,limit_amount INTO STRICT bid,old_limit FROM rewards.reward_budgets WHERE period_start=p_start AND period_end=p_end AND currency=p_currency FOR UPDATE;
SELECT coalesce(sum(cost_snapshot),0) INTO used FROM rewards.reward_requests WHERE budget_id=bid AND status IN ('pending','approved','delivered');
IF p_limit<used THEN RAISE EXCEPTION 'Budget below commitments' USING ERRCODE='22023'; END IF;
UPDATE rewards.reward_budgets SET limit_amount=p_limit WHERE id=bid;
INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(p_actor,'budget.set','reward_budget',bid,p_reason,jsonb_build_object('before',old_limit,'after',p_limit,'committed',used));
RETURN bid;
END $f$;

REVOKE ALL ON FUNCTION rewards.set_budget_candidate(uuid,date,date,text,numeric,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.set_catalog_candidate(p_actor uuid,p_id uuid,p_name text,p_points bigint,p_stock integer,p_limit integer,p_cost numeric,p_currency text,p_reason text) RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $f$
DECLARE old rewards.reward_catalog%ROWTYPE; rid uuid; used bigint;
BEGIN
PERFORM rewards.require_manager_permission(p_actor,'catalog.manage');
IF nullif(btrim(p_name),'') IS NULL OR p_points IS NULL OR p_points<=0 OR p_stock IS NULL OR p_stock<0 OR p_limit<=0 OR p_cost IS NULL OR p_cost<0 OR p_cost::text IN ('NaN','Infinity','-Infinity') OR p_currency IS NULL OR p_currency !~ '^[A-Z]{3}$' OR nullif(btrim(p_reason),'') IS NULL THEN RAISE EXCEPTION 'Invalid catalog' USING ERRCODE='22023'; END IF;
IF p_id IS NULL THEN
INSERT INTO rewards.reward_catalog(name,points_required,stock_total,per_player_limit,delivery_method,unit_cost,currency,enabled) VALUES(p_name,p_points,p_stock,p_limit,'manual',p_cost,p_currency,false) RETURNING id INTO rid;
ELSE
SELECT * INTO STRICT old FROM rewards.reward_catalog WHERE id=p_id FOR UPDATE;
SELECT count(*) INTO used FROM rewards.reward_requests WHERE reward_id=p_id AND status IN ('pending','approved','delivered');
IF p_stock<used OR (used>0 AND old.currency IS DISTINCT FROM p_currency) THEN RAISE EXCEPTION 'Existing commitments' USING ERRCODE='22023'; END IF;
UPDATE rewards.reward_catalog SET name=p_name,points_required=p_points,stock_total=p_stock,per_player_limit=p_limit,unit_cost=p_cost,currency=p_currency WHERE id=p_id RETURNING id INTO rid;
END IF;
INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) SELECT p_actor,'catalog.set','reward_catalog',rid,p_reason,jsonb_build_object('before',to_jsonb(old),'after',to_jsonb(c)) FROM rewards.reward_catalog c WHERE id=rid;
RETURN rid;
END $f$;

REVOKE ALL ON FUNCTION rewards.set_catalog_candidate(uuid,uuid,text,bigint,integer,integer,numeric,text,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.issue_identity_candidate(p_actor uuid,p_requested text) RETURNS TABLE(challenge_id uuid,verification_code text) LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $f$
DECLARE pid uuid; cid uuid; token text; stamp timestamptz;
BEGIN
IF p_actor IS NULL OR rewards.current_actor() IS DISTINCT FROM p_actor OR NOT EXISTS(SELECT 1 FROM rewards.auth_account_projection WHERE id=p_actor AND (banned_until IS NULL OR banned_until<=clock_timestamp())) THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
IF p_requested IS NULL OR length(btrim(p_requested)) NOT BETWEEN 1 AND 128 THEN RAISE EXCEPTION 'Invalid ID' USING ERRCODE='22023'; END IF;
LOCK TABLE rewards.identity_links IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE rewards.identity_verifications IN SHARE ROW EXCLUSIVE MODE;
stamp:=clock_timestamp();
UPDATE rewards.identity_verifications SET status='expired' WHERE auth_user_id=p_actor AND status='pending' AND expires_at<=stamp;
IF EXISTS(SELECT 1 FROM rewards.identity_verifications WHERE auth_user_id=p_actor AND status='pending') THEN RAISE EXCEPTION 'Pending challenge exists' USING ERRCODE='22023'; END IF;
IF (SELECT count(*) FROM rewards.identity_verifications WHERE auth_user_id=p_actor AND created_at>stamp-interval '1 hour')>=3 THEN RAISE EXCEPTION 'Rate limit' USING ERRCODE='22023'; END IF;
SELECT player_id INTO pid FROM rewards.identity_links WHERE auth_user_id=p_actor AND valid_until IS NULL;
IF pid IS NULL THEN SELECT player_id INTO pid FROM rewards.identity_verifications WHERE auth_user_id=p_actor ORDER BY created_at DESC LIMIT 1; END IF;
IF pid IS NULL THEN INSERT INTO rewards.players(status) VALUES('pending') RETURNING id INTO pid; END IF;
IF NOT EXISTS(SELECT 1 FROM rewards.players WHERE id=pid AND status IN ('pending','active')) THEN RAISE EXCEPTION 'Member unavailable'; END IF;
IF EXISTS(SELECT 1 FROM rewards.identity_links WHERE player_id<>pid AND (auth_user_id=p_actor OR normalized_id=lower(btrim(p_requested)))) THEN RAISE EXCEPTION 'Identity conflict requires review'; END IF;
token:=encode(extensions.gen_random_bytes(16),'hex');
INSERT INTO rewards.identity_verifications(player_id,auth_user_id,requested_id,code_digest,created_at,expires_at,status) VALUES(pid,p_actor,btrim(p_requested),encode(extensions.digest(token,'sha256'),'hex'),stamp,stamp+interval '15 minutes','pending') RETURNING id INTO cid;
RETURN QUERY SELECT cid,token;
END $f$;

REVOKE ALL ON FUNCTION rewards.issue_identity_candidate(uuid,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.verify_identity_candidate(p_challenge uuid,p_reviewer uuid,p_token text,p_observed text) RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $f$
DECLARE c rewards.identity_verifications%ROWTYPE; d text;
BEGIN
PERFORM rewards.require_manager_permission(p_reviewer,'identity.verify');
LOCK TABLE rewards.identity_links IN SHARE ROW EXCLUSIVE MODE;
SELECT * INTO c FROM rewards.identity_verifications WHERE id=p_challenge FOR UPDATE;
IF NOT FOUND OR c.status<>'pending' OR c.consumed_at IS NOT NULL THEN RETURN 'unavailable'; END IF;
IF c.expires_at<=clock_timestamp() THEN UPDATE rewards.identity_verifications SET status='expired' WHERE id=c.id; RETURN 'expired'; END IF;
IF c.attempts>=5 THEN RETURN 'locked'; END IF;
IF p_token IS NOT NULL AND length(p_token)=32 THEN d:=encode(extensions.digest(p_token,'sha256'),'hex'); END IF;
IF d IS DISTINCT FROM c.code_digest OR lower(btrim(p_observed)) IS DISTINCT FROM lower(btrim(c.requested_id)) THEN
UPDATE rewards.identity_verifications SET attempts=attempts+1,status=CASE WHEN attempts+1>=5 THEN 'rejected' ELSE status END WHERE id=c.id;
RETURN 'invalid';
END IF;
PERFORM rewards.approve_identity(c.id,p_reviewer,d,p_observed);
RETURN 'approved';
END $f$;

REVOKE ALL ON FUNCTION rewards.verify_identity_candidate(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.run_daily_report_candidate(p_report uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $f$
DECLARE r public.plato_land_active_ids_reports%ROWTYPE; d date; n integer; e uuid; awarded bigint:=0; m text;
BEGIN
SELECT mode INTO STRICT m FROM rewards.system_settings WHERE id=1 FOR SHARE;
IF m<>'active' THEN RETURN jsonb_build_object('status','paused_or_test'); END IF;
PERFORM rewards.validate_report_source(p_report);
SELECT * INTO STRICT r FROM public.plato_land_active_ids_reports WHERE id=p_report FOR SHARE;
d:=rewards.resolve_archive_date(r.archive_date);
IF (d+1)::timestamp AT TIME ZONE 'Asia/Tehran'>clock_timestamp() THEN RETURN jsonb_build_object('status','day_incomplete'); END IF;
n:=rewards.process_daily_report(p_report,d,r.archive_date);
FOR e IN SELECT id FROM rewards.activity_events WHERE event_type='daily_activity' AND activity_date=d AND source_ref=p_report::text AND status='eligible' ORDER BY player_id,id LOOP
awarded:=awarded+rewards.award_daily_candidate(e);
END LOOP;
RETURN jsonb_build_object('status','processed','new_events',n,'awarded',awarded);
END $f$;

REVOKE ALL ON FUNCTION rewards.run_daily_report_candidate(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.execute_report_job_candidate(p_report uuid) RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $f$
DECLARE outcome jsonb; err text;
BEGIN
IF p_report IS NULL THEN RAISE EXCEPTION 'Missing report'; END IF;
IF NOT pg_try_advisory_xact_lock(hashtextextended('rewards.report.job:'||p_report::text,0)) THEN RETURN 'busy'; END IF;
IF EXISTS(SELECT 1 FROM rewards.report_job_runs WHERE report_id=p_report AND status='processed') THEN RETURN 'already_processed'; END IF;
BEGIN
outcome:=rewards.run_daily_report_candidate(p_report);
EXCEPTION WHEN OTHERS THEN
GET STACKED DIAGNOSTICS err=RETURNED_SQLSTATE;
INSERT INTO rewards.report_job_runs(report_id,status,error_state) VALUES(p_report,'failed',err) ON CONFLICT(report_id) DO UPDATE SET status='failed',attempts=rewards.report_job_runs.attempts+1,last_run_at=clock_timestamp(),error_state=err;
RETURN 'failed';
END;
IF outcome->>'status'<>'processed' THEN RETURN outcome->>'status'; END IF;
INSERT INTO rewards.report_job_runs(report_id,status,result) VALUES(p_report,'processed',outcome) ON CONFLICT(report_id) DO UPDATE SET status='processed',attempts=rewards.report_job_runs.attempts+1,last_run_at=clock_timestamp(),result=outcome,error_state=NULL;
RETURN 'processed';
END $f$;

REVOKE ALL ON FUNCTION rewards.execute_report_job_candidate(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE ROLE rewards_rules_writer NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_rules_writer TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_rules_writer;

GRANT EXECUTE ON FUNCTION rewards.session_account_exists(uuid),rewards.require_manager_permission(uuid,text),rewards.add_rule_version_candidate(uuid,text,bigint,bigint,bigint,bigint,timestamptz,text) TO rewards_rules_writer;

GRANT SELECT ON rewards.manager_permissions,rewards.scoring_rules,rewards.scoring_rule_versions TO rewards_rules_writer;

GRANT UPDATE(permission_key) ON rewards.manager_permissions TO rewards_rules_writer;

GRANT INSERT ON rewards.scoring_rules,rewards.scoring_rule_versions,rewards.audit_logs TO rewards_rules_writer;

GRANT UPDATE(rule_key) ON rewards.scoring_rules TO rewards_rules_writer;

GRANT UPDATE(effective_until) ON rewards.scoring_rule_versions TO rewards_rules_writer;

CREATE POLICY rw_perm ON rewards.manager_permissions FOR SELECT TO rewards_rules_writer USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND permission_key='rules.manage');

CREATE POLICY rw_lock ON rewards.manager_permissions FOR UPDATE TO rewards_rules_writer USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND permission_key='rules.manage') WITH CHECK(false);

CREATE POLICY rw_rule_read ON rewards.scoring_rules FOR SELECT TO rewards_rules_writer USING(true);

CREATE POLICY rw_rule_insert ON rewards.scoring_rules FOR INSERT TO rewards_rules_writer WITH CHECK(NOT enabled);

CREATE POLICY rw_rule_lock ON rewards.scoring_rules FOR UPDATE TO rewards_rules_writer USING(true) WITH CHECK(false);

CREATE POLICY rw_version_read ON rewards.scoring_rule_versions FOR SELECT TO rewards_rules_writer USING(true);

CREATE POLICY rw_version_insert ON rewards.scoring_rule_versions FOR INSERT TO rewards_rules_writer WITH CHECK(true);

CREATE POLICY rw_version_update ON rewards.scoring_rule_versions FOR UPDATE TO rewards_rules_writer USING(true) WITH CHECK(true);

CREATE POLICY rw_audit ON rewards.audit_logs FOR INSERT TO rewards_rules_writer WITH CHECK(actor_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND action='rule.version.create');

CREATE FUNCTION public.rewards_add_rule_version(p_key text,p_points bigint,p_daily bigint,p_weekly bigint,p_monthly bigint,p_start timestamptz,p_reason text) RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $f$ SELECT rewards.add_rule_version_candidate(coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid,p_key,p_points,p_daily,p_weekly,p_monthly,p_start,p_reason) $f$;

REVOKE ALL ON FUNCTION public.rewards_add_rule_version(text,bigint,bigint,bigint,bigint,timestamptz,text) FROM PUBLIC,anon,authenticated,service_role;

GRANT CREATE ON SCHEMA public TO rewards_rules_writer;

ALTER FUNCTION public.rewards_add_rule_version(text,bigint,bigint,bigint,bigint,timestamptz,text) OWNER TO rewards_rules_writer;

REVOKE CREATE ON SCHEMA public FROM rewards_rules_writer;

GRANT EXECUTE ON FUNCTION public.rewards_add_rule_version(text,bigint,bigint,bigint,bigint,timestamptz,text) TO authenticated;

CREATE ROLE rewards_budget_writer NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_budget_writer TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_budget_writer;

GRANT EXECUTE ON FUNCTION rewards.session_account_exists(uuid),rewards.require_manager_permission(uuid,text),rewards.set_budget_candidate(uuid,date,date,text,numeric,text) TO rewards_budget_writer;

GRANT SELECT ON rewards.manager_permissions,rewards.reward_budgets,rewards.persian_calendar TO rewards_budget_writer;

GRANT SELECT(budget_id,status,cost_snapshot) ON rewards.reward_requests TO rewards_budget_writer;

GRANT UPDATE(permission_key) ON rewards.manager_permissions TO rewards_budget_writer;

GRANT INSERT ON rewards.reward_budgets,rewards.audit_logs TO rewards_budget_writer;

GRANT UPDATE(limit_amount) ON rewards.reward_budgets TO rewards_budget_writer;

CREATE POLICY bw_perm ON rewards.manager_permissions FOR SELECT TO rewards_budget_writer USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND permission_key='budget.manage');

CREATE POLICY bw_lock ON rewards.manager_permissions FOR UPDATE TO rewards_budget_writer USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND permission_key='budget.manage') WITH CHECK(false);

CREATE POLICY bw_budget_read ON rewards.reward_budgets FOR SELECT TO rewards_budget_writer USING(true);

CREATE POLICY bw_budget_insert ON rewards.reward_budgets FOR INSERT TO rewards_budget_writer WITH CHECK(true);

CREATE POLICY bw_budget_update ON rewards.reward_budgets FOR UPDATE TO rewards_budget_writer USING(true) WITH CHECK(true);

CREATE POLICY bw_calendar ON rewards.persian_calendar FOR SELECT TO rewards_budget_writer USING(true);

CREATE POLICY bw_commitments ON rewards.reward_requests FOR SELECT TO rewards_budget_writer USING(true);

CREATE POLICY bw_audit ON rewards.audit_logs FOR INSERT TO rewards_budget_writer WITH CHECK(actor_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND action='budget.set' AND entity_type='reward_budget');

CREATE FUNCTION public.rewards_set_budget(p_start date,p_end date,p_currency text,p_limit numeric,p_reason text) RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $f$ SELECT rewards.set_budget_candidate(coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid,p_start,p_end,p_currency,p_limit,p_reason) $f$;

REVOKE ALL ON FUNCTION public.rewards_set_budget(date,date,text,numeric,text) FROM PUBLIC,anon,authenticated,service_role;

GRANT CREATE ON SCHEMA public TO rewards_budget_writer;

ALTER FUNCTION public.rewards_set_budget(date,date,text,numeric,text) OWNER TO rewards_budget_writer;

REVOKE CREATE ON SCHEMA public FROM rewards_budget_writer;

GRANT EXECUTE ON FUNCTION public.rewards_set_budget(date,date,text,numeric,text) TO authenticated;

CREATE ROLE rewards_catalog_writer NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_catalog_writer TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_catalog_writer;

GRANT EXECUTE ON FUNCTION rewards.session_account_exists(uuid),rewards.require_manager_permission(uuid,text),rewards.set_catalog_candidate(uuid,uuid,text,bigint,integer,integer,numeric,text,text) TO rewards_catalog_writer;

GRANT SELECT ON rewards.manager_permissions,rewards.reward_catalog TO rewards_catalog_writer;

GRANT SELECT(reward_id,status) ON rewards.reward_requests TO rewards_catalog_writer;

GRANT UPDATE(permission_key) ON rewards.manager_permissions TO rewards_catalog_writer;

GRANT INSERT ON rewards.reward_catalog,rewards.audit_logs TO rewards_catalog_writer;

GRANT UPDATE(name,points_required,stock_total,per_player_limit,unit_cost,currency) ON rewards.reward_catalog TO rewards_catalog_writer;

CREATE POLICY cw_perm ON rewards.manager_permissions FOR SELECT TO rewards_catalog_writer USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND permission_key='catalog.manage');

CREATE POLICY cw_lock ON rewards.manager_permissions FOR UPDATE TO rewards_catalog_writer USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND permission_key='catalog.manage') WITH CHECK(false);

CREATE POLICY cw_read ON rewards.reward_catalog FOR SELECT TO rewards_catalog_writer USING(true);

CREATE POLICY cw_insert ON rewards.reward_catalog FOR INSERT TO rewards_catalog_writer WITH CHECK(NOT enabled AND delivery_method='manual');

CREATE POLICY cw_update ON rewards.reward_catalog FOR UPDATE TO rewards_catalog_writer USING(true) WITH CHECK(true);

CREATE POLICY cw_commitments ON rewards.reward_requests FOR SELECT TO rewards_catalog_writer USING(true);

CREATE POLICY cw_audit ON rewards.audit_logs FOR INSERT TO rewards_catalog_writer WITH CHECK(actor_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND action='catalog.set' AND entity_type='reward_catalog');

CREATE FUNCTION public.rewards_set_catalog(p_id uuid,p_name text,p_points bigint,p_stock integer,p_limit integer,p_cost numeric,p_currency text,p_reason text) RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $f$ SELECT rewards.set_catalog_candidate(coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid,p_id,p_name,p_points,p_stock,p_limit,p_cost,p_currency,p_reason) $f$;

REVOKE ALL ON FUNCTION public.rewards_set_catalog(uuid,text,bigint,integer,integer,numeric,text,text) FROM PUBLIC,anon,authenticated,service_role;

GRANT CREATE ON SCHEMA public TO rewards_catalog_writer;

ALTER FUNCTION public.rewards_set_catalog(uuid,text,bigint,integer,integer,numeric,text,text) OWNER TO rewards_catalog_writer;

REVOKE CREATE ON SCHEMA public FROM rewards_catalog_writer;

GRANT EXECUTE ON FUNCTION public.rewards_set_catalog(uuid,text,bigint,integer,integer,numeric,text,text) TO authenticated;

CREATE ROLE rewards_governance_writer NOLOGIN NOINHERIT NOBYPASSRLS;

GRANT rewards_governance_writer TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_governance_writer;

GRANT SELECT(user_id,role) ON public.user_roles TO rewards_governance_writer;

CREATE POLICY rewards_governance_owner_read ON public.user_roles FOR SELECT TO rewards_governance_writer USING(user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid);

GRANT EXECUTE ON FUNCTION rewards.session_account_exists(uuid) TO rewards_governance_writer;

GRANT SELECT,INSERT ON rewards.manager_permissions TO rewards_governance_writer;

GRANT UPDATE(revoked_at) ON rewards.manager_permissions TO rewards_governance_writer;

GRANT INSERT ON rewards.audit_logs TO rewards_governance_writer;

CREATE POLICY gov_read ON rewards.manager_permissions FOR SELECT TO rewards_governance_writer USING(true);

CREATE POLICY gov_insert ON rewards.manager_permissions FOR INSERT TO rewards_governance_writer WITH CHECK(revoked_at IS NULL);

CREATE POLICY gov_revoke ON rewards.manager_permissions FOR UPDATE TO rewards_governance_writer USING(revoked_at IS NULL) WITH CHECK(revoked_at IS NOT NULL);

CREATE POLICY gov_audit ON rewards.audit_logs FOR INSERT TO rewards_governance_writer WITH CHECK(entity_type='manager_permission' AND action IN ('permission.grant','permission.revoke'));

CREATE FUNCTION public.rewards_revoke_permission(p_target uuid,p_key text,p_reason text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE a uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid; k uuid;
BEGIN
IF NOT rewards.session_account_exists(a) OR NOT EXISTS(SELECT 1 FROM public.user_roles WHERE user_id=a AND role IN ('owner','مالک کل')) THEN RAISE EXCEPTION 'Owner access required' USING ERRCODE='42501'; END IF;
IF p_target IS NULL OR p_key IS NULL OR p_reason IS NULL OR btrim(p_reason)='' THEN RAISE EXCEPTION 'Invalid input' USING ERRCODE='22023'; END IF;
UPDATE rewards.manager_permissions SET revoked_at=clock_timestamp() WHERE auth_user_id=p_target AND permission_key=p_key AND revoked_at IS NULL RETURNING id INTO k;
IF k IS NULL THEN RETURN false; END IF;
INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(a,'permission.revoke','manager_permission',k,btrim(p_reason),jsonb_build_object('target',p_target,'permission',p_key));
RETURN true;
END $f$;

REVOKE ALL ON FUNCTION public.rewards_revoke_permission(uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;

GRANT CREATE ON SCHEMA public TO rewards_governance_writer;

ALTER FUNCTION public.rewards_revoke_permission(uuid,text,text) OWNER TO rewards_governance_writer;

REVOKE CREATE ON SCHEMA public FROM rewards_governance_writer;

GRANT EXECUTE ON FUNCTION public.rewards_revoke_permission(uuid,text,text) TO authenticated;

CREATE FUNCTION rewards.governance_target_exists(p_target uuid) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $f$ SELECT EXISTS(SELECT 1 FROM rewards.auth_account_projection WHERE id=p_target AND (banned_until IS NULL OR banned_until<=clock_timestamp())) $f$;

REVOKE ALL ON FUNCTION rewards.governance_target_exists(uuid) FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION rewards.governance_target_exists(uuid) TO rewards_governance_writer;

CREATE FUNCTION public.rewards_grant_permission(p_target uuid,p_key text,p_reason text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE a uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid; k uuid;
BEGIN
IF NOT rewards.session_account_exists(a) OR NOT EXISTS(SELECT 1 FROM public.user_roles WHERE user_id=a AND role IN ('owner','مالک کل')) THEN RAISE EXCEPTION 'Owner access required' USING ERRCODE='42501'; END IF;
IF p_target IS NULL OR p_key IS NULL OR p_key NOT IN ('requests.deliver','requests.review','identity.verify','activity.review','rules.manage','budget.manage','catalog.manage','settings.manage') OR p_reason IS NULL OR btrim(p_reason)='' OR NOT rewards.governance_target_exists(p_target) THEN RAISE EXCEPTION 'Invalid input' USING ERRCODE='22023'; END IF;
INSERT INTO rewards.manager_permissions(auth_user_id,permission_key,granted_by,granted_at) VALUES(p_target,p_key,a,clock_timestamp()) ON CONFLICT(auth_user_id,permission_key) WHERE revoked_at IS NULL DO NOTHING RETURNING id INTO k;
IF k IS NULL THEN RETURN false; END IF;
INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(a,'permission.grant','manager_permission',k,btrim(p_reason),jsonb_build_object('target',p_target,'permission',p_key));
RETURN true;
END $f$;

REVOKE ALL ON FUNCTION public.rewards_grant_permission(uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;

GRANT CREATE ON SCHEMA public TO rewards_governance_writer;

ALTER FUNCTION public.rewards_grant_permission(uuid,text,text) OWNER TO rewards_governance_writer;

REVOKE CREATE ON SCHEMA public FROM rewards_governance_writer;

GRANT EXECUTE ON FUNCTION public.rewards_grant_permission(uuid,text,text) TO authenticated;

ALTER TABLE rewards.late_event_reviews ADD COLUMN rejected_at timestamptz, ADD COLUMN rejected_by uuid, ADD COLUMN rejection_reason text, ADD CHECK ((rejected_at IS NULL AND rejected_by IS NULL AND rejection_reason IS NULL) OR (rejected_at IS NOT NULL AND rejected_by IS NOT NULL AND rejection_reason IS NOT NULL AND btrim(rejection_reason)<>'' ));

CREATE ROLE rewards_late_writer NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_late_writer TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_late_writer;

GRANT EXECUTE ON FUNCTION rewards.session_account_exists(uuid),rewards.require_manager_permission(uuid,text) TO rewards_late_writer;

GRANT SELECT ON rewards.manager_permissions,rewards.late_event_reviews TO rewards_late_writer;

GRANT UPDATE(permission_key) ON rewards.manager_permissions TO rewards_late_writer;

GRANT UPDATE(rejected_at,rejected_by,rejection_reason) ON rewards.late_event_reviews TO rewards_late_writer;

GRANT INSERT ON rewards.audit_logs TO rewards_late_writer;

CREATE POLICY late_perm_read ON rewards.manager_permissions FOR SELECT TO rewards_late_writer USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND permission_key='activity.review');

CREATE POLICY late_perm_lock ON rewards.manager_permissions FOR UPDATE TO rewards_late_writer USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND permission_key='activity.review') WITH CHECK(false);

CREATE POLICY late_read ON rewards.late_event_reviews FOR SELECT TO rewards_late_writer USING(true);

CREATE POLICY late_reject ON rewards.late_event_reviews FOR UPDATE TO rewards_late_writer USING(rejected_at IS NULL) WITH CHECK(rejected_by=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND rejected_at IS NOT NULL);

CREATE POLICY late_audit ON rewards.audit_logs FOR INSERT TO rewards_late_writer WITH CHECK(actor_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND action='late.reject' AND entity_type='activity_event');

CREATE FUNCTION public.rewards_reject_late_event(p_event uuid,p_reason text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE a uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
BEGIN
PERFORM rewards.require_manager_permission(a,'activity.review');
IF p_event IS NULL OR p_reason IS NULL OR btrim(p_reason)='' THEN RAISE EXCEPTION 'Invalid input' USING ERRCODE='22023'; END IF;
UPDATE rewards.late_event_reviews SET rejected_at=clock_timestamp(),rejected_by=a,rejection_reason=btrim(p_reason) WHERE event_id=p_event AND rejected_at IS NULL;
IF NOT FOUND THEN RETURN false; END IF;
INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(a,'late.reject','activity_event',p_event,btrim(p_reason));
RETURN true;
END $f$;

REVOKE ALL ON FUNCTION public.rewards_reject_late_event(uuid,text) FROM PUBLIC,anon,authenticated,service_role;

GRANT CREATE ON SCHEMA public TO rewards_late_writer;

ALTER FUNCTION public.rewards_reject_late_event(uuid,text) OWNER TO rewards_late_writer;

REVOKE CREATE ON SCHEMA public FROM rewards_late_writer;

GRANT EXECUTE ON FUNCTION public.rewards_reject_late_event(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION rewards.award_daily_candidate(p_event uuid) RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $award$
DECLARE e rewards.activity_events%ROWTYPE; v rewards.scoring_rule_versions%ROWTYPE; a timestamptz; b timestamptz; n bigint; k text; mode_now text;
BEGIN
SELECT mode INTO mode_now FROM rewards.system_settings WHERE id=1 FOR SHARE;
IF mode_now IS DISTINCT FROM 'active' THEN RETURN 0; END IF;
SELECT * INTO e FROM rewards.activity_events WHERE id=p_event AND event_type='daily_activity' AND status='eligible' FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Invalid event'; END IF;
PERFORM 1 FROM rewards.players WHERE id=e.player_id AND status='active' FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Inactive player'; END IF;
PERFORM 1 FROM rewards.wallets WHERE player_id=e.player_id FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Missing wallet'; END IF;
IF EXISTS(SELECT 1 FROM rewards.late_event_reviews WHERE event_id=e.id AND rejected_at IS NOT NULL) THEN RETURN 0; END IF;
k:='daily-award:'||e.id;
IF EXISTS(SELECT 1 FROM rewards.point_transactions WHERE operation_key=k OR (event_id=e.id AND delta_earned>0)) THEN RETURN 0; END IF;
a:=e.activity_date::timestamp AT TIME ZONE 'Asia/Tehran'; b:=(e.activity_date+1)::timestamp AT TIME ZONE 'Asia/Tehran';
IF b>now() THEN RAISE EXCEPTION 'Day incomplete'; END IF;
SELECT rv.* INTO v FROM rewards.scoring_rule_versions rv JOIN rewards.scoring_rules r ON r.id=rv.rule_id WHERE r.enabled AND r.rule_key='daily_activity' AND rv.effective_from<=a AND (rv.effective_until IS NULL OR rv.effective_until>=b) FOR SHARE OF rv,r;
IF NOT FOUND OR v.frequency<>'daily' OR v.conditions<>'{}'::jsonb THEN RAISE EXCEPTION 'Rule requires review'; END IF;
BEGIN
PERFORM rewards.guard_late_daily(e.player_id,e.activity_date);
EXCEPTION WHEN raise_exception THEN
IF SQLERRM<>'Late event requires review' THEN RAISE; END IF;
INSERT INTO rewards.late_event_reviews(event_id,reason) VALUES(e.id,'Late event requires review') ON CONFLICT DO NOTHING;
RETURN 0;
END;
n:=rewards.limit_daily_award(e.player_id,v.id,e.activity_date);
PERFORM rewards.post_delta(e.player_id,k,n,n,0,0,'Daily activity award',NULL,e.id,v.id);
RETURN n;
END; $award$;

CREATE OR REPLACE FUNCTION public.rewards_manager_reviews(p_limit integer DEFAULT 50,p_offset integer DEFAULT 0) RETURNS TABLE(review_type text,report_id uuid,event_id uuid,normalized_id text,activity_date date,reason text,created_at timestamptz) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE actor uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
BEGIN
IF actor IS NULL OR NOT EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.auth_user_id=actor AND m.permission_key='activity.review' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()) THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset<0 THEN RAISE EXCEPTION 'Invalid pagination' USING ERRCODE='22023'; END IF;
RETURN QUERY SELECT x.kind,x.rid,x.eid,x.nid,x.day,x.why,x.ts FROM (SELECT 'daily'::text AS kind,d.report_id AS rid,NULL::uuid AS eid,d.normalized_id AS nid,d.activity_date AS day,d.reason AS why,d.created_at AS ts FROM rewards.daily_review_queue d WHERE d.status='pending' UNION ALL SELECT 'late',NULL::uuid,l.event_id,NULL::text,e.activity_date,l.reason,l.created_at FROM rewards.late_event_reviews l JOIN rewards.activity_events e ON e.id=l.event_id WHERE l.rejected_at IS NULL) x ORDER BY x.ts DESC,x.kind,x.rid,x.eid,x.nid,x.day LIMIT p_limit OFFSET p_offset;
END $f$;

ALTER TABLE rewards.late_event_reviews ADD COLUMN approved_at timestamptz, ADD COLUMN approved_by uuid, ADD COLUMN approval_reason text, ADD COLUMN awarded_points bigint CHECK(awarded_points>=0), ADD CHECK (approved_at IS NULL OR (rejected_at IS NULL AND approved_by IS NOT NULL AND approval_reason IS NOT NULL AND awarded_points IS NOT NULL));

CREATE FUNCTION rewards.approve_late_candidate(p_event uuid,p_actor uuid,p_reason text) RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $f$
DECLARE e rewards.activity_events%ROWTYPE; v rewards.scoring_rule_versions%ROWTYPE; n bigint; a timestamptz; b timestamptz;
BEGIN
PERFORM rewards.require_manager_permission(p_actor,'activity.review');
IF p_reason IS NULL OR btrim(p_reason)='' THEN RAISE EXCEPTION 'Reason required'; END IF;
PERFORM 1 FROM rewards.system_settings WHERE id=1 AND mode='active' FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Club not active'; END IF;
SELECT * INTO STRICT e FROM rewards.activity_events WHERE id=p_event AND event_type='daily_activity' AND status='eligible' FOR SHARE;
PERFORM 1 FROM rewards.players WHERE id=e.player_id AND status='active' FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Inactive player'; END IF;
PERFORM 1 FROM rewards.wallets WHERE player_id=e.player_id FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Missing wallet'; END IF;
PERFORM 1 FROM rewards.late_event_reviews WHERE event_id=e.id AND rejected_at IS NULL AND approved_at IS NULL FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Review unavailable'; END IF;
IF EXISTS(SELECT 1 FROM rewards.point_transactions WHERE operation_key='daily-award:'||e.id OR (event_id=e.id AND delta_earned>0)) THEN RAISE EXCEPTION 'Already finalized'; END IF;
a:=e.activity_date::timestamp AT TIME ZONE 'Asia/Tehran'; b:=(e.activity_date+1)::timestamp AT TIME ZONE 'Asia/Tehran';
IF b>clock_timestamp() THEN RAISE EXCEPTION 'Day incomplete'; END IF;
SELECT rv.* INTO STRICT v FROM rewards.scoring_rule_versions rv JOIN rewards.scoring_rules r ON r.id=rv.rule_id WHERE r.enabled AND r.rule_key='daily_activity' AND rv.effective_from<=a AND (rv.effective_until IS NULL OR rv.effective_until>=b) FOR SHARE OF rv,r;
IF v.frequency<>'daily' OR v.conditions<>'{}'::jsonb THEN RAISE EXCEPTION 'Rule requires review'; END IF;
n:=rewards.limit_daily_award(e.player_id,v.id,e.activity_date);
PERFORM rewards.post_delta(e.player_id,'daily-award:'||e.id,n,n,0,0,'Late activity approval',p_actor,e.id,v.id);
UPDATE rewards.late_event_reviews SET approved_at=clock_timestamp(),approved_by=p_actor,approval_reason=btrim(p_reason),awarded_points=n WHERE event_id=e.id;
INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(p_actor,'late.approve','activity_event',e.id,btrim(p_reason),jsonb_build_object('points',n));
RETURN n;
END $f$;

REVOKE ALL ON FUNCTION rewards.approve_late_candidate(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;

GRANT SELECT(rejected_at,approved_at) ON rewards.late_event_reviews TO rewards_review_reader;

GRANT SELECT(approved_at) ON rewards.late_event_reviews TO rewards_late_writer;

ALTER POLICY late_reject ON rewards.late_event_reviews USING(rejected_at IS NULL AND approved_at IS NULL);

CREATE OR REPLACE FUNCTION public.rewards_manager_reviews(p_limit integer DEFAULT 50,p_offset integer DEFAULT 0) RETURNS TABLE(review_type text,report_id uuid,event_id uuid,normalized_id text,activity_date date,reason text,created_at timestamptz) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE actor uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
BEGIN
IF actor IS NULL OR NOT EXISTS(SELECT 1 FROM rewards.manager_permissions m WHERE m.auth_user_id=actor AND m.permission_key='activity.review' AND m.revoked_at IS NULL AND m.granted_at<=clock_timestamp()) THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset<0 THEN RAISE EXCEPTION 'Invalid pagination' USING ERRCODE='22023'; END IF;
RETURN QUERY SELECT x.kind,x.rid,x.eid,x.nid,x.day,x.why,x.ts FROM (SELECT 'daily'::text AS kind,d.report_id AS rid,NULL::uuid AS eid,d.normalized_id AS nid,d.activity_date AS day,d.reason AS why,d.created_at AS ts FROM rewards.daily_review_queue d WHERE d.status='pending' UNION ALL SELECT 'late',NULL::uuid,l.event_id,NULL::text,e.activity_date,l.reason,l.created_at FROM rewards.late_event_reviews l JOIN rewards.activity_events e ON e.id=l.event_id WHERE l.rejected_at IS NULL AND l.approved_at IS NULL) x ORDER BY x.ts DESC,x.kind,x.rid,x.eid,x.nid,x.day LIMIT p_limit OFFSET p_offset;
END $f$;

CREATE ROLE rewards_late_approver NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_late_approver TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_late_approver;

GRANT SELECT ON rewards.system_settings,rewards.players,rewards.wallets,rewards.activity_events,rewards.late_event_reviews,rewards.point_transactions,rewards.scoring_rules,rewards.scoring_rule_versions,rewards.persian_calendar,rewards.manager_permissions TO rewards_late_approver;

GRANT UPDATE(id) ON rewards.system_settings,rewards.players,rewards.activity_events,rewards.scoring_rules,rewards.scoring_rule_versions TO rewards_late_approver;

GRANT UPDATE(permission_key) ON rewards.manager_permissions TO rewards_late_approver;

GRANT UPDATE(approved_at,approved_by,approval_reason,awarded_points) ON rewards.late_event_reviews TO rewards_late_approver;

GRANT UPDATE(lifetime_earned,available,reserved,spent,updated_at) ON rewards.wallets TO rewards_late_approver;

GRANT INSERT ON rewards.point_transactions,rewards.audit_logs TO rewards_late_approver;

DO $pol$ DECLARE n text; BEGIN
FOREACH n IN ARRAY ARRAY['system_settings','players','wallets','activity_events','late_event_reviews','point_transactions','scoring_rules','scoring_rule_versions','persian_calendar','manager_permissions'] LOOP EXECUTE format('CREATE POLICY late_approver_read ON rewards.%I FOR SELECT TO rewards_late_approver USING(true)',n); END LOOP;
FOREACH n IN ARRAY ARRAY['system_settings','players','activity_events','scoring_rules','scoring_rule_versions','manager_permissions'] LOOP EXECUTE format('CREATE POLICY late_approver_lock ON rewards.%I FOR UPDATE TO rewards_late_approver USING(true) WITH CHECK(false)',n); END LOOP;
END $pol$;

CREATE POLICY late_approver_wallet ON rewards.wallets FOR UPDATE TO rewards_late_approver USING(true) WITH CHECK(true);

CREATE POLICY late_approver_review ON rewards.late_event_reviews FOR UPDATE TO rewards_late_approver USING(rejected_at IS NULL AND approved_at IS NULL) WITH CHECK(rejected_at IS NULL AND approved_at IS NOT NULL);

CREATE POLICY late_approver_points ON rewards.point_transactions FOR INSERT TO rewards_late_approver WITH CHECK(operation_key='daily-award:'||event_id AND delta_earned>=0 AND delta_available=delta_earned AND delta_reserved=0 AND delta_spent=0);

CREATE POLICY late_approver_audit ON rewards.audit_logs FOR INSERT TO rewards_late_approver WITH CHECK(action='late.approve' AND entity_type='activity_event');

GRANT EXECUTE ON FUNCTION rewards.session_account_exists(uuid),rewards.require_manager_permission(uuid,text),rewards.approve_late_candidate(uuid,uuid,text),rewards.limit_daily_award(uuid,uuid,date),rewards.post_delta(uuid,text,bigint,bigint,bigint,bigint,text,uuid,uuid,uuid) TO rewards_late_approver;

CREATE FUNCTION public.rewards_approve_late_event(p_event uuid,p_reason text) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
BEGIN RETURN rewards.approve_late_candidate(p_event,coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid,p_reason); END $f$;

REVOKE ALL ON FUNCTION public.rewards_approve_late_event(uuid,text) FROM PUBLIC,anon,authenticated,service_role;

GRANT CREATE ON SCHEMA public TO rewards_late_approver;

ALTER FUNCTION public.rewards_approve_late_event(uuid,text) OWNER TO rewards_late_approver;

REVOKE CREATE ON SCHEMA public FROM rewards_late_approver;

GRANT EXECUTE ON FUNCTION public.rewards_approve_late_event(uuid,text) TO authenticated;

GRANT EXECUTE ON FUNCTION rewards.cap_remaining(uuid,uuid,date,date,bigint) TO rewards_late_approver;

CREATE FUNCTION rewards.retry_report_candidate(p_report uuid,p_max_attempts integer,p_delay interval) RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $f$
DECLARE j rewards.report_job_runs%ROWTYPE;
BEGIN
IF p_report IS NULL OR p_max_attempts IS NULL OR p_max_attempts NOT BETWEEN 1 AND 100 OR p_delay IS NULL OR p_delay<interval '1 minute' OR p_delay>interval '7 days' THEN RAISE EXCEPTION 'Invalid retry parameters' USING ERRCODE='22023'; END IF;
IF NOT pg_try_advisory_xact_lock(hashtextextended('rewards.report.job:'||p_report::text,0)) THEN RETURN 'busy'; END IF;
PERFORM 1 FROM rewards.system_settings WHERE id=1 AND mode='active' FOR SHARE;
IF NOT FOUND THEN RETURN 'paused_or_test'; END IF;
SELECT * INTO j FROM rewards.report_job_runs WHERE report_id=p_report;
IF FOUND THEN
IF j.status='processed' THEN RETURN 'already_processed'; END IF;
IF j.attempts>=p_max_attempts THEN RETURN 'retry_exhausted'; END IF;
IF j.last_run_at+p_delay>clock_timestamp() THEN RETURN 'retry_wait'; END IF;
END IF;
RETURN rewards.execute_report_job_candidate(p_report);
END $f$;

REVOKE ALL ON FUNCTION rewards.retry_report_candidate(uuid,integer,interval) FROM PUBLIC,anon,authenticated,service_role;

ALTER TABLE rewards.report_job_runs ADD COLUMN retry_generation integer NOT NULL DEFAULT 0, ADD COLUMN generation_start_attempt integer NOT NULL DEFAULT 0;

CREATE OR REPLACE FUNCTION rewards.retry_report_candidate(p_report uuid,p_max_attempts integer,p_delay interval) RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $f$
DECLARE j rewards.report_job_runs%ROWTYPE;
BEGIN
IF p_report IS NULL OR p_max_attempts IS NULL OR p_max_attempts NOT BETWEEN 1 AND 100 OR p_delay IS NULL OR p_delay<interval '1 minute' OR p_delay>interval '7 days' THEN RAISE EXCEPTION 'Invalid retry parameters' USING ERRCODE='22023'; END IF;
IF NOT pg_try_advisory_xact_lock(hashtextextended('rewards.report.job:'||p_report::text,0)) THEN RETURN 'busy'; END IF;
PERFORM 1 FROM rewards.system_settings WHERE id=1 AND mode='active' FOR SHARE;
IF NOT FOUND THEN RETURN 'paused_or_test'; END IF;
SELECT * INTO j FROM rewards.report_job_runs WHERE report_id=p_report;
IF FOUND THEN
IF j.status='processed' THEN RETURN 'already_processed'; END IF;
IF j.attempts-j.generation_start_attempt>=p_max_attempts THEN RETURN 'retry_exhausted'; END IF;
IF j.last_run_at+p_delay>clock_timestamp() THEN RETURN 'retry_wait'; END IF;
END IF;
RETURN rewards.execute_report_job_candidate(p_report);
END $f$;

CREATE FUNCTION rewards.reopen_failed_report_candidate(p_report uuid,p_actor uuid,p_reason text) RETURNS boolean LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $f$
BEGIN
PERFORM rewards.require_manager_permission(p_actor,'activity.review');
IF p_reason IS NULL OR btrim(p_reason)='' THEN RAISE EXCEPTION 'Reason required'; END IF;
IF NOT pg_try_advisory_xact_lock(hashtextextended('rewards.report.job:'||p_report::text,0)) THEN RETURN false; END IF;
UPDATE rewards.report_job_runs SET retry_generation=retry_generation+1,generation_start_attempt=attempts WHERE report_id=p_report AND status='failed' AND attempts>generation_start_attempt;
IF NOT FOUND THEN RETURN false; END IF;
INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(p_actor,'report.reopen','report_job',p_report,btrim(p_reason),'{}'::jsonb);
RETURN true;
END $f$;

REVOKE ALL ON FUNCTION rewards.reopen_failed_report_candidate(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE rewards.report_attempt_history(report_id uuid NOT NULL,attempt_no integer NOT NULL,status text NOT NULL CHECK(status IN ('failed','processed')),run_at timestamptz NOT NULL,error_state text,result jsonb,PRIMARY KEY(report_id,attempt_no));

ALTER TABLE rewards.report_attempt_history ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON rewards.report_attempt_history FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.capture_report_attempt() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $f$
BEGIN
IF TG_OP='INSERT' OR NEW.attempts>OLD.attempts THEN
INSERT INTO rewards.report_attempt_history VALUES(NEW.report_id,NEW.attempts,NEW.status,NEW.last_run_at,NEW.error_state,NEW.result);
END IF;
RETURN NEW;
END $f$;

REVOKE ALL ON FUNCTION rewards.capture_report_attempt() FROM PUBLIC,anon,authenticated,service_role;

CREATE TRIGGER capture_report_attempt AFTER INSERT OR UPDATE ON rewards.report_job_runs FOR EACH ROW EXECUTE FUNCTION rewards.capture_report_attempt();

CREATE ROLE rewards_settings_writer NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_settings_writer TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_settings_writer;

GRANT EXECUTE ON FUNCTION rewards.session_account_exists(uuid),rewards.require_manager_permission(uuid,text) TO rewards_settings_writer;

GRANT SELECT ON rewards.system_settings,rewards.manager_permissions TO rewards_settings_writer;

GRANT UPDATE(mode,updated_at) ON rewards.system_settings TO rewards_settings_writer;

GRANT UPDATE(permission_key) ON rewards.manager_permissions TO rewards_settings_writer;

GRANT INSERT ON rewards.audit_logs TO rewards_settings_writer;

CREATE POLICY settings_read ON rewards.system_settings FOR SELECT TO rewards_settings_writer USING(true);

CREATE POLICY settings_update ON rewards.system_settings FOR UPDATE TO rewards_settings_writer USING(mode IN ('paused','test')) WITH CHECK(mode IN ('paused','test'));

CREATE POLICY settings_permission_read ON rewards.manager_permissions FOR SELECT TO rewards_settings_writer USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND permission_key='settings.manage');

CREATE POLICY settings_permission_lock ON rewards.manager_permissions FOR UPDATE TO rewards_settings_writer USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND permission_key='settings.manage') WITH CHECK(false);

CREATE POLICY settings_audit ON rewards.audit_logs FOR INSERT TO rewards_settings_writer WITH CHECK(actor_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND entity_type='system_settings' AND action='set_mode');

CREATE FUNCTION public.rewards_set_mode(p_mode text,p_reason text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE a uuid:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid; old_mode text;
BEGIN
PERFORM rewards.require_manager_permission(a,'settings.manage');
IF p_mode IS NULL OR p_mode NOT IN ('paused','test') OR p_reason IS NULL OR btrim(p_reason)='' THEN RAISE EXCEPTION 'Invalid or disabled mode/reason' USING ERRCODE='22023'; END IF;
SELECT mode INTO STRICT old_mode FROM rewards.system_settings WHERE id=1 FOR UPDATE;
IF old_mode=p_mode THEN RETURN p_mode; END IF;
UPDATE rewards.system_settings SET mode=p_mode,updated_at=clock_timestamp() WHERE id=1;
IF NOT FOUND THEN RAISE EXCEPTION 'Settings unavailable'; END IF;
INSERT INTO rewards.audit_logs(actor_id,action,entity_type,reason,details) VALUES(a,'set_mode','system_settings',btrim(p_reason),jsonb_build_object('before',old_mode,'after',p_mode));
RETURN p_mode;
END $f$;

REVOKE ALL ON FUNCTION public.rewards_set_mode(text,text) FROM PUBLIC,anon,authenticated,service_role;

GRANT CREATE ON SCHEMA public TO rewards_settings_writer;

ALTER FUNCTION public.rewards_set_mode(text,text) OWNER TO rewards_settings_writer;

REVOKE CREATE ON SCHEMA public FROM rewards_settings_writer;

GRANT EXECUTE ON FUNCTION public.rewards_set_mode(text,text) TO authenticated;

CREATE ROLE rewards_recovery_writer NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEROLE NOCREATEDB;

GRANT rewards_recovery_writer TO postgres;

GRANT USAGE ON SCHEMA rewards,public TO rewards_recovery_writer;

GRANT SELECT ON rewards.report_job_runs,rewards.manager_permissions TO rewards_recovery_writer;

GRANT UPDATE(retry_generation,generation_start_attempt) ON rewards.report_job_runs TO rewards_recovery_writer;

GRANT UPDATE(permission_key) ON rewards.manager_permissions TO rewards_recovery_writer;

GRANT INSERT ON rewards.audit_logs TO rewards_recovery_writer;

CREATE POLICY recovery_read ON rewards.report_job_runs FOR SELECT TO rewards_recovery_writer USING(true);

CREATE POLICY recovery_update ON rewards.report_job_runs FOR UPDATE TO rewards_recovery_writer USING(status='failed') WITH CHECK(status='failed');

CREATE POLICY recovery_permission_read ON rewards.manager_permissions FOR SELECT TO rewards_recovery_writer USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND permission_key='activity.review');

CREATE POLICY recovery_permission_lock ON rewards.manager_permissions FOR UPDATE TO rewards_recovery_writer USING(auth_user_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND permission_key='activity.review') WITH CHECK(false);

CREATE POLICY recovery_audit ON rewards.audit_logs FOR INSERT TO rewards_recovery_writer WITH CHECK(actor_id=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid AND action='report.reopen' AND entity_type='report_job');

GRANT EXECUTE ON FUNCTION rewards.session_account_exists(uuid),rewards.require_manager_permission(uuid,text),rewards.reopen_failed_report_candidate(uuid,uuid,text) TO rewards_recovery_writer;

CREATE FUNCTION public.rewards_reopen_failed_report(p_report uuid,p_reason text) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $f$ SELECT rewards.reopen_failed_report_candidate(p_report,coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid,p_reason) $f$;

REVOKE ALL ON FUNCTION public.rewards_reopen_failed_report(uuid,text) FROM PUBLIC,anon,authenticated,service_role;

GRANT CREATE ON SCHEMA public TO rewards_recovery_writer;

ALTER FUNCTION public.rewards_reopen_failed_report(uuid,text) OWNER TO rewards_recovery_writer;

REVOKE CREATE ON SCHEMA public FROM rewards_recovery_writer;

REVOKE EXECUTE ON FUNCTION public.rewards_reopen_failed_report(uuid,text) FROM authenticated;


-- Dedicated account readers expose only id and creation/ban timestamps.
GRANT SELECT ON rewards.auth_account_projection TO rewards_api_writer,rewards_report_worker;
CREATE POLICY auth_projection_app_reader ON rewards.auth_account_projection FOR SELECT TO rewards_api_writer,rewards_report_worker USING (true);
GRANT CREATE ON SCHEMA rewards TO rewards_auth_reader;
ALTER FUNCTION rewards.session_account_exists(uuid) OWNER TO rewards_auth_reader;
ALTER FUNCTION rewards.governance_target_exists(uuid) OWNER TO rewards_auth_reader;
REVOKE CREATE ON SCHEMA rewards FROM rewards_auth_reader;
GRANT EXECUTE ON FUNCTION rewards.current_actor() TO rewards_api_reader,rewards_api_writer,
 rewards_manager_reader,rewards_status_reader,rewards_capability_reader,rewards_rules_reader,
 rewards_budget_reader,rewards_catalog_reader,rewards_review_reader,rewards_jobs_reader,
 rewards_rules_writer,rewards_budget_writer,rewards_catalog_writer,rewards_governance_writer,
 rewards_late_writer,rewards_late_approver,rewards_settings_writer,rewards_recovery_writer,
 rewards_report_worker;
GRANT USAGE ON SCHEMA rewards,public TO rewards_report_worker;
GRANT SELECT ON public.plato_land_active_ids_reports TO rewards_report_worker;
GRANT SELECT ON rewards.players,rewards.identity_links,rewards.activity_events,
 rewards.scoring_rules,rewards.scoring_rule_versions,rewards.wallets,rewards.point_transactions,
 rewards.reward_catalog,rewards.reward_budgets,rewards.system_settings,rewards.persian_calendar,
 rewards.manager_permissions,rewards.daily_review_queue,rewards.trusted_report_sources,
 rewards.daily_identity_claims,rewards.late_event_reviews,rewards.report_job_runs,
 rewards.report_attempt_history,rewards.auth_account_projection TO rewards_report_worker;
GRANT INSERT ON rewards.activity_events,rewards.daily_review_queue,rewards.daily_identity_claims,
 rewards.point_transactions,rewards.audit_logs,rewards.report_job_runs,rewards.report_attempt_history
 TO rewards_report_worker;
GRANT UPDATE(status) ON rewards.activity_events TO rewards_report_worker;
GRANT UPDATE(lifetime_earned,available,reserved,spent,updated_at) ON rewards.wallets TO rewards_report_worker;
GRANT UPDATE(status,attempts,last_run_at,result,error_state,retry_generation,generation_start_attempt)
 ON rewards.report_job_runs TO rewards_report_worker;
CREATE POLICY rewards_worker_report_read ON public.plato_land_active_ids_reports FOR SELECT TO rewards_report_worker USING (true);


CREATE POLICY rewards_worker_players_read ON rewards.players FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_identity_links_read ON rewards.identity_links FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_activity_events_read ON rewards.activity_events FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_scoring_rules_read ON rewards.scoring_rules FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_scoring_rule_versions_read ON rewards.scoring_rule_versions FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_wallets_read ON rewards.wallets FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_point_transactions_read ON rewards.point_transactions FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_reward_catalog_read ON rewards.reward_catalog FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_reward_budgets_read ON rewards.reward_budgets FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_system_settings_read ON rewards.system_settings FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_persian_calendar_read ON rewards.persian_calendar FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_manager_permissions_read ON rewards.manager_permissions FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_daily_review_queue_read ON rewards.daily_review_queue FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_trusted_report_sources_read ON rewards.trusted_report_sources FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_daily_identity_claims_read ON rewards.daily_identity_claims FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_late_event_reviews_read ON rewards.late_event_reviews FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_report_job_runs_read ON rewards.report_job_runs FOR SELECT TO rewards_report_worker USING (true);
CREATE POLICY rewards_worker_report_attempt_history_read ON rewards.report_attempt_history FOR SELECT TO rewards_report_worker USING (true);


CREATE POLICY rewards_worker_events_insert ON rewards.activity_events FOR INSERT TO rewards_report_worker WITH CHECK (true);
CREATE POLICY rewards_worker_events_update ON rewards.activity_events FOR UPDATE TO rewards_report_worker USING (true) WITH CHECK (true);
CREATE POLICY rewards_worker_reviews_insert ON rewards.daily_review_queue FOR INSERT TO rewards_report_worker WITH CHECK (true);
CREATE POLICY rewards_worker_claims_insert ON rewards.daily_identity_claims FOR INSERT TO rewards_report_worker WITH CHECK (true);
CREATE POLICY rewards_worker_points_insert ON rewards.point_transactions FOR INSERT TO rewards_report_worker WITH CHECK (true);
CREATE POLICY rewards_worker_audit_insert ON rewards.audit_logs FOR INSERT TO rewards_report_worker WITH CHECK (true);
CREATE POLICY rewards_worker_wallet_update ON rewards.wallets FOR UPDATE TO rewards_report_worker USING (true) WITH CHECK (true);
CREATE POLICY rewards_worker_jobs_insert ON rewards.report_job_runs FOR INSERT TO rewards_report_worker WITH CHECK (true);
CREATE POLICY rewards_worker_jobs_update ON rewards.report_job_runs FOR UPDATE TO rewards_report_worker USING (true) WITH CHECK (true);
CREATE POLICY rewards_worker_history_insert ON rewards.report_attempt_history FOR INSERT TO rewards_report_worker WITH CHECK (true);



GRANT EXECUTE ON FUNCTION rewards.execute_report_job_candidate(uuid),rewards.retry_report_candidate(uuid,integer,interval),rewards.run_daily_report_candidate(uuid),rewards.process_daily_report(uuid,date,text),rewards.validate_report_source(uuid),rewards.resolve_archive_date(text),rewards.ingest_daily_candidate(text,date,text),rewards.claim_daily_identity(text,date,uuid),rewards.queue_daily_review(uuid,text,date,text),rewards.score_event(uuid,uuid),rewards.award_daily_candidate(uuid),rewards.limit_daily_award(uuid,uuid,date),rewards.cap_remaining(uuid,uuid,date,date,bigint),rewards.guard_late_daily(uuid,date),rewards.post_delta(uuid,text,bigint,bigint,bigint,bigint,text,uuid,uuid,uuid) TO rewards_report_worker;
GRANT EXECUTE ON FUNCTION rewards.report_mode_is_active() TO rewards_report_worker;

COMMIT;
