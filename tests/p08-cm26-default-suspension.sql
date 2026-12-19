\set ON_ERROR_STOP on
begin;
-- Unknown future discipline, no target series created and no policy input.
insert into private.p02_league_game(league_code,game_code,game_label)
values ('official_cm26_fixture','cm26_fixture','CM26 synthetic');
insert into private.p02_external_series(id,league_code,series_number,series_name,lifecycle_status) values
(fi(26001),'official_cm26_fixture',1,'CM26 series 1','planned'),
(fi(26002),'official_mench',1,'CM26 Mench 1','planned'),
(fi(26003),'official_football',1,'CM26 football 1','planned');
do $test$
begin
  if private.p02_suspension_target_numbers('official_cm26_fixture',1) is distinct from array[2,3]
    or private.p02_suspension_target_numbers('official_cm26_fixture',2) is distinct from array[3,4]
    or private.p02_suspension_target_numbers('official_mench',1) is distinct from array[2,3]
    or private.p02_suspension_target_numbers('official_football',2) is distinct from array[3,4]
    or private.p02_suspension_target_numbers('official_backgammon',1) is not null
    or private.p02_suspension_target_numbers('official_backgammon',3) is distinct from array[4,5]
    or private.p02_suspension_target_numbers('official_unknown',1) is not null
    or private.p02_suspension_target_numbers('official_cm26_fixture',0) is not null
    or private.p02_suspension_target_numbers('official_cm26_fixture',2147483647) is not null then
    raise exception 'CM26: invalid default targets';
  end if;
  if exists(select from private.p02_external_series where league_code='official_cm26_fixture' and series_number in (2,3)) then
    raise exception 'CM26 requires undefined future series';
  end if;
  if has_function_privilege('authenticated','private.p02_suspension_target_numbers(text,integer)','EXECUTE') then
    raise exception 'CM26 policy helper exposed';
  end if;
  begin
    insert into private.p02_external_series(league_code,series_number,series_name,lifecycle_status)
      values('official_unknown',1,'Unknown','planned');
    raise exception 'CM26 unregistered game accepted';
  exception when foreign_key_violation then null; end;
  begin
    insert into private.p02_external_series(league_code,series_number,series_name,lifecycle_status)
      values('official_backgammon',1,'Legacy','planned');
    raise exception 'CM26 legacy boundary bypass';
  exception when check_violation then null; end;
end;
$test$;
select set_config('fixture.uid',fi(90)::text,true),set_config('fixture.role','owner',true);
do $test$
begin
  if (select count(*) from private.p02_external_draft_series() where id in (fi(26001),fi(26002),fi(26003)))<>3 then
    raise exception 'CM26 owner catalog not generic';
  end if;
end;
$test$;
select set_config('fixture.role','player',true);
do $test$
begin
  if exists(select from private.p02_external_draft_series()) then raise exception 'CM26 nonowner catalog leak'; end if;
end;
$test$;
rollback;
select 'P08_CM26_DEFAULT_POLICY_PASS' as result;
