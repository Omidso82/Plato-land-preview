-- CM25: actual scoped service can configure external drafts; unapproved admission fails closed.
\set ON_ERROR_STOP on
begin;
do $setup$
declare own uuid; mench uuid:=gen_random_uuid(); football uuid:=gen_random_uuid(); me uuid:=gen_random_uuid(); fe uuid:=gen_random_uuid();
begin
 if current_setting('listen_addresses')<>'' or inet_server_addr() is not null then raise exception 'isolated socket required'; end if;
 select user_id into own from public.user_roles where role='owner' limit 1;
 if own is null then raise exception 'owner fixture unavailable'; end if;
 perform set_config('request.jwt.claim.sub',own::text,true);
 perform set_config('p08.cm25.own',own::text,true);
 perform set_config('p08.cm25.actor',gen_random_uuid()::text,true);
 perform set_config('p08.cm25.mench',mench::text,true);
 perform set_config('p08.cm25.football',football::text,true);
 perform set_config('p08.cm25.me',me::text,true);
 perform set_config('p08.cm25.fe',fe::text,true);
 insert into private.p02_external_series(id,league_code,series_number,series_name,lifecycle_status) values
 (mench,'official_mench',1,'CM25 synthetic Mench','planned'),
 (football,'official_football',1,'CM25 synthetic football','planned');
end
$setup$;
set local role p08_ir_service;
do $draft$
declare m uuid:=current_setting('p08.cm25.mench')::uuid; f uuid:=current_setting('p08.cm25.football')::uuid;
 me uuid:=current_setting('p08.cm25.me')::uuid; fe uuid:=current_setting('p08.cm25.fe')::uuid;
 mr jsonb:='{"schema_version":1,"rules_revision":1,"game_code":"mench","format":"knockout_only","capacity_unit":"players","seeding":"random","knockout":{"third_place":true,"allow_bye":true,"score":{"min":0,"max":2,"winner_min":2,"loser_max":1,"allow_draw":false,"winner_method":"score","no_show":"manual_review"},"stage_scores":{}}}';
 fr jsonb:='{"schema_version":1,"rules_revision":1,"game_code":"football","format":"groups_knockout","capacity_unit":"players","seeding":"random","knockout":{"third_place":true,"allow_bye":true,"score":{"min":0,"max":999,"winner_min":1,"loser_max":998,"allow_draw":false,"winner_method":"score","no_show":"manual_review"},"stage_scores":{}},"group":{"score":{"min":0,"max":999,"winner_min":1,"loser_max":998,"allow_draw":true,"winner_method":"score","no_show":"manual_review"},"unresolved_tie":"hold","size":4,"legs":1,"qualifiers":2,"points":{"win":3,"draw":1,"loss":0},"tie_breakers":["head_to_head"]}}';
begin
 if has_table_privilege(current_user,'private.p02_external_series','SELECT,INSERT,UPDATE,DELETE') then raise exception 'raw registry access'; end if;
 if (select count(*) from private.p02_external_draft_series() where id in (m,f))<>2 then raise exception 'owner catalog mismatch'; end if;
 insert into public.tournaments(id,title,game_type,status,registration_open,capacity,platform_settings,created_by) values
 (me,'CM25 synthetic Mench','mench','draft',false,4,'{"capacity_unit":"players","progression":"knockout_only"}',auth.uid()),
 (fe,'CM25 synthetic football','football','draft',false,4,'{"capacity_unit":"players","progression":"groups_knockout"}',auth.uid());
 begin
  perform public.p02_activate_registration(me,f,mr);
  raise exception 'wrong discipline accepted';
 exception when sqlstate '55000' then null; end;
 perform public.p02_activate_registration(me,m,mr);
 perform public.p02_activate_registration(fe,f,fr);
 if (select count(*) from private.p02_registration_config where (tournament_id,external_series_id) in ((me,m),(fe,f)) and series_id is null)<>2 then raise exception 'draft references wrong'; end if;
 if exists(select from private.p02_external_draft_series() where id in (m,f)) then raise exception 'used series still offered'; end if;
 begin
   update public.tournaments set status='published',registration_open=true where id=me;
   raise exception 'unapproved Mench publication succeeded';
 exception when sqlstate '55000' then null; end;
 begin
   update public.tournaments set status='published',registration_open=true where id=fe;
   raise exception 'unapproved football publication succeeded';
 exception when sqlstate '55000' then null; end;
end
$draft$;
reset role;
\echo P08_CM25_OWNER_DRAFTS_AND_ADMISSION_HOLD_PASS
do $$ begin
 if (select count(*) from public.tournaments where id in (current_setting('p08.cm25.me')::uuid,current_setting('p08.cm25.fe')::uuid) and status='draft' and not registration_open)<>2 then raise exception 'draft state changed'; end if;
end $$;
select set_config('request.jwt.claim.sub',current_setting('p08.cm25.actor'),true);
set local role p08_ir_service;
do $$ begin
 if exists(select from private.p02_external_draft_series()) then raise exception 'nonowner catalog leak'; end if;
end $$;
reset role;
rollback;
\echo P08_CM25_EXTERNAL_DRAFT_BOUNDARIES_PASS
