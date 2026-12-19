\set ON_ERROR_STOP on
begin;
insert into public.tournaments(id,game_type,status,capacity,platform_settings) values
 (fi(1),'backgammon','draft',1,'{"progression":"groups_knockout","capacity_unit":"teams","participation":"team","teamSize":"2","reserve_enabled":true}'),
 (fi(2),'mench','published',1,'{}'),
 (fi(3),'backgammon','draft',1,'{"progression":"groups_knockout","capacity_unit":"teams","participation":"team","teamSize":"2","reserve_enabled":true}');
insert into public.plato_land_league_series values (fi(10),'official_backgammon',7,'planned',null,null);
create function pg_temp.rules() returns jsonb language sql as $$
 select '{"schema_version":1,"rules_revision":1,"game_code":"backgammon","format":"groups_knockout","capacity_unit":"teams","seeding":"ranked","knockout":{"third_place":true,"allow_bye":false,"score":{"min":0,"max":7,"winner_min":5,"loser_max":4,"allow_draw":false,"winner_method":"score","no_show":"manual_review"},"stage_scores":{}},"group":{"score":{"min":0,"max":7,"winner_min":5,"loser_max":4,"allow_draw":false,"winner_method":"score","no_show":"manual_review"},"unresolved_tie":"hold","size":4,"legs":1,"qualifiers":2,"points":{"win":3,"draw":0,"loss":0},"tie_breakers":["head_to_head"]}}'::jsonb
$$;
select set_config('fixture.uid',fi(90)::text,true),set_config('fixture.role','manager',true);
set local role authenticated;
do $$ begin
  perform public.p02_activate_registration(fi(1),fi(10),pg_temp.rules());
  raise exception 'Non-owner activated P02';
exception when insufficient_privilege then null;
end $$;
reset role;
select set_config('fixture.role','owner',true);
do $$ begin
  perform public.p02_activate_registration(fi(1),fi(10),jsonb_set(pg_temp.rules(),'{group,qualifiers}','4'));
  raise exception 'Invalid rules accepted';
exception when check_violation then null;
end $$;
select public.p02_activate_registration(fi(1),fi(10),pg_temp.rules());
do $$ begin
  perform public.p02_activate_registration(fi(3),fi(10),pg_temp.rules());
  raise exception 'Double-mapped series';
exception when unique_violation then null;
end $$;
update public.tournaments set status='published',registration_open=true where id in (fi(1),fi(2));
insert into private.fixture_suspensions values(fi(10),'SuspendedMate');

set local role authenticated;
select set_config('fixture.uid',fi(21)::text,true);
insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
 values (fi(31),fi(1),fi(21),'CaptainA','team');
insert into public.registration_members values (fi(31),fi(1),'CaptainA',true),(fi(31),fi(1),'MateA',false);
set constraints p02_registration_check,p02_registration_members_check immediate;
set constraints p02_registration_check,p02_registration_members_check deferred;

select set_config('fixture.uid',fi(22)::text,true);
do $$ begin
  insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
    values(fi(32),fi(1),fi(22),'CaptainB','team');
  insert into public.registration_members values(fi(32),fi(1),'CaptainB',true),(fi(32),fi(1),'SuspendedMate',false);
  raise exception 'Suspended reserve teammate accepted';
exception when insufficient_privilege then null;
end $$;
do $$ begin
  insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
    values(fi(32),fi(1),fi(22),'CaptainB','team');
  insert into public.registration_members values(fi(32),fi(1),'CaptainB',true),(fi(32),fi(1),'mateA',false);
  set constraints p02_registration_check,p02_registration_members_check immediate;
  raise exception 'Cross-team duplicate accepted';
exception when unique_violation then null;
end $$;
insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
 values(fi(32),fi(1),fi(22),'CaptainB','team');
insert into public.registration_members values(fi(32),fi(1),'CaptainB',true),(fi(32),fi(1),'MateB',false);
set constraints p02_registration_check,p02_registration_members_check immediate;
set constraints p02_registration_check,p02_registration_members_check deferred;
select set_config('fixture.uid',fi(23)::text,true);
insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
 values(fi(33),fi(1),fi(23),'CaptainC','team');
insert into public.registration_members values(fi(33),fi(1),'CaptainC',true),(fi(33),fi(1),'MateC',false);
select set_config('fixture.uid',fi(24)::text,true);
insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
 values(fi(34),fi(1),fi(24),'CaptainD','team');
insert into public.registration_members values(fi(34),fi(1),'CaptainD',true),(fi(34),fi(1),'MateD',false);
set constraints p02_registration_check,p02_registration_members_check immediate;
reset role;
insert into private.fixture_suspensions values(fi(10),'MateB');
savepoint no_eligible_reserve;
insert into private.fixture_suspensions values(fi(10),'MateC'),(fi(10),'MateD');
select public.review_tournament_registration(fi(31),false);
do $$ begin
  if not exists(select 1 from public.registrations where id=fi(31) and status='rejected')
     or (select count(*) from public.registrations where tournament_id=fi(1) and status='pending' and is_reserve) <> 3 then
    raise exception 'Rejection failed with no eligible reserve';
  end if;
end $$;
rollback to no_eligible_reserve;
select set_config('fixture.role','manager',true),set_config('fixture.managed',fi(2)::text,true);
set local role authenticated;
do $$ begin
  perform public.review_tournament_registration(fi(31),true);
  raise exception 'Other tournament manager approved';
exception when insufficient_privilege then null;
end $$;
select set_config('fixture.managed',fi(1)::text,true);
select public.review_tournament_registration(fi(31),false);
select public.review_tournament_registration(fi(33),true);
reset role;
do $$ begin
  if not exists(select 1 from public.registrations where id=fi(31) and status='rejected')
     or not exists(select 1 from public.registrations where id=fi(32) and is_reserve and reserve_position=1 and status='pending')
     or not exists(select 1 from public.registrations where id=fi(34) and is_reserve and reserve_position=3 and status='pending') then
    raise exception 'Rejection or queue history changed';
  end if;
end $$;
update public.plato_land_league_series set lifecycle_status='started' where id=fi(10);
do $$ begin
  update public.registrations set status='rejected' where id=fi(34);
  raise exception 'Roster changed after official start';
exception when object_not_in_prerequisite_state then null;
end $$;
select set_config('fixture.role','owner',true);
select public.p02_lock_registration_roster(fi(1));
do $$ begin
  if (select registration_open from public.tournaments where id=fi(1))
     or exists(select 1 from public.registrations where id=fi(33) and (is_reserve or status<>'approved')) then
    raise exception 'Roster promotion or lock inconsistent';
  end if;
  begin
    update public.tournaments set registration_open=true where id=fi(1);
    raise exception 'Locked roster reopened';
  exception when object_not_in_prerequisite_state then null;
  end;
end $$;
insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
 values(fi(40),fi(2),fi(22),'LegacyMench','individual');
set constraints all immediate;
rollback;
