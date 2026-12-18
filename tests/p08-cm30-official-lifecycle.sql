\set ON_ERROR_STOP on
-- Reuse CM28's committed synthetic schema. The stage rows here are fixtures,
-- not a second test of the already-tested draw or group algorithms.
create table private.p03_group_stage (
 tournament_id uuid primary key references private.p02_registration_config(tournament_id),
 revision integer not null default 0, finalized boolean not null default false, groups jsonb not null
);
alter table public.matches add column p03_group_id text;
alter table public.tournament_knockout_draws add column draw jsonb;
\ir ../ops/universal-tournament/p08/CM30-OFFICIAL-LIFECYCLE-CANDIDATE.sql
begin;
insert into public.user_roles values(fi(90),'owner'),(fi(91),'manager');
insert into private.p02_league_game(league_code,game_code,game_label) values('official_cm30_fixture','cm30_fixture','Synthetic lifecycle');
insert into private.p02_external_series(id,league_code,series_number,series_name,lifecycle_status) values
 (fi(30001),'official_cm30_fixture',1,'Prior source','started'),
 (fi(30002),'official_cm30_fixture',2,'Knockout','planned'),
 (fi(30003),'official_cm30_fixture',3,'Groups','planned'),
 (fi(30004),'official_cm30_fixture',4,'Cancellation','planned');
insert into public.tournaments(id,game_type,status,capacity,platform_settings) values
 (fi(30101),'cm30_fixture','draft',2,'{"progression":"knockout_only","capacity_unit":"players","reserve_enabled":true}'),
 (fi(30102),'cm30_fixture','draft',4,'{"progression":"groups_knockout","capacity_unit":"players","reserve_enabled":true}'),
 (fi(30103),'cm30_fixture','draft',2,'{"progression":"knockout_only","capacity_unit":"players","reserve_enabled":true}'),
 (fi(30104),'mench','published',2,'{}'),
 (fi(30105),'backgammon','draft',2,'{"progression":"knockout_only","capacity_unit":"players","reserve_enabled":true}');
insert into public.plato_land_league_series(id,league_code,series_number,lifecycle_status) values(fi(30005),'official_backgammon',5,'planned');
create function pg_temp.cm30rules(mode text) returns jsonb language sql as $$
 select jsonb_build_object('format',mode) ||
 '{"game_code":"cm30_fixture","capacity_unit":"players","schema_version":1,"rules_revision":1,"seeding":"random","knockout":{"third_place":false,"allow_bye":true,"score":{"min":0,"max":7,"winner_min":5,"loser_max":4,"allow_draw":false,"winner_method":"score","no_show":"manual_review"},"stage_scores":{}}}'::jsonb
 || case when mode='groups_knockout' then
 '{"group":{"size":2,"qualifiers":1,"legs":1,"score":{"min":0,"max":7,"winner_min":5,"loser_max":4,"allow_draw":false,"winner_method":"score","no_show":"manual_review"},"unresolved_tie":"hold","points":{"win":3,"draw":0,"loss":0},"tie_breakers":["head_to_head"]}}'::jsonb else '{}'::jsonb end
$$;
select set_config('fixture.uid',fi(90)::text,true),set_config('fixture.role','owner',true);
select public.p02_activate_registration(fi(30101),fi(30002),pg_temp.cm30rules('knockout_only'));
select public.p02_activate_registration(fi(30102),fi(30003),pg_temp.cm30rules('groups_knockout'));
select public.p02_activate_registration(fi(30103),fi(30004),pg_temp.cm30rules('knockout_only'));
select public.p02_activate_registration(fi(30105),fi(30005),pg_temp.cm30rules('knockout_only')||'{"game_code":"backgammon"}');
do $$ begin
 begin
 update public.tournaments set status='ongoing' where id=fi(30101);
 raise exception 'draft start accepted';
 exception when object_not_in_prerequisite_state then null; end;
end $$;
update public.tournaments set status='published',registration_open=true where id in (fi(30101),fi(30102));
do $$ begin
 if exists(select from private.p02_external_suspension_sources() where id in (fi(30002),fi(30003))) then
 raise exception 'published source leaked'; end if;
 begin
 update public.tournaments set status='ongoing',registration_open=false where id=fi(30101);
 raise exception 'start without prior close/lock accepted';
 exception when object_not_in_prerequisite_state then null; end;
 begin
 update public.tournaments set status='completed',registration_open=false where id=fi(30101);
 raise exception 'finish without start accepted';
 exception when object_not_in_prerequisite_state then null; end;
 begin
 update public.tournaments set platform_settings=platform_settings||'{"p05_archived":true}' where id=fi(30101);
 raise exception 'early archive accepted';
 exception when object_not_in_prerequisite_state then null; end;
end $$;
insert into public.profiles values(fi(30301),'First'),(fi(30302),'Second'),(fi(30303),'Third'),(fi(30304),'Fourth'),(fi(30305),'Fifth'),(fi(30306),'Sixth');
select set_config('fixture.role','player',true);
do $$ declare i int; tid uuid; name text; begin
 for i in 1..6 loop
 tid:=case when i<=2 then fi(30101) else fi(30102) end;
 name:=(array['First','Second','Third','Fourth','Fifth','Sixth'])[i];
 perform set_config('fixture.uid',fi(30300+i)::text,true);
 insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
 values(fi(30200+i),tid,fi(30300+i),name,'individual');
 insert into public.registration_members(registration_id,tournament_id,plato_id,is_captain)
 values(fi(30200+i),tid,name,true);
 end loop;
