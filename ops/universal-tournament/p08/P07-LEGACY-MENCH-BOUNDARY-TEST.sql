-- CM24: legacy Mench prediction boundaries on disposable restored copy only.
\set ON_ERROR_STOP on
begin;
do $setup$
declare own uuid; ev uuid:=gen_random_uuid(); ser uuid:=gen_random_uuid(); football uuid:=gen_random_uuid(); num integer; q uuid; wrongq uuid; lateq uuid; a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); m jsonb;
begin
 if current_setting('listen_addresses')<>'' or inet_server_addr() is not null then raise exception 'isolated socket required'; end if;
 select user_id into own from public.user_roles where role='owner' limit 1;
 if own is null then raise exception 'owner fixture unavailable'; end if;
 perform set_config('request.jwt.claim.sub',own::text,true);
 perform set_config('p08.cm24.ev',ev::text,true);
 perform set_config('p08.cm24.own',own::text,true);
 perform set_config('p08.cm24.actor',gen_random_uuid()::text,true);
 perform set_config('p08.cm24.ar',a::text,true);
 select coalesce(min(series_number),1) into num from public.plato_land_league_series;
 insert into private.p02_external_series(id,league_code,series_number,series_name,lifecycle_status)
 values(ser,'official_mench',num,'P08 CM24 synthetic Mench','started'),
       (football,'official_football',num,'P08 CM24 synthetic football','started');
 begin
   insert into private.p02_external_series(league_code,series_number,series_name,lifecycle_status)
   values('official_mench',num,'Duplicate fixture','started');
   raise exception 'duplicate within league allowed';
 exception when unique_violation then null; end;
 if has_table_privilege('p08_ir_service','private.p02_external_series','SELECT,INSERT,UPDATE,DELETE') then
   raise exception 'runtime direct external series privilege';
 end if;
 insert into public.tournaments(id,title,game_type,status,registration_open,capacity,platform_settings,created_by)
 values(ev,'P08 CM24 synthetic Mench','mench','draft',false,4,'{"capacity_unit":"players","progression":"knockout_only","publicBracket":true}',own);
 update public.tournaments set status='published' where id=ev;
 m:=jsonb_build_object('key','CM24-F','round',1,'stage','final',
  'slot_one',jsonb_build_object('registration_id',a,'display_name','Synthetic A','plato_id','CM24A'),
  'slot_two',jsonb_build_object('registration_id',b,'display_name','Synthetic B','plato_id','CM24B'),
  'score_one',null,'score_two',null,'winner_registration_id',null);
 insert into public.tournament_knockout_draws(tournament_id,draw,revision,locked_by)
 values(ev,jsonb_build_object('entrant_count',2,'main_round_size',2,'preliminary_count',0,'bye_count',0,'bye_entrants','[]'::jsonb,'matches',jsonb_build_array(m)),1,own);
 begin
   perform public.p02_link_legacy_tournament(ev,football);
   raise exception 'wrong league link accepted';
 exception when sqlstate '55000' then null; end;
 perform public.p02_link_legacy_tournament(ev,ser);
 if not exists(select from private.p02_legacy_tournament_link where tournament_id=ev and external_series_id=ser and series_id is null) then
   raise exception 'external identity missing';
 end if;
 insert into private.p07_question(tournament_id,title,closes_at,spec,status)
 values(ev,'Mench fixture',clock_timestamp()+interval '1 hour','{"kind":"winner","phase":"knockout","matchId":"CM24-F","options":[{"id":"CM24A"},{"id":"CM24B"}]}','published') returning id into q;
 insert into private.p07_question(tournament_id,title,closes_at,spec,status)
 values(ev,'Wrong fixture',clock_timestamp()+interval '1 hour','{"kind":"winner","phase":"knockout","matchId":"CM24-F","options":[{"id":"CM24B"},{"id":"CM24A"}]}','published') returning id into wrongq;
 insert into private.p07_question(tournament_id,title,closes_at,spec,status)
 values(ev,'Late fixture',clock_timestamp()+interval '3 hours','{"kind":"winner","phase":"knockout","matchId":"CM24-F","options":[{"id":"CM24A"},{"id":"CM24B"}]}','published') returning id into lateq;
 perform set_config('p08.cm24.q',q::text,true);
 perform set_config('p08.cm24.wrong',wrongq::text,true);
 perform set_config('p08.cm24.late',lateq::text,true);
end
$setup$;
\echo P08_CM24_FIXTURE_READY
select set_config('request.jwt.claim.sub',current_setting('p08.cm24.actor'),true);
set local role p08_ir_service;
do $$ begin
 if private.p08_prediction_visible(current_setting('p08.cm24.ev')::uuid) or private.p08_prediction_open(current_setting('p08.cm24.q')::uuid) then raise exception 'unapproved event accepted'; end if;
end $$;
reset role;
\echo P08_CM24_ALLOWLIST_DENIAL_PASS
insert into private.p07_legacy_mench_event values(current_setting('p08.cm24.ev')::uuid);
set local role p08_ir_service;
do $$ begin
 if not private.p08_prediction_visible(current_setting('p08.cm24.ev')::uuid) or private.p08_prediction_open(current_setting('p08.cm24.q')::uuid) then raise exception 'missing schedule boundary'; end if;
end $$;
reset role;
\echo P08_CM24_UNSCHEDULED_DENIAL_PASS
select set_config('request.jwt.claim.sub',current_setting('p08.cm24.own'),true);
update public.tournament_knockout_draws set revision=2,draw=jsonb_set(draw,'{matches,0,scheduled_at}',to_jsonb(to_char((clock_timestamp()+interval '2 hours') at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS"Z"'))) where tournament_id=current_setting('p08.cm24.ev')::uuid;
select set_config('request.jwt.claim.sub',current_setting('p08.cm24.actor'),true);
set local role p08_ir_service;
do $$ declare q uuid:=current_setting('p08.cm24.q')::uuid; begin
 if not private.p08_prediction_accepts(q,'"CM24A"') or private.p08_prediction_accepts(q,'"INVALID"') then raise exception 'valid winner mismatch'; end if;
 if private.p08_prediction_open(current_setting('p08.cm24.wrong')::uuid) or private.p08_prediction_open(current_setting('p08.cm24.late')::uuid) then raise exception 'invalid question accepted'; end if;
 insert into private.p07_answer(question_id,user_id,answer) values(q,auth.uid(),'"CM24A"');
end $$;
reset role;
\echo P08_CM24_SCHEDULED_WINNER_PASS
select set_config('request.jwt.claim.sub',current_setting('p08.cm24.own'),true);
update public.tournament_knockout_draws set revision=3,draw=jsonb_set(jsonb_set(jsonb_set(draw,'{matches,0,winner_registration_id}',to_jsonb(current_setting('p08.cm24.ar'))),'{matches,0,score_one}','5'),'{matches,0,score_two}','3') where tournament_id=current_setting('p08.cm24.ev')::uuid;
select set_config('request.jwt.claim.sub',current_setting('p08.cm24.actor'),true);
set local role p08_ir_service;
do $$ begin
 if private.p08_prediction_open(current_setting('p08.cm24.q')::uuid) then raise exception 'completed Mench accepted'; end if;
end $$;
reset role;
\echo P08_CM24_RESULT_DENIAL_PASS
rollback;
\echo P08_CM24_LEGACY_BOUNDARIES_PASS
