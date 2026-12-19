-- CM21 isolated P07 test. Prior successful core and publication assertions are not repeated.
\set ON_ERROR_STOP on
begin;
do $guard$
begin
 if current_setting('listen_addresses')<>'' or inet_server_addr() is not null then raise exception 'isolated socket required'; end if;
 if has_table_privilege('p08_ir_service','private.p07_registry_roster','SELECT,INSERT,UPDATE')
   or has_table_privilege('p08_ir_service','private.p06_delivery','SELECT,INSERT,UPDATE')
   or has_function_privilege('authenticated','private.p08_prediction_open(uuid)','EXECUTE') then raise exception 'out of scope grant'; end if;
end
$guard$;
-- Synthetic event and series, using an existing owner identity ONLY inside the
-- disposable copy; no authentication token or identifier is printed.
do $$
declare own uuid; ev uuid:=gen_random_uuid(); ser uuid:=gen_random_uuid(); other uuid:=gen_random_uuid();
begin
 select user_id into own from public.user_roles where role='owner' limit 1;
 if own is null then raise exception 'No owner fixture identity'; end if;
 perform set_config('request.jwt.claim.sub',own::text,true);
 perform set_config('p08.test.event',ev::text,true);
 perform set_config('p08.test.series',ser::text,true);
 perform set_config('p08.test.other',other::text,true);
 insert into public.plato_land_league_series(id,series_number,series_name,league_code,lifecycle_status,created_by)
 select ser,coalesce(max(series_number),2)+1,'P08 synthetic permission fixture','official_backgammon','planned',own from public.plato_land_league_series where league_code='official_backgammon';
 insert into public.tournaments(id,title,game_type,status,registration_open,created_by) values(other,'P08 unlinked fixture','backgammon','draft',false,own);
end $$;

set local role p08_ir_service;
do $test$
declare ev uuid:=current_setting('p08.test.event')::uuid; ser uuid:=current_setting('p08.test.series')::uuid; other uuid:=current_setting('p08.test.other')::uuid; own uuid:=private.p08_runtime_uid(); q uuid; draft uuid; invalid_match uuid; expired uuid; u uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); n int;
begin
 raise notice 'P08_P07_CREATE_FIXTURE';
 insert into public.tournaments(id,title,game_type,status,registration_open,capacity,platform_settings,created_by)
 values(ev,'P08 publication fixture','backgammon','draft',false,4,'{"capacity_unit":"players","progression":"knockout_only","publicBracket":true}',own);
 perform public.p02_activate_registration(ev,ser,'{"schema_version":1,"rules_revision":1,"game_code":"backgammon","format":"knockout_only","capacity_unit":"players","seeding":"random","knockout":{"third_place":true,"allow_bye":false,"score":{"min":0,"max":7,"winner_min":5,"loser_max":4,"allow_draw":false,"winner_method":"score","no_show":"manual_review"},"stage_scores":{}}}');
 update public.tournaments set status='published' where id=ev;

 perform public.p02_lock_registration_roster(ev);
 raise notice 'P08_P07_ROSTER_LOCKED';
 insert into private.p06_publication(tournament_id,revision,document,published_by)
 values(ev,1,'{"title":"P08 synthetic prediction","team":false,"revision":1}',own);
 insert into private.p07_question(tournament_id,title,closes_at,spec)
 values(ev,'Custom',clock_timestamp()+interval '1 hour','{"kind":"custom","options":[{"id":"1","label":"A"},{"id":"2","label":"B"}]}') returning id into q;
 insert into private.p07_question(tournament_id,title,closes_at,spec)
 values(ev,'Draft',clock_timestamp()+interval '1 hour','{"kind":"custom","options":[{"id":"1","label":"A"},{"id":"2","label":"B"}]}') returning id into draft;
 insert into private.p07_question(tournament_id,title,closes_at,spec)
 values(ev,'Missing match',clock_timestamp()+interval '1 hour','{"kind":"winner","phase":"knockout","matchId":"missing","options":[{"id":"E1"},{"id":"E2"}]}') returning id into invalid_match;
 update private.p07_question set status='published' where id in (q,invalid_match);
 raise notice 'P08_P07_QUESTIONS_PUBLISHED';
 perform set_config('request.jwt.claim.sub','',true);
 if not exists(select from private.p08_prediction_event(ev)) or not exists(select from private.p07_question where id=q)
    or exists(select from private.p07_question where id=draft) or private.p08_prediction_open(q)
    or exists(select from public.tournaments where id=ev) then raise exception 'anonymous visibility boundary failed'; end if;
 raise notice 'P08_P07_ANONYMOUS_READ';
 perform set_config('request.jwt.claim.sub',u::text,true);
 if not private.p08_prediction_open(q) or private.p08_prediction_open(invalid_match) or private.p08_prediction_open(draft)
    or private.p08_prediction_accepts(q,'"invalid"') then raise exception 'prediction acceptance guard failed'; end if;
 raise notice 'P08_P07_GUARD_VALIDATED';
 insert into private.p07_answer(question_id,user_id,answer) values(q,u,'"1"');
 begin
   insert into private.p07_answer(question_id,user_id,answer) values(q,v,'"1"');
   raise exception 'impersonation allowed';
 exception when insufficient_privilege then null;
 end;
 begin
   insert into private.p07_answer(question_id,user_id,answer) values(invalid_match,u,'"E1"');
   raise exception 'missing match allowed';
 exception when insufficient_privilege then null;
 end;
 perform set_config('request.jwt.claim.sub',v::text,true);
 if exists(select from private.p07_answer where question_id=q) then raise exception 'another answer exposed'; end if;
 insert into private.p07_answer(question_id,user_id,answer) values(q,v,'"2"');
 update private.p07_question set status='closed' where id=q;
 get diagnostics n=row_count;
 if n<>0 then raise exception 'unauthorized close'; end if;
 perform set_config('request.jwt.claim.sub',own::text,true);
 if (select count(*) from private.p07_answer where question_id=q)<>2 then raise exception 'owner evaluation unavailable'; end if;
 update private.p07_question set status='closed' where id=q;
 insert into private.p07_custom_key(question_id,revision,answer,reason,actor) values(q,1,'1','test',own);
 insert into private.p07_evaluation(question_id,source_key,evaluation,actor) values(q,'custom:1','{"correct":1}',own);
 perform set_config('request.jwt.claim.sub',u::text,true);
 if private.p08_prediction_open(q) or exists(select from private.p07_custom_key where question_id=q)
    or exists(select from private.p07_evaluation where question_id=q) then raise exception 'closed or evaluation boundary failed'; end if;
 perform set_config('request.jwt.claim.sub',own::text,true);
 update private.p06_publication set active=false where tournament_id=ev;
 perform set_config('request.jwt.claim.sub',u::text,true);
 if exists(select from private.p07_question where tournament_id=ev) or exists(select from private.p08_prediction_event(ev)) then raise exception 'revoked prediction visible'; end if;
end
$test$;
reset role;
rollback;
\echo P08_P07_PREDICTION_BOUNDARIES_PASS
