\set ON_ERROR_STOP on
-- Reuse CM27's synthetic schema, no production data.
do $roles$ begin
 if not exists(select from pg_roles where rolname='p08_match_writer') then create role p08_match_writer; end if;
 if not exists(select from pg_roles where rolname='p08_ir_service') then create role p08_ir_service; end if;
end $roles$;
alter table public.registration_members add column display_name text;
create table public.profiles(id uuid primary key,plato_id text not null);
\ir ../ops/universal-tournament/p05/20261216040000_adaptive_admin_candidate.sql
\ir ../ops/universal-tournament/p08/CM28-REGISTRATION-ELIGIBILITY-CANDIDATE.sql
begin;
grant usage on schema public,private,auth to p08_ir_service;
grant select on public.plato_land_league_series,private.p02_league_game to p08_ir_service;
grant execute on function private.p02_is_eligible(uuid,text),private.plato_land_check_suspension(uuid,text) to p08_ir_service;
insert into public.user_roles values(fi(90),'owner'),(fi(91),'manager');
insert into private.p02_league_game(league_code,game_code,game_label) values('official_cm28_fixture','cm28_fixture','Synthetic game');
insert into private.p02_external_series(id,league_code,series_number,series_name,lifecycle_status) values
 (fi(28001),'official_cm28_fixture',1,'Source 1','started'),
 (fi(28002),'official_cm28_fixture',2,'Target 2','planned'),
 (fi(28003),'official_cm28_fixture',3,'Target 3','planned'),
 (fi(28004),'official_mench',2,'Other game 2','planned');
insert into public.tournaments(id,game_type,status,capacity,platform_settings) values
 (fi(28101),'cm28_fixture','draft',1,'{"progression":"knockout_only","capacity_unit":"players","reserve_enabled":true}'),
 (fi(28102),'cm28_fixture','draft',2,'{"progression":"knockout_only","capacity_unit":"teams","participation":"team","teamSize":2,"reserve_enabled":true}'),
 (fi(28103),'mench','draft',2,'{"progression":"knockout_only","capacity_unit":"players","reserve_enabled":true}');
create function pg_temp.cm28rules(game text,unit text) returns jsonb language sql as $$
 select jsonb_build_object('game_code',game,'capacity_unit',unit) ||
 '{"schema_version":1,"rules_revision":1,"format":"knockout_only","seeding":"random","knockout":{"third_place":true,"allow_bye":true,"score":{"min":0,"max":7,"winner_min":5,"loser_max":4,"allow_draw":false,"winner_method":"score","no_show":"manual_review"},"stage_scores":{}},"team":{"roster_changes":"replace_member_before_lock"}}'::jsonb
$$;
select set_config('fixture.uid',fi(90)::text,true),set_config('fixture.role','owner',true);
select public.p02_activate_registration(fi(28101),fi(28002),pg_temp.cm28rules('cm28_fixture','players'));
select public.p02_activate_registration(fi(28102),fi(28003),pg_temp.cm28rules('cm28_fixture','teams'));
select public.p02_activate_registration(fi(28103),fi(28004),pg_temp.cm28rules('mench','players'));
select set_config('fixture.role','manager',true);
do $$ begin
 update public.tournaments set status='published',registration_open=true where id=fi(28101);
 raise exception 'nonowner published';
exception when insufficient_privilege then null;
end $$;
select set_config('fixture.role','owner',true);
update public.tournaments set status='published',registration_open=true where id in (fi(28101),fi(28102),fi(28103));
-- Synthetic cases, same ledger already covered by CM27's issuance test.
insert into public.plato_land_suspension_records(id,plato_id,external_source_series_id,record_status,created_by,reason,target_league_code,target_numbers)
 values(fi(28501),'Blocked',fi(28001),'active',fi(90),'Synthetic case','official_cm28_fixture',array[2,3]);
insert into public.profiles values(fi(28301),'Main'),(fi(28302),'Head'),(fi(28303),'Next'),(fi(28304),'Blocked'),(fi(28305),'CaptainTeam');
select set_config('fixture.role','player',true),set_config('fixture.uid',fi(28304)::text,true);
do $$ begin
 insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
 values(fi(28204),fi(28101),fi(28304),'Blocked','individual');
 raise exception 'suspended individual accepted';
exception when insufficient_privilege then null;
end $$;
do $$ begin
 insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
 values(fi(28204),fi(28101),fi(28304),'blocked','individual');
 raise exception 'case mismatch bypassed exact profile';
exception when insufficient_privilege then null;
end $$;
-- Same player is eligible in the unrelated Mench series.
insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
 values(fi(28204),fi(28103),fi(28304),'Blocked','individual');
insert into public.registration_members(registration_id,tournament_id,plato_id,is_captain)
 values(fi(28204),fi(28103),'Blocked',true);
