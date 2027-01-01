begin;
-- Owner guard deliberately takes a permission row FOR SHARE. PostgREST must use a read-write transaction for these three RPCs; their bodies do not mutate data.
alter function public.rewards_king_state(boolean) volatile;
alter function public.rewards_king_rewards_state() volatile;
alter function public.rewards_king_period(date,date) volatile;
notify pgrst, 'reload schema';
commit;
