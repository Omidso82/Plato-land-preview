-- CM22: positive group and knockout prediction + deadline/participant/result gates.
-- Fixture only on isolated socket; use existing profile IDs without exporting them.
\set ON_ERROR_STOP on
begin;
do $setup$
declare own uuid; ev uuid:=gen_random_uuid(); ser uuid:=gen_random_uuid(); mi uuid:=gen_random_uuid();
  who uuid; reg uuid; pid text; c int:=0; a_id uuid; b_id uuid; a_reg uuid; b_reg uuid;
begin
 if current_setting('listen_addresses')<>'' or inet_server_addr() is not null then raise exception 'isolated socket required'; end if;
 select user_id into own from public.user_roles where role='owner' limit 1;
 if own is null then raise exception 'owner fixture unavailable'; end if;
 perform set_config('request.jwt.claim.sub',own::text,true);
 perform set_config('p08.cm22.ev',ev::text,true);
 perform set_config('p08.cm22.own',own::text,true);
 perform set_config('p08.cm22.match',mi::text,true);
 perform set_config('p08.cm22.actor',gen_random_uuid()::text,true);
 insert into public.plato_land_league_series(id,series_number,series_name,league_code,lifecycle_status,created_by)
 select ser,coalesce(max(series_number),2)+1,'P08 CM22 synthetic','official_backgammon','planned',own from public.plato_land_league_series where league_code='official_backgammon';
 insert into public.tournaments(id,title,game_type,status,registration_open,capacity,platform_settings,created_by)
 values(ev,'P08 CM22 match fixture','backgammon','draft',false,4,'{"capacity_unit":"players","progression":"groups_knockout","publicBracket":true}',own);
 perform public.p02_activate_registration(ev,ser,'{"schema_version":1,"rules_revision":1,"game_code":"backgammon","format":"groups_knockout","capacity_unit":"players","seeding":"random","knockout":{"third_place":true,"allow_bye":false,"score":{"min":0,"max":7,"winner_min":5,"loser_max":4,"allow_draw":false,"winner_method":"score","no_show":"manual_review"},"stage_scores":{}},"group":{"score":{"min":0,"max":7,"winner_min":5,"loser_max":4,"allow_draw":false,"winner_method":"score","no_show":"manual_review"},"unresolved_tie":"hold","size":4,"legs":1,"qualifiers":2,"points":{"win":3,"draw":0,"loss":0},"tie_breakers":["head_to_head"]}}');
 update public.tournaments set status='published',registration_open=true where id=ev;
 for who in select id from public.profiles order by id limit 4 loop
   c:=c+1; reg:=gen_random_uuid(); pid:='CM22_'||replace(reg::text,'-','');
   perform set_config('request.jwt.claim.sub',who::text,true);
   insert into public.registrations(id,tournament_id,player_id,status,registration_type,display_name,plato_id)
     values(reg,ev,who,'pending','individual','Synthetic '||c,pid);
   insert into public.registration_members(registration_id,tournament_id,display_name,plato_id,is_captain)
     values(reg,ev,'Synthetic '||c,pid,true);
   perform set_config('request.jwt.claim.sub',own::text,true);
   update public.registrations set status='approved' where id=reg;
 end loop;
 if c<>4 then raise exception 'four fixture profiles required'; end if;
 set constraints all immediate;
 perform public.p02_lock_registration_roster(ev);
 select id,player_id into a_reg,a_id from public.registrations where tournament_id=ev order by id limit 1;
 select id,player_id into b_reg,b_id from public.registrations where tournament_id=ev order by id offset 1 limit 1;
 perform set_config('p08.cm22.a',a_id::text,true);
 perform set_config('p08.cm22.b',b_id::text,true);
 perform set_config('p08.cm22.ar',a_reg::text,true);
 perform set_config('p08.cm22.br',b_reg::text,true);
 insert into private.p03_group_stage(tournament_id,revision,groups) values(ev,1,'[]');
 insert into private.p06_publication(tournament_id,revision,document,published_by) values(ev,1,'{"title":"CM22 fixture","team":false,"revision":1}',own);
end
$setup$;
\echo P08_CM22_ROSTER_READY
select set_config('plato.p08_write_tournament',current_setting('p08.cm22.ev'),true);
set local role p08_match_writer;
insert into public.matches(id,tournament_id,player_one_id,player_two_id,status,p03_group_id,p03_round,p03_revision,p03_playoff)
 values(current_setting('p08.cm22.match')::uuid,current_setting('p08.cm22.ev')::uuid,current_setting('p08.cm22.a')::uuid,current_setting('p08.cm22.b')::uuid,'scheduled','A',1,1,false);
update public.matches set scheduled_at=clock_timestamp()+interval '2 hours' where id=current_setting('p08.cm22.match')::uuid;
reset role;
do $questions$
declare ev uuid:=current_setting('p08.cm22.ev')::uuid; mi text:=current_setting('p08.cm22.match'); spec jsonb; q uuid;
begin
 spec:=jsonb_build_object('kind','score','phase','group','matchId',mi,'options','[{"id":"E1"},{"id":"E2"}]'::jsonb);
 insert into private.p07_question(tournament_id,title,closes_at,spec,status) values(ev,'Group score',clock_timestamp()+interval '1 hour',spec,'published') returning id into q;
 perform set_config('p08.cm22.gq',q::text,true);
 insert into private.p07_question(tournament_id,title,closes_at,spec,status) values(ev,'Expired',clock_timestamp()-interval '1 minute',spec,'published') returning id into q;
 perform set_config('p08.cm22.expired',q::text,true);
 insert into private.p07_question(tournament_id,title,closes_at,spec,status) values(ev,'Wrong participants',clock_timestamp()+interval '1 hour',jsonb_set(spec,'{options}','[{"id":"E2"},{"id":"E1"}]'),'published') returning id into q;
 perform set_config('p08.cm22.wrong',q::text,true);
 insert into private.p07_question(tournament_id,title,closes_at,spec,status) values(ev,'Deadline after start',clock_timestamp()+interval '3 hours',spec,'published') returning id into q;
 perform set_config('p08.cm22.late',q::text,true);
