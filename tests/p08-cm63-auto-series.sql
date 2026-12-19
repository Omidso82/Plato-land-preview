\set ON_ERROR_STOP on
-- Isolated synthetic P02 fixture (no production access).
alter table public.plato_land_league_series alter column id set default gen_random_uuid();
alter table public.plato_land_league_series add column series_name text, add column registration_status text, add column created_by uuid;
alter table public.plato_land_league_series add unique(series_number);
grant usage on schema private to p08_ir_service;
create function public.cm63_rules(game text,fmt text default 'knockout_only') returns jsonb language sql immutable as $$
 select jsonb_build_object('schema_version',1,'rules_revision',1,'game_code',game,'capacity_unit','players','seeding','random','format',fmt,
   'knockout',jsonb_build_object('third_place',false,'allow_bye',true,'stage_scores','{}'::jsonb,
    'score','{"min":0,"max":7,"winner_min":1,"loser_max":6,"allow_draw":false,"winner_method":"score","no_show":"forfeit"}'::jsonb))
  ||case when fmt='groups_knockout' then '{"group":{"size":4,"qualifiers":2,"legs":1,"points":{"win":3,"draw":1,"loss":0},"tie_breakers":["head_to_head"],"unresolved_tie":"hold","score":{"min":0,"max":7,"winner_min":1,"loser_max":6,"allow_draw":true,"winner_method":"score","no_show":"forfeit"}}}'::jsonb else '{}'::jsonb end
$$;
insert into private.p02_league_game(league_code,game_code,game_label) values
 ('official_monster','monster','Monster'),('official_fixture','fixture','Fixture'),('official_rollback','rollback','Rollback'),('official_race','race','Race');
insert into public.plato_land_league_series(id,league_code,series_number,lifecycle_status,registration_source_table,registration_source_key,series_name) values
 (fi(3),'official_backgammon',3,'archived','legacy','3','3'),(fi(4),'official_backgammon',4,'started','legacy','4','4'),
 (fi(5),'official_backgammon',5,'planned',null,null,'5');
insert into private.p02_external_series(id,league_code,series_number,series_name,lifecycle_status)
 values(fi(20),'official_monster',1,'Monster 1','started');
insert into public.tournaments(id,game_type,status,platform_settings) values
 (fi(20),'monster','ongoing','{"progression":"knockout_only","capacity_unit":"players"}'),
 (fi(21),'monster','draft','{"progression":"groups_knockout","capacity_unit":"players"}'),
 (fi(22),'monster','draft','{"progression":"knockout_only","capacity_unit":"players"}'),
 (fi(30),'football','draft','{"progression":"groups_knockout","capacity_unit":"players"}'),
 (fi(31),'football','draft','{"progression":"groups_knockout","capacity_unit":"players"}'),
 (fi(40),'mench','draft','{"progression":"knockout_only","capacity_unit":"players"}'),
 (fi(50),'backgammon','draft','{"progression":"groups_knockout","capacity_unit":"players"}'),
 (fi(60),'fixture','draft','{"progression":"knockout_only","capacity_unit":"players"}'),
 (fi(70),'rollback','published','{"progression":"knockout_only","capacity_unit":"players"}'),
 (fi(71),'rollback','draft','{"progression":"knockout_only","capacity_unit":"players"}'),
 (fi(80),'race','draft','{"progression":"knockout_only","capacity_unit":"players"}'),
 (fi(81),'race','draft','{"progression":"knockout_only","capacity_unit":"players"}');
