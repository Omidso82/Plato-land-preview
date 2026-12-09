-- H28: expose the existing daily review resolution through a narrow authenticated RPC.
-- This migration is for the open integration candidate and isolated Staging validation.
-- Do not apply to Production before the remaining acceptance gates are closed.
BEGIN;

CREATE OR REPLACE FUNCTION public.rewards_resolve_daily_review(
  p_report uuid,
  p_id text,
  p_day date,
  p_status text,
  p_reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  actor uuid := rewards.current_actor();
BEGIN
  IF actor IS NULL OR NOT rewards.session_account_exists(actor) THEN
    RAISE EXCEPTION 'Authenticated Rewards account required'
      USING ERRCODE='42501';
  END IF;

  -- Existing internal routine validates activity.review, supported status,
  -- pending-row identity and nonblank reason, then writes an audit event.
  -- This resolution does not itself award points.
  PERFORM rewards.resolve_daily_review(
    p_report, p_id, p_day, actor, p_status, p_reason
  );
END
$function$;

REVOKE ALL ON FUNCTION public.rewards_resolve_daily_review(uuid,text,date,text,text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.rewards_resolve_daily_review(uuid,text,date,text,text)
  TO authenticated;

COMMIT;