select set_config('fixture.uid',fi(28301)::text,true);
insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
 values(fi(28201),fi(28101),fi(28301),'Main','individual');
insert into public.registration_members(registration_id,tournament_id,plato_id,is_captain) values(fi(28201),fi(28101),'Main',true);
select set_config('fixture.uid',fi(28302)::text,true);
insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
 values(fi(28202),fi(28101),fi(28302),'Head','individual');
insert into public.registration_members(registration_id,tournament_id,plato_id,is_captain) values(fi(28202),fi(28101),'Head',true);
select set_config('fixture.uid',fi(28303)::text,true);
insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
 values(fi(28203),fi(28101),fi(28303),'Next','individual');
insert into public.registration_members(registration_id,tournament_id,plato_id,is_captain) values(fi(28203),fi(28101),'Next',true);
set constraints all immediate;
set constraints all deferred;
insert into public.plato_land_suspension_records(id,plato_id,external_source_series_id,record_status,created_by,reason,target_league_code,target_numbers)
 values(fi(28502),'Head',fi(28001),'active',fi(90),'Late suspension','official_cm28_fixture',array[2,3]);
select set_config('fixture.uid',fi(91)::text,true),set_config('fixture.role','manager',true),set_config('fixture.managed',fi(28101)::text,true);
set local role authenticated;
select public.review_tournament_registration(fi(28201),false);
reset role;
do $$ begin
 if not exists(select from public.registrations where id=fi(28201) and status='rejected')
 or not exists(select from public.registrations where id=fi(28202) and is_reserve and reserve_position=1)
 or not exists(select from public.registrations where id=fi(28203) and not is_reserve and reserve_position is null)
 then raise exception 'reserve eligibility or queue history broken'; end if;
end $$;
select set_config('fixture.uid',fi(28305)::text,true),set_config('fixture.role','player',true);
do $$ begin
 insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
 values(fi(28205),fi(28102),fi(28305),'CaptainTeam','team');
 insert into public.registration_members(registration_id,tournament_id,plato_id,is_captain)
 values(fi(28205),fi(28102),'CaptainTeam',true),(fi(28205),fi(28102),'Blocked',false);
 raise exception 'suspended teammate accepted';
exception when insufficient_privilege then null;
end $$;
insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
 values(fi(28205),fi(28102),fi(28305),'CaptainTeam','team');
insert into public.registration_members(registration_id,tournament_id,plato_id,is_captain)
 values(fi(28205),fi(28102),'CaptainTeam',true),(fi(28205),fi(28102),'AllowedMate',false);
set constraints all immediate;
select set_config('fixture.uid',fi(90)::text,true),set_config('fixture.role','owner',true);
do $$ begin
 begin
 perform private.p05_replace_member(fi(28102),fi(28205),'AllowedMate','Blocked','Blocked','Synthetic');
 raise exception 'suspended replacement accepted';
 exception when insufficient_privilege then null; end;
 if not exists(select from public.registration_members where registration_id=fi(28205) and plato_id='AllowedMate')
 or exists(select from private.p05_member_history where registration_id=fi(28205)) then raise exception 'failed replacement not atomic'; end if;
 perform private.p05_replace_member(fi(28102),fi(28205),'AllowedMate','AllowedNew','Allowed','Synthetic');
 if not exists(select from public.registration_members where registration_id=fi(28205) and plato_id='AllowedNew')
 or (select count(*) from private.p05_member_history where registration_id=fi(28205))<>1 then raise exception 'eligible replacement failed'; end if;
 if not exists(select from pg_locks where pid=pg_backend_pid() and locktype='advisory' and granted) then raise exception 'eligibility lock missing'; end if;
end $$;
set local role p08_ir_service;
do $$ begin
 if private.p02_is_eligible(fi(28002),'Head') is distinct from false
 or private.p02_is_eligible(fi(28002),'Next') is distinct from true
 or private.p02_is_eligible(fi(28002),'Arbitrary') is distinct from false
 or private.p02_is_eligible(fi(28004),'Blocked') is distinct from true
 or has_table_privilege('private.p02_external_series','SELECT')
 or has_table_privilege('public.plato_land_suspension_records','SELECT')
 then raise exception 'scoped service projection broken'; end if;
end $$;
select set_config('fixture.role','manager',true),set_config('fixture.uid',fi(91)::text,true),set_config('fixture.managed',fi(28103)::text,true);
do $$ begin
 if private.p02_is_eligible(fi(28002),'Next') is distinct from false
 or private.p02_is_eligible(fi(28004),'Blocked') is distinct from true then raise exception 'manager scope leaked'; end if;
end $$;
reset role;
rollback;
select 'P08_CM28_REGISTRATION_ELIGIBILITY_PASS' as result;
