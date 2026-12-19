\set ON_ERROR_STOP on
begin;

insert into auth.users values ('92000000-0000-4000-8000-000000000001'), ('92000000-0000-4000-8000-000000000002');
insert into public.user_roles values ('92000000-0000-4000-8000-000000000001', 'owner');
insert into public.tournaments(id,title,status,series_name,game_type,platform_settings,starts_at) values
 ('92000000-0000-4000-8000-000000000011','Public','published','QA','منچ','{}',now()+interval '1 day'),
 ('92000000-0000-4000-8000-000000000012','Private','published','Series One','Back-gammon','{}',now()+interval '1 day'),
 ('92000000-0000-4000-8000-000000000013','Hidden bracket','published','QA','منچ','{"publicBracket":false}',now()+interval '1 day'),
 ('92000000-0000-4000-8000-000000000014','Unpublished','draft','QA','منچ','{}',now()+interval '1 day');
insert into public.tournament_knockout_draws(tournament_id,draw,locked_by)
 select id,'{"entrant_count":2,"matches":[],"bye_entrants":[]}', '92000000-0000-4000-8000-000000000001' from public.tournaments
 where id::text like '92000000-%';
insert into public.tournament_knockout_result_history(tournament_id,match_key,new_result,reason,recorded_by)
 values ('92000000-0000-4000-8000-000000000011','FINAL-1','{}','Synthetic',
 '92000000-0000-4000-8000-000000000001');

create function pg_temp.check_public_reads() returns void language plpgsql as $$
declare
  visible_id constant uuid := '92000000-0000-4000-8000-000000000011';
  hidden_id uuid;
begin
  if public.tournament_knockout_public_bracket(visible_id) is null
     or public.tournament_public_experience(visible_id)->'bracket' is null
     or public.tournament_public_experience(visible_id)->'bracket' = 'null'::jsonb then
    raise exception 'Public bracket unavailable to %', current_user;
  end if;
  foreach hidden_id in array array[
    '92000000-0000-4000-8000-000000000012'::uuid,
    '92000000-0000-4000-8000-000000000014'::uuid
  ] loop
    if public.tournament_knockout_public_bracket(hidden_id) is not null
       or public.tournament_public_experience(hidden_id) is not null then
      raise exception 'Nonpublic bracket or event exposed to %', current_user;
    end if;
  end loop;
  hidden_id := '92000000-0000-4000-8000-000000000013';
  if public.tournament_knockout_public_bracket(hidden_id) is not null
     or public.tournament_public_experience(hidden_id)->'bracket' is distinct from 'null'::jsonb then
    raise exception 'Hidden setting ignored for %', current_user;
  end if;
  if public.tournament_knockout_public_index() is distinct from jsonb_build_array(visible_id) then
    raise exception 'Public index visibility inconsistent for %', current_user;
  end if;
end $$;

set local role anon;
do $$ begin
  perform pg_temp.check_public_reads();
  if has_table_privilege('public.tournament_knockout_draws','SELECT')
     or has_table_privilege('public.tournament_knockout_result_history','SELECT')
     or has_function_privilege('public.tournament_knockout_admin_snapshot(uuid)','EXECUTE') then
    raise exception 'Unexpected anonymous privilege';
  end if;
end $$;

reset role;
set local role authenticated;
set local request.jwt.claim.sub = '92000000-0000-4000-8000-000000000002';
do $$ begin
  perform pg_temp.check_public_reads();
  if exists(select from public.tournament_knockout_draws)
     or exists(select from public.tournament_knockout_result_history) then
    raise exception 'Ordinary authenticated user can read raw draw or history';
  end if;
  begin
    perform public.tournament_knockout_admin_snapshot('92000000-0000-4000-8000-000000000012');
    raise exception 'Ordinary authenticated user can read admin snapshot';
  exception when insufficient_privilege then null;
  end;
end $$;

set local request.jwt.claim.sub = '92000000-0000-4000-8000-000000000001';
do $$
declare
  private_id constant uuid := '92000000-0000-4000-8000-000000000012';
  snapshot jsonb;
begin
  perform pg_temp.check_public_reads();
  snapshot := public.tournament_knockout_admin_snapshot(private_id);
  if snapshot->'locked' is distinct from 'true'::jsonb
     or snapshot->'can_reset_draw' is distinct from 'true'::jsonb
     or not exists(select from public.tournament_knockout_draws where tournament_id=private_id) then
    raise exception 'Owner lost access to managed draw or reset readiness';
  end if;
end $$;
reset role;
rollback;
