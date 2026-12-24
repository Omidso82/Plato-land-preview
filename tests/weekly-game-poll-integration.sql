\set ON_ERROR_STOP on
-- Run only against a fresh isolated database.
create role anon nologin;
create role authenticated nologin;
\ir ../supabase/migrations/20261224223000_cm136_public_weekly_game_poll.sql
do $$
begin
  if (select closes_at from weekly_game_poll_private.polls where id='week-1405-10-10') <> '2026-12-26 08:30:00+00'::timestamptz then
    raise exception 'incorrect Tehran deadline';
  end if;
end $$;
-- Synthetic clock-relative dates, not production data.
update weekly_game_poll_private.polls set opens_at=clock_timestamp()-interval '1 hour', closes_at=clock_timestamp()+interval '1 hour', visible_until=clock_timestamp()+interval '2 hours';
set role anon;
do $$
declare
  r jsonb;
  a uuid := '12345678-4321-4123-8123-123456789abc';
  b uuid := '87654321-1234-4234-9123-123456789abc';
begin
  r:=public.weekly_game_poll_get(null);
  if r is null or r->>'total_votes' is distinct from '0' or r->>'is_open' is distinct from 'true' then raise exception 'anonymous GET failed: %',r; end if;
  r:=public.weekly_game_poll_vote('week-1405-10-10','carrom',a);
  if r is null or r->>'own_option' is distinct from 'carrom' or r->>'total_votes' is distinct from '1' then raise exception 'first vote failed: %',r; end if;
  r:=public.weekly_game_poll_vote('week-1405-10-10','gin',a);
  if r->>'own_option' is distinct from 'carrom' or r->>'total_votes' is distinct from '1' then raise exception 'duplicate vote changed result: %',r; end if;
  if public.weekly_game_poll_get(b)->>'own_option' is not null then raise exception 'browser choice leaked'; end if;
  begin
    perform public.weekly_game_poll_vote('week-1405-10-10','invalid',b);
    raise exception 'invalid option accepted';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.weekly_game_poll_vote('week-1405-10-10','carrom',null);
    raise exception 'invalid token accepted';
  exception when invalid_parameter_value then null; end;
  begin
    perform count(*) from weekly_game_poll_private.votes;
    raise exception 'raw votes readable';
  exception when insufficient_privilege then null; end;
  r:=public.weekly_game_poll_vote('week-1405-10-10','mine',b);
  if r->>'total_votes' is distinct from '2' or r->>'winner_id' is not null then raise exception 'second vote failed'; end if;
end $$;
reset role;
set role authenticated;
do $$
begin
  if public.weekly_game_poll_get(null)->>'total_votes' is distinct from '2' then raise exception 'authenticated read failed'; end if;
  perform public.weekly_game_poll_vote('week-1405-10-10','carrom','11111111-2222-4333-a444-555555555555');
end $$;
reset role;
update weekly_game_poll_private.polls set closes_at=clock_timestamp()-interval '1 second';
set role anon;
do $$
declare r jsonb;
begin
  r:=public.weekly_game_poll_get(null);
  if r->>'winner_id' is distinct from 'carrom' or r->>'total_votes' is distinct from '3' or r->>'is_open' is distinct from 'false' then raise exception 'closed winner failed: %',r; end if;
  begin
    perform public.weekly_game_poll_vote('week-1405-10-10','carrom','aaaaaaaa-bbbb-4ccc-addd-eeeeeeeeeeee');
    raise exception 'late vote accepted';
  exception when invalid_parameter_value then null; end;
end $$;
reset role;
delete from weekly_game_poll_private.votes where token_hash=sha256(convert_to('11111111-2222-4333-a444-555555555555','UTF8'));
set role anon;
do $$
begin
  if public.weekly_game_poll_get(null)->>'winner_id' is not null then raise exception 'tie incorrectly selected'; end if;
end $$;
reset role;
update weekly_game_poll_private.polls set published=false;
set role anon;
do $$
begin
  if public.weekly_game_poll_get(null) is not null then raise exception 'unpublished poll exposed'; end if;
end $$;
reset role;