end $$;
set constraints all immediate;
select set_config('fixture.uid',fi(90)::text,true),set_config('fixture.role','owner',true);
select public.review_tournament_registration(fi(30201),true);
select public.review_tournament_registration(fi(30202),true);
select public.review_tournament_registration(fi(30203),true);
select public.review_tournament_registration(fi(30204),true);
select public.review_tournament_registration(fi(30205),true);
select public.review_tournament_registration(fi(30206),true);
update public.tournaments set registration_open=false where id in (fi(30101),fi(30102));
select public.p02_lock_registration_roster(fi(30101));
select public.p02_lock_registration_roster(fi(30102));
do $$ begin
 begin
 update public.tournaments set status='ongoing' where id=fi(30101);
 raise exception 'start without draw accepted';
 exception when object_not_in_prerequisite_state then null; end;
 begin
 update public.tournaments set status='ongoing' where id=fi(30102);
 raise exception 'start without group schedule accepted';
 exception when object_not_in_prerequisite_state then null; end;
end $$;
insert into public.tournament_knockout_draws(tournament_id,draw)
 values(fi(30101),'{"p04_revision":1,"matches":[{"key":"F","winner_registration_id":null}]}');
insert into private.p03_group_stage(tournament_id,groups) values(fi(30102),'[{"id":"A"},{"id":"B"}]');
insert into public.matches(tournament_id,p03_group_id) values(fi(30102),'A'),(fi(30102),'B');
select set_config('fixture.uid',fi(91)::text,true),set_config('fixture.role','manager',true);
do $$ begin
 update public.tournaments set status='ongoing' where id=fi(30101);
 raise exception 'manager official start accepted';
exception when insufficient_privilege then null;
end $$;
select set_config('fixture.uid',fi(90)::text,true),set_config('fixture.role','owner',true);
savepoint late_case;
insert into public.plato_land_suspension_records(id,plato_id,external_source_series_id,record_status,created_by,reason,target_league_code,target_numbers)
 values(fi(30501),'First',fi(30001),'active',fi(90),'Synthetic late suspension','official_cm30_fixture',array[2,3]);
do $$ begin
 update public.tournaments set status='ongoing' where id=fi(30101);
 raise exception 'late suspension ignored at start';
exception when insufficient_privilege then null;
end $$;
rollback to late_case;
-- Model the existing permitted owner status write; same trigger used by API.
update public.tournaments set status='ongoing' where id in (fi(30101),fi(30102));
do $$ begin
 if (select count(*) from private.p02_external_suspension_sources() where id in (fi(30002),fi(30003)))<>2
 or (select count(*) from private.p02_external_suspension_players(fi(30002)))<>2
 or (select count(*) from private.p02_external_suspension_players(fi(30003)))<>4
 then raise exception 'started source missing or roster incorrect'; end if;
 begin
 update public.tournaments set registration_open=true where id=fi(30101);
 raise exception 'reopen after start accepted';
 exception when object_not_in_prerequisite_state then null; end;
 begin
 update public.tournaments set status='published' where id=fi(30101);
 raise exception 'reversal after start accepted';
 exception when object_not_in_prerequisite_state then null; end;
 begin
 update public.tournaments set status='completed' where id=fi(30101);
 raise exception 'finish incomplete final accepted';
 exception when object_not_in_prerequisite_state then null; end;
end $$;
update public.tournament_knockout_draws set draw=jsonb_build_object('p04_revision',2,'matches',jsonb_build_array(jsonb_build_object('key','F','winner_registration_id',fi(30201))))
 where tournament_id=fi(30101);
insert into public.tournament_knockout_draws(tournament_id,draw)
 values(fi(30102),jsonb_build_object('p04_revision',2,'matches',jsonb_build_array(jsonb_build_object('key','F','winner_registration_id',fi(30203)))));
do $$ begin
 update public.tournaments set status='completed' where id=fi(30102);
 raise exception 'finish without finalized group accepted';
exception when object_not_in_prerequisite_state then null;
end $$;
update private.p03_group_stage set finalized=true where tournament_id=fi(30102);
update public.tournaments set status='completed' where id in (fi(30101),fi(30102));
do $$ begin
 if (select count(*) from private.p02_external_series where id in (fi(30002),fi(30003)) and lifecycle_status='completed')<>2 then
 raise exception 'completed lifecycle mismatch'; end if;
end $$;
update public.tournaments set platform_settings=platform_settings||'{"p05_archived":true}' where id in (fi(30101),fi(30102));
do $$ begin
 if (select count(*) from private.p02_external_series where id in (fi(30002),fi(30003)) and lifecycle_status='archived')<>2
 or (select count(*) from private.p02_external_suspension_sources() where id in (fi(30002),fi(30003)))<>2 then
 raise exception 'archive loses official source'; end if;
 begin
 update public.tournaments set platform_settings=platform_settings-'p05_archived' where id=fi(30101);
 raise exception 'unarchive accepted';
 exception when object_not_in_prerequisite_state then null; end;
end $$;
update public.tournaments set status='cancelled' where id=fi(30103);
-- Legacy/unlinked tournament remains independent of the external lifecycle.
update public.tournaments set status='ongoing' where id=fi(30104);
update public.tournaments set status='published',registration_open=true where id=fi(30105);
update public.tournaments set status='completed',registration_open=false where id=fi(30105);
do $$ begin
 if (select lifecycle_status from private.p02_external_series where id=fi(30004))<>'cancelled'
 or exists(select from private.p02_external_suspension_sources() where id=fi(30004))
 or (select status from public.tournaments where id=fi(30104))<>'ongoing'
 or (select status from public.tournaments where id=fi(30105))<>'completed'
 or (select lifecycle_status from public.plato_land_league_series where id=fi(30005))<>'planned' then
 raise exception 'pre-start cancellation or legacy independence failed'; end if;
end $$;
rollback;
select 'P08_CM30_OFFICIAL_LIFECYCLE_PASS' as result;