insert into private.p02_registration_config(tournament_id,external_series_id,rules) values(fi(20),fi(20),cm63_rules('monster'));
\ir ../ops/universal-tournament/p08/CM63-AUTO-SERIES-CANDIDATE.sql
\ir ../ops/universal-tournament/p08/CM63-AUTO-SERIES-ROLLBACK.sql
\ir ../ops/universal-tournament/p08/CM63-AUTO-SERIES-CANDIDATE.sql
do $$ begin
 if has_table_privilege('p08_ir_service','private.p10_series_display','SELECT') or has_table_privilege('p08_ir_service','private.p10_series_display','INSERT')
   or has_function_privilege('anon','private.p10_activate_auto_series(uuid,jsonb,uuid)','EXECUTE')
   or has_function_privilege('authenticated','private.p10_activate_auto_series(uuid,jsonb,uuid)','EXECUTE')
   or has_function_privilege('service_role','private.p10_activate_auto_series(uuid,jsonb,uuid)','EXECUTE')
   or has_function_privilege('authenticated','private.p10_read_display_series(uuid)','EXECUTE') then
   raise exception 'Excessive privileges';
 end if;
end $$;
set role p08_ir_service;
select set_config('fixture.uid',fi(90)::text,false),set_config('fixture.role','manager',false);
do $$ begin
 begin perform private.p10_activate_auto_series(fi(30),cm63_rules('football','groups_knockout'));raise exception 'Nonowner accepted';exception when insufficient_privilege then null;end;
end $$;
select set_config('fixture.role','owner',false);
do $$ begin
 if private.p10_activate_auto_series(fi(30),cm63_rules('football','groups_knockout'))<>1 then raise exception 'Football first';end if;
 begin perform private.p10_activate_auto_series(fi(31),cm63_rules('football','groups_knockout'));raise exception 'Duplicate pending accepted';exception when object_not_in_prerequisite_state then null;end;
 if private.p10_activate_auto_series(fi(40),cm63_rules('mench'))<>2 then raise exception 'Mench history';end if;
 if private.p10_activate_auto_series(fi(50),cm63_rules('backgammon','groups_knockout'),fi(5))<>5 then raise exception 'Backgammon planned series';end if;
 if private.p10_activate_auto_series(fi(21),cm63_rules('monster','groups_knockout'))<>1 then raise exception 'Monster independent display';end if;
 begin perform private.p10_activate_auto_series(fi(22),cm63_rules('monster'));raise exception 'Skipped pending series via format switch';exception when object_not_in_prerequisite_state then null;end;
 if private.p10_activate_auto_series(fi(60),cm63_rules('fixture'))<>1 then raise exception 'Future approved game';end if;
 begin perform private.p10_activate_auto_series(fi(70),cm63_rules('rollback'));raise exception 'Invalid draft accepted';exception when object_not_in_prerequisite_state then null;end;
 if private.p10_activate_auto_series(fi(71),cm63_rules('rollback'))<>1 then raise exception 'Failed operation consumed number';end if;
 if private.p10_read_display_series(fi(30))<>1 then raise exception 'Display number missing';end if;
end $$;
select set_config('fixture.role','manager',false);
do $$ begin
 if private.p10_read_display_series(fi(30)) is not null then raise exception 'Unauthorized display';end if;
end $$;
reset role;
do $$ begin
 if (select technical_number from private.p10_series_display where tournament_id=fi(21))<>2 then raise exception 'Monster technical continuity';end if;
 if (select technical_number from private.p10_series_display where tournament_id=fi(40))<>2 then raise exception 'Mench technical continuity';end if;
 if (select series_id from private.p02_registration_config where tournament_id=fi(50))<>fi(5) then raise exception 'Existing planned ID changed';end if;
 if (select count(*) from private.p02_registration_config)<>7 then raise exception 'Wrong config count';end if;
 if (select count(*) from private.p10_series_display)<>6 then raise exception 'Wrong display count';end if;
 if (select status from public.tournaments where id=fi(20))<>'ongoing' then raise exception 'Existing tournament changed';end if;
 if exists(select from private.p02_registration_config where tournament_id in(fi(22),fi(31),fi(70))) then raise exception 'Failed allocations persisted';end if;
 if private.p02_suspension_target_numbers('official_monster',1)<>array[2,3] then raise exception 'Suspension sequence changed';end if;
end $$;
\echo CM63 AUTO SERIES SQL PASS
