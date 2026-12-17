-- Run on the synthetic lifecycle schema with the registration and knockout RPCs installed.
insert into auth.users values ('10000000-0000-4000-8000-000000000001');
insert into public.tournaments(id,title,game_type,series_name,status,registration_open,registration_ends_at,starts_at,platform_settings)
values ('a20caa80-e075-47e1-8441-a06778f49f70','Football S1 synthetic','فوتبال','سری اول','published',true,now()+interval '1 hour',now()+interval '1 day',
  '{"require_profile_screenshot":false,"publicBracket":false}');
update public.tournaments set registration_starts_at=now()-interval '1 minute'
where id='30000000-0000-4000-8000-000000000001';
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
do $$
begin
  begin
    insert into public.registrations(tournament_id,player_id,status,rules_accepted_at,registration_type,display_name,plato_id)
    values ('a20caa80-e075-47e1-8441-a06778f49f70',auth.uid(),'approved',now(),'individual','Player 1','P1');
    raise exception 'incorrect initial football status accepted';
  exception when insufficient_privilege then null;
  end;
  insert into public.registrations(tournament_id,player_id,status,rules_accepted_at,registration_type,display_name,plato_id)
  values ('30000000-0000-4000-8000-000000000001',auth.uid(),'approved',now(),'individual','Player 1','P1');
  perform public.submit_tournament_registration('a20caa80-e075-47e1-8441-a06778f49f70',null,'{}','Player 1','P1','','individual',null,'[]');
  begin
    perform public.football_s1_manage('draw',null);
    raise exception 'ordinary player reached the draw';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

-- Seed eight synthetic approvals after exercising the real registration path.
alter table public.registrations disable trigger registrations_assign_reserve;
delete from public.registrations where tournament_id='a20caa80-e075-47e1-8441-a06778f49f70';
insert into public.registrations(id,tournament_id,player_id,status,display_name,plato_id)
select md5('entry'||n)::uuid,'a20caa80-e075-47e1-8441-a06778f49f70',md5('player'||n)::uuid,'approved','Player '||n,'F'||n
from generate_series(1,8) n;
alter table public.registrations enable trigger registrations_assign_reserve;

set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
do $$
begin
  begin
    perform public.football_s1_manage('draw',null);
    raise exception 'open registration accepted atomic draw';
  exception when invalid_parameter_value then null;
  end;
  begin
    insert into public.competition_snapshots(tournament_id,snapshot,updated_by,updated_at)
    values ('a20caa80-e075-47e1-8441-a06778f49f70','{}',auth.uid(),now());
    raise exception 'direct snapshot insert circumvented the RPC';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;
update public.tournaments set registration_ends_at=now()-interval '1 minute' where id='a20caa80-e075-47e1-8441-a06778f49f70';

set role authenticated;
do $$
declare
  response jsonb;
  version timestamptz;
  groups jsonb;
  home_id text;
  away_id text;
  scores jsonb := '[[1,0],[0,1],[1,1],[2,1],[0,0],[2,0]]';
  score jsonb;
  match_no integer := 0;
  official jsonb;
  expected uuid[] := array[md5('entry3')::uuid,md5('entry1')::uuid,md5('entry7')::uuid,md5('entry5')::uuid];
  actual uuid[];
begin
  select jsonb_agg(group_row order by group_no) into groups from (
    select group_no,jsonb_build_object('name',group_no::text,'players',jsonb_agg(jsonb_build_object('id',md5('entry'||n)::uuid) order by n)) group_row
    from generate_series(1,8) n cross join lateral (select (n-1)/4+1 as group_no) g
    group by group_no
  ) grouped;
  begin
    perform public.tournament_knockout_create_draw('a20caa80-e075-47e1-8441-a06778f49f70');
    raise exception 'random official football draw allowed';
  exception when invalid_parameter_value then null;
  end;
  response := public.football_s1_manage('draw',null,jsonb_build_object('groups',groups));
  version := (response->>'updated_at')::timestamptz;
  begin
    perform public.football_s1_manage('draw',null,jsonb_build_object('groups',groups));
    raise exception 'stale draw accepted';
  exception when serialization_failure then null;
  end;
  begin
    perform public.football_s1_manage('bracket',version);
    raise exception 'incomplete groups generated a bracket';
  exception when invalid_parameter_value then null;
  end;
  -- Complete both groups with draws, then prove unresolved qualification is rejected.
  for group_index in 0..1 loop
    for home_index in 0..2 loop
      for away_index in home_index+1..3 loop
        home_id := groups->group_index->'players'->home_index->>'id';
        away_id := groups->group_index->'players'->away_index->>'id';
        response := public.football_s1_manage('result',version,jsonb_build_object(
          'matchKey',replace(jsonb_build_array(home_id,away_id)::text,', ',','),'home',0,'away',0));
        version := (response->>'updated_at')::timestamptz;
      end loop;
    end loop;
  end loop;
  begin
    perform public.football_s1_manage('bracket',version);
    raise exception 'unresolved tie generated a bracket';
  exception when invalid_parameter_value then null;
  end;
  for group_index in 0..1 loop
    for home_index in 0..2 loop
      for away_index in home_index+1..3 loop
        home_id := groups->group_index->'players'->home_index->>'id';
        away_id := groups->group_index->'players'->away_index->>'id';
        score := scores->(match_no%6);
        response := public.football_s1_manage('result',version,jsonb_build_object(
          'matchKey',replace(jsonb_build_array(home_id,away_id)::text,', ',','),'home',score->0,'away',score->1));
        version := (response->>'updated_at')::timestamptz;
        match_no := match_no+1;
      end loop;
    end loop;
  end loop;
  begin
    perform public.football_s1_manage('draw',version,jsonb_build_object('groups',groups));
    raise exception 'played group draw overwritten';
  exception when invalid_parameter_value then null;
  end;
  response := public.football_s1_manage('bracket',version);
  version := (response->>'updated_at')::timestamptz;
  official := public.tournament_knockout_admin_snapshot('a20caa80-e075-47e1-8441-a06778f49f70');
  select array_agg((slot->>'registration_id')::uuid) into actual
  from jsonb_array_elements(official->'draw'->'matches') m
  cross join lateral (values(m->'slot_one'),(m->'slot_two')) slots(slot)
  where slot ? 'registration_id';
  if not (actual @> expected and actual <@ expected and cardinality(actual)=4)
      or official->'draw'->'matches'->0->'slot_two'->>'registration_id' <> md5('entry5')::uuid::text
      or not exists (select 1 from jsonb_array_elements(official->'draw'->'matches') m where m->>'stage'='third_place') then
    raise exception 'official slots do not match standings and cross-group seeds';
  end if;
  perform public.tournament_knockout_save_result('a20caa80-e075-47e1-8441-a06778f49f70','R4-1',3,1,'');
  begin
    perform public.football_s1_manage('bracket',version);
    raise exception 'locked bracket recreated';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.football_s1_manage('result',version,jsonb_build_object('matchKey','unused','home',1,'away',0));
    raise exception 'a group result changed after bracket lock';
  exception when invalid_parameter_value then null;
  end;
  if public.tournament_knockout_public_bracket('a20caa80-e075-47e1-8441-a06778f49f70') is not null then
    raise exception 'hidden official bracket became public';
  end if;
  update public.competition_snapshots set snapshot='{}' where tournament_id='a20caa80-e075-47e1-8441-a06778f49f70';
  if found then raise exception 'direct football snapshot update succeeded'; end if;
end;
$$;
reset role;
select 'FOOTBALL_S1_R03_PASS';
