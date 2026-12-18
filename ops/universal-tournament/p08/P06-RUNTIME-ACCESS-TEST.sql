-- CM20 isolated P06 extension only; requires successful CM19 role.
\set ON_ERROR_STOP on
begin;
do $guard$
begin
  if current_setting('listen_addresses')<>'' or inet_server_addr() is not null then
    raise exception 'isolated socket required';
  end if;
  if has_table_privilege('p08_ir_service','private.p06_delivery','INSERT,UPDATE,SELECT')
     or has_table_privilege('p08_ir_service','private.p07_question','SELECT')
     or has_table_privilege('p08_ir_service','private.p06_publication','DELETE') then
    raise exception 'Out of scope access';
  end if;
  if has_function_privilege('anon','private.p08_read_publication(uuid)','EXECUTE') or
     has_function_privilege('authenticated','private.p08_read_publication(uuid)','EXECUTE') then
     raise exception 'Browser role grant';
  end if;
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
declare ev uuid:=current_setting('p08.test.event')::uuid; ser uuid:=current_setting('p08.test.series')::uuid; other uuid:=current_setting('p08.test.other')::uuid; own uuid:=private.p08_runtime_uid(); doc jsonb; n int;
begin
 raise notice 'P08_P06_CREATE_FIXTURE';
 insert into public.tournaments(id,title,game_type,status,registration_open,capacity,platform_settings,created_by)
 values(ev,'P08 publication fixture','backgammon','draft',false,4,'{"capacity_unit":"players","progression":"knockout_only","publicBracket":true}',own);
 perform public.p02_activate_registration(ev,ser,'{"schema_version":1,"rules_revision":1,"game_code":"backgammon","format":"knockout_only","capacity_unit":"players","seeding":"random","knockout":{"third_place":true,"allow_bye":false,"score":{"min":0,"max":7,"winner_min":5,"loser_max":4,"allow_draw":false,"winner_method":"score","no_show":"manual_review"},"stage_scores":{}}}');
 update public.tournaments set status='published' where id=ev;
 raise notice 'P08_P06_OWNER_PUBLISH';
 insert into private.p06_publication(tournament_id,revision,document,published_by)
 values(ev,1,'{"title":"P08 synthetic public document","team":false,"revision":1,"bracket":{},"knockoutMatches":[],"podium":[]}',own)
 on conflict(tournament_id) do update set document=excluded.document,revision=excluded.revision,published_by=excluded.published_by,active=true,published_at=clock_timestamp();
 insert into private.p06_publication(tournament_id,revision,document,published_by)
 values(ev,2,'{"title":"P08 synthetic public document","team":false,"revision":2,"bracket":{},"knockoutMatches":[],"podium":[]}',own)
 on conflict(tournament_id) do update set document=excluded.document,revision=excluded.revision,published_by=excluded.published_by,active=true,published_at=clock_timestamp();
 begin
   insert into private.p06_publication(tournament_id,revision,document,published_by) values(other,1,'{}',own);
   raise exception 'Unlinked event publication allowed';
 exception when insufficient_privilege then null;
 end;
 raise notice 'P08_P06_ANONYMOUS_READ';
 perform set_config('request.jwt.claim.sub','',true);
 select document into doc from private.p08_read_publication(ev);
 if doc is null or doc->>'revision'<>'2' or doc->>'status'<>'published' or not (doc?'bracket') then raise exception 'Public projection incorrect'; end if;
 if not exists(select from private.p08_read_publication(null::uuid) where id=ev) then raise exception 'Public list missing'; end if;
 if exists(select from private.p08_read_publication(other)) or exists(select from private.p06_publication where tournament_id=ev)
    or exists(select from public.tournaments where id=ev) then raise exception 'Raw or unlinked access'; end if;
 raise notice 'P08_P06_UNRELATED_ACTOR';
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 update private.p06_publication set active=false where tournament_id=ev;
 get diagnostics n=row_count;
 if n<>0 then raise exception 'Unauthorized revoke'; end if;
 raise notice 'P08_P06_BRACKET_VISIBILITY';
 perform set_config('request.jwt.claim.sub',own::text,true);
 update public.tournaments set platform_settings=jsonb_set(platform_settings,'{publicBracket}','false') where id=ev;
 perform set_config('request.jwt.claim.sub','',true);
 select document into doc from private.p08_read_publication(ev);
 if doc is null or doc?'bracket' or doc?'knockoutMatches' or doc?'podium' then raise exception 'Hidden bracket disclosed'; end if;
 raise notice 'P08_P06_OWNER_REVOKE';
 perform set_config('request.jwt.claim.sub',own::text,true);
 update private.p06_publication set active=false where tournament_id=ev;
 get diagnostics n=row_count;
 if n<>1 then raise exception 'Owner revoke blocked'; end if;
 perform set_config('request.jwt.claim.sub','',true);
 if exists(select from private.p08_read_publication(ev)) then raise exception 'Revoked public document visible'; end if;
end
$test$;
reset role;
rollback;
\echo P08_P06_PUBLICATION_BOUNDARIES_PASS
