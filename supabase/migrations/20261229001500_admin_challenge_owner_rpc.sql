-- R119 corrective migration: PostgREST POST must open a read-write transaction
-- because the owner permission guard deliberately takes SELECT FOR SHARE.
-- Preserve the SECURITY DEFINER body, privileges, RLS and all challenge data.
ALTER FUNCTION public.rewards_challenge_owner_state(date, integer) VOLATILE;
NOTIFY pgrst, 'reload schema';
-- Exact rollback: ALTER FUNCTION public.rewards_challenge_owner_state(date, integer) STABLE;
-- Then NOTIFY pgrst, 'reload schema'; (restores the original failure).
