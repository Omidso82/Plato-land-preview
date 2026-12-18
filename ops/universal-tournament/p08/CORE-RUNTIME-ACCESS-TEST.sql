-- Run ONLY against restored disposable socket-only copy after candidate.
\set ON_ERROR_STOP on
begin;
do $$
begin
  if current_setting('listen_addresses')<>'' or inet_server_addr() is not null then
    raise exception 'isolated socket required';
  end if;
  if not exists(select from pg_roles where rolname='p08_ir_service' and not rolcanlogin and not rolinherit and not rolbypassrls and not rolsuper and not rolcreaterole and not rolcreatedb and not rolreplication) then raise exception 'Role attributes'; end if;
  if not pg_has_role('p08_ir_service','p08_match_writer','SET') or pg_has_role('p08_ir_service','p08_match_writer','USAGE') then raise exception 'Writer membership'; end if;
  if exists(select from pg_roles where (rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolreplication or rolname in ('anon','authenticated','service_role','postgres')) and pg_has_role('p08_ir_service',oid,'MEMBER')) then raise exception 'Elevated membership'; end if;
  if has_table_privilege('p08_ir_service','auth.users','SELECT') or has_table_privilege('p08_ir_service','private.p06_publication','SELECT') or has_table_privilege('p08_ir_service','private.p07_question','SELECT') then raise exception 'Out of scope access'; end if;
  if has_table_privilege('p08_ir_service','public.audit_logs','SELECT,UPDATE,DELETE') or has_table_privilege('p08_ir_service','public.user_notifications','SELECT,UPDATE,DELETE') then raise exception 'Read or edit history/notification privilege'; end if;
 if has_table_privilege('p08_ir_service','public.registrations','DELETE') or has_table_privilege('p08_ir_service','public.tournaments','DELETE') then raise exception 'Delete privilege'; end if;
end $$;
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
do $$
declare ev uuid:=current_setting('p08.test.event')::uuid; ser uuid:=current_setting('p08.test.series')::uuid; other uuid:=current_setting('p08.test.other')::uuid; n int;
begin
 raise notice 'P08_CHECK_OWNER_CLAIM';
 if not private.has_role(array['owner']) then raise exception 'Simulated owner claim unavailable'; end if;
 raise notice 'P08_CHECK_DRAFT_INSERT';
 insert into public.tournaments(id,title,game_type,status,registration_open,capacity,platform_settings,created_by)
 values(ev,'P08 scoped fixture','backgammon','draft',false,4,'{"capacity_unit":"players","progression":"knockout_only"}',private.p08_runtime_uid());
 raise notice 'P08_CHECK_OPT_IN';
 perform public.p02_activate_registration(ev,ser,'{"schema_version":1,"rules_revision":1,"game_code":"backgammon","format":"knockout_only","capacity_unit":"players","seeding":"random","knockout":{"third_place":true,"allow_bye":false,"score":{"min":0,"max":7,"winner_min":5,"loser_max":4,"allow_draw":false,"winner_method":"score","no_show":"manual_review"},"stage_scores":{}}}');
 raise notice 'P08_CHECK_SCOPED_LOCK';
 if not exists(select 1 from public.tournaments where id=ev for update) then raise exception 'Owner cannot lock scoped row'; end if;
 raise notice 'P08_CHECK_UNLINKED_READ';
 if exists(select 1 from public.tournaments where id=other) then raise exception 'Unlinked event visible'; end if;
 raise notice 'P08_CHECK_SCOPED_UPDATE';
 update public.tournaments set registration_open=false where id=ev;
 get diagnostics n=row_count;
 if n<>1 then raise exception 'Owner update blocked'; end if;
 raise notice 'P08_CHECK_UNLINKED_UPDATE';
 update public.tournaments set registration_open=false where id=other;
 get diagnostics n=row_count;
 if n<>0 then raise exception 'Unlinked event writable'; end if;
 raise notice 'P08_CHECK_ELIGIBILITY';
 perform private.p02_is_eligible(ser,'P08-FIXTURE-ONLY');
 raise notice 'P08_CHECK_DIRECT_AUDIT_DENIED';
 begin
   insert into public.audit_logs(actor_id,action,entity_type,entity_id,details,created_at)
   values(private.p08_runtime_uid(),'update','tournaments',ev::text,jsonb_build_object('tournament_id',ev::text),now());
   raise exception 'Direct audit insert allowed';
 exception when insufficient_privilege then null;
 end;
 raise notice 'P08_CHECK_DIRECT_NOTIFICATION_DENIED';
 begin
   insert into public.user_notifications(user_id,tournament_id,notification_type,title,body)
   values(private.p08_runtime_uid(),ev,'registration_approved','fixture','fixture');
   raise exception 'Direct notification insert allowed';
 exception when insufficient_privilege then null;
 end;
 raise notice 'P08_CHECK_UNRELATED_ACTOR';
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 if exists(select 1 from public.tournaments where id=ev) then raise exception 'Unrelated actor sees event'; end if;
 update public.tournaments set registration_open=true where id=ev;
 get diagnostics n=row_count;
 if n<>0 then raise exception 'Unrelated actor writes event'; end if;
 begin
   insert into public.tournaments(id,title,game_type,status,registration_open,created_by)
   values(gen_random_uuid(),'Unauthorized fixture','backgammon','draft',false,private.p08_runtime_uid());
   raise exception 'Unauthorized insert allowed';
 exception when insufficient_privilege then null;
 end;
 raise notice 'P08_CHECK_ANONYMOUS';
 perform set_config('request.jwt.claim.sub','',true);
 if exists(select 1 from public.tournaments) then raise exception 'Anonymous data visible'; end if;
end $$;
reset role;
rollback;
\echo P08_CORE_ROLE_BOUNDARIES_PASS