end
$questions$;
select set_config('request.jwt.claim.sub',current_setting('p08.cm22.actor'),true);
set local role p08_ir_service;
do $group$
declare q uuid:=current_setting('p08.cm22.gq')::uuid; u uuid:=auth.uid();
begin
 if not private.p08_prediction_accepts(q,'[5,3]') or private.p08_prediction_accepts(q,'[5,"3"]') or private.p08_prediction_accepts(q,'[5,-1]') then raise exception 'group acceptance mismatch'; end if;
 if private.p08_prediction_open(current_setting('p08.cm22.expired')::uuid) or private.p08_prediction_open(current_setting('p08.cm22.wrong')::uuid) or private.p08_prediction_open(current_setting('p08.cm22.late')::uuid) then raise exception 'group invalid accepted'; end if;
 insert into private.p07_answer(question_id,user_id,answer) values(q,u,'[5,3]');
end
$group$;
reset role;
\echo P08_CM22_GROUP_OPEN_BOUNDARIES_PASS
set local role p08_match_writer;
update public.matches set status='completed',player_one_score=5,player_two_score=3,winner_id=current_setting('p08.cm22.a')::uuid,p03_outcome='score',p03_revision=2 where id=current_setting('p08.cm22.match')::uuid;
reset role;
set local role p08_ir_service;
do $$ begin
 if private.p08_prediction_open(current_setting('p08.cm22.gq')::uuid) then raise exception 'completed group accepted'; end if;
end $$;
reset role;
\echo P08_CM22_GROUP_RESULT_BLOCK_PASS
select set_config('request.jwt.claim.sub',current_setting('p08.cm22.own'),true);
do $ko$
declare ev uuid:=current_setting('p08.cm22.ev')::uuid; own uuid:=auth.uid(); q uuid; m jsonb;
begin
 m:=jsonb_build_object('key','CM22-F','round',1,'stage','final',
  'slot_one',jsonb_build_object('registration_id',current_setting('p08.cm22.ar'),'display_name','Synthetic A','plato_id','CM22A'),
  'slot_two',jsonb_build_object('registration_id',current_setting('p08.cm22.br'),'display_name','Synthetic B','plato_id','CM22B'),
  'score_one',null,'score_two',null,'winner_registration_id',null,'scheduled_at',to_char(clock_timestamp()+interval '2 hours','YYYY-MM-DD"T"HH24:MI:SSOF'));
 insert into public.tournament_knockout_draws(tournament_id,draw,revision,locked_by)
 values(ev,jsonb_build_object('p04_revision',1,'p04_rules_revision',1,'entrant_count',2,'main_round_size',2,'preliminary_count',0,'bye_count',0,'bye_entrants','[]'::jsonb,'matches',jsonb_build_array(m)),1,own);
 insert into private.p07_question(tournament_id,title,closes_at,spec,status)
 values(ev,'Knockout winner',clock_timestamp()+interval '1 hour','{"kind":"winner","phase":"knockout","matchId":"CM22-F","options":[{"id":"E1"},{"id":"E2"}]}','published') returning id into q;
 perform set_config('p08.cm22.kq',q::text,true);
end
$ko$;
select set_config('request.jwt.claim.sub',current_setting('p08.cm22.actor'),true);
set local role p08_ir_service;
do $$ declare q uuid:=current_setting('p08.cm22.kq')::uuid; begin
 if not private.p08_prediction_accepts(q,'"E1"') or private.p08_prediction_accepts(q,'"E9"') then raise exception 'knockout acceptance mismatch'; end if;
 insert into private.p07_answer(question_id,user_id,answer) values(q,auth.uid(),'"E1"');
end $$;
reset role;
\echo P08_CM22_KNOCKOUT_OPEN_PASS
select set_config('request.jwt.claim.sub',current_setting('p08.cm22.own'),true);
update public.tournament_knockout_draws set revision=2,draw=jsonb_set(jsonb_set(jsonb_set(jsonb_set(draw,'{p04_revision}','2'),'{matches,0,winner_registration_id}',to_jsonb(current_setting('p08.cm22.ar'))),'{matches,0,score_one}','5'),'{matches,0,score_two}','3') where tournament_id=current_setting('p08.cm22.ev')::uuid;
select set_config('request.jwt.claim.sub',current_setting('p08.cm22.actor'),true);
set local role p08_ir_service;
do $$ begin
 if private.p08_prediction_open(current_setting('p08.cm22.kq')::uuid) then raise exception 'completed knockout accepted'; end if;
end $$;
reset role;
\echo P08_CM22_KNOCKOUT_RESULT_BLOCK_PASS
rollback;
\echo P08_CM22_MATCH_BOUNDARIES_PASS
