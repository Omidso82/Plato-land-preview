-- Work 6H owner bootstrap. Additive and scoped to the unique site owner.
-- This extends the existing audited grant RPC to include the UI's audit.view key,
-- then grants the nine Rewards admin permissions only to the unique owner role.
BEGIN;

CREATE OR REPLACE FUNCTION public.rewards_grant_permission(p_target uuid, p_key text, p_reason text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  a uuid := coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb->>'sub')
  )::uuid;
  k uuid;
BEGIN
  IF NOT rewards.session_account_exists(a)
     OR NOT EXISTS (
       SELECT 1 FROM public.user_roles
        WHERE user_id = a AND role IN ('owner','مالک کل')
     ) THEN
    RAISE EXCEPTION 'Owner access required' USING ERRCODE='42501';
  END IF;

  IF p_target IS NULL OR p_key IS NULL
     OR p_key NOT IN (
       'requests.deliver','requests.review','identity.verify','activity.review',
       'rules.manage','budget.manage','catalog.manage','settings.manage','audit.view'
     )
     OR p_reason IS NULL OR btrim(p_reason)=''
     OR NOT rewards.governance_target_exists(p_target) THEN
    RAISE EXCEPTION 'Invalid input' USING ERRCODE='22023';
  END IF;

  INSERT INTO rewards.manager_permissions(auth_user_id,permission_key,granted_by,granted_at)
  VALUES(p_target,p_key,a,clock_timestamp())
  ON CONFLICT(auth_user_id,permission_key) WHERE revoked_at IS NULL
  DO NOTHING
  RETURNING id INTO k;

  IF k IS NULL THEN
    RETURN false;
  END IF;

  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
  VALUES(a,'permission.grant','manager_permission',k,btrim(p_reason),
         jsonb_build_object('target',p_target,'permission',p_key));
  RETURN true;
END
$function$;

DO $owner_grants$
DECLARE
  owner_id uuid;
  owner_count integer := 0;
  perm text;
  added boolean;
  reason_text constant text :=
    'Owner-approved Work 6H bootstrap for the unique owner role in public.user_roles.';
BEGIN
  FOR owner_id IN
    SELECT DISTINCT user_id
      FROM public.user_roles
     WHERE role IN ('owner','مالک کل')
  LOOP
    owner_count := owner_count + 1;
  END LOOP;

  IF owner_count <> 1 THEN
    RAISE EXCEPTION 'Expected exactly one site owner role, found %', owner_count;
  END IF;

  IF NOT rewards.session_account_exists(owner_id)
     OR NOT rewards.governance_target_exists(owner_id) THEN
    RAISE EXCEPTION 'The unique site owner is not a valid Rewards governance target';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', owner_id::text, true);

  FOREACH perm IN ARRAY ARRAY[
    'settings.manage','identity.verify','rules.manage','budget.manage',
    'catalog.manage','requests.review','requests.deliver','activity.review','audit.view'
  ]
  LOOP
    added := public.rewards_grant_permission(owner_id,perm,reason_text);
    IF NOT added AND NOT EXISTS (
      SELECT 1 FROM rewards.manager_permissions
       WHERE auth_user_id=owner_id AND permission_key=perm AND revoked_at IS NULL
    ) THEN
      RAISE EXCEPTION 'Could not verify owner permission %', perm;
    END IF;
  END LOOP;

  IF (
    SELECT count(DISTINCT permission_key)
      FROM rewards.manager_permissions
     WHERE auth_user_id=owner_id AND revoked_at IS NULL
       AND permission_key = ANY (ARRAY[
         'settings.manage','identity.verify','rules.manage','budget.manage',
         'catalog.manage','requests.review','requests.deliver','activity.review','audit.view'
       ])
  ) <> 9 THEN
    RAISE EXCEPTION 'Owner permission verification failed';
  END IF;
END
$owner_grants$;

COMMIT;
