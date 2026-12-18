-- P08/P06 access extension. Apply only after CM19 core role on disposable copy.
-- No Telegram delivery or P07 permissions. No grants to browser roles.
begin;
do $guard$
begin
  if not exists(select from pg_roles where rolname='p08_ir_service' and not rolcanlogin and not rolbypassrls and not rolsuper)
     or to_regprocedure('private.p08_core_managed(uuid,text[])') is null
     or to_regclass('private.p06_publication') is null then
    raise exception 'P08 core role prerequisite missing';
  end if;
end
$guard$;

-- This restricted read model intentionally bypasses the raw tables' manager
-- RLS, but returns ONLY the already-published sanitized document and public
-- metadata, never registration data, raw draw, publisher id or delivery rows.
create function private.p08_read_publication(event_id uuid)
returns table(id uuid,title text,status text,archived boolean,team boolean,document jsonb,published_at timestamptz)
language sql stable security definer set search_path='' as $projection$
 select t.id,p.document->>'title',t.status::text,
    coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed',
    coalesce((p.document->>'team')::boolean,false),
    (case when coalesce(t.platform_settings->>'publicBracket'='true',false)
       then p.document else p.document-'bracket'-'knockoutMatches'-'podium' end)
       || jsonb_build_object('status',t.status,'archived',coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed'),
    p.published_at
 from private.p06_publication p join public.tournaments t on t.id=p.tournament_id
 where p.active and private.is_tournament_public(t.id)
   and exists(select from private.p02_registration_config c where c.tournament_id=t.id)
   and (event_id is null or t.id=event_id)
$projection$;
revoke all on function private.p08_read_publication(uuid) from public,anon,authenticated,service_role;
grant execute on function private.p08_read_publication(uuid) to p08_ir_service;

-- Owner-only writes via the existing P06 server; no raw public row access.
grant execute on function private.is_tournament_public(uuid) to p08_ir_service;
grant select (tournament_id,revision,document,active,published_at,published_by) on private.p06_publication to p08_ir_service;
grant insert (tournament_id,revision,document,published_by),
 update (revision,document,published_by,active,published_at) on private.p06_publication to p08_ir_service;
create policy p08_p06_owner_read on private.p06_publication for select to p08_ir_service
 using (private.has_role(array['owner']) and private.p08_core_managed(tournament_id,array['results']));
create policy p08_p06_owner_insert on private.p06_publication for insert to p08_ir_service
 with check (published_by=auth.uid() and private.has_role(array['owner'])
   and private.p08_core_managed(tournament_id,array['results']) and private.is_tournament_public(tournament_id));
create policy p08_p06_owner_update on private.p06_publication for update to p08_ir_service
 using (private.has_role(array['owner']) and private.p08_core_managed(tournament_id,array['results']))
 with check (private.has_role(array['owner']) and private.p08_core_managed(tournament_id,array['results'])
   and (not active or (published_by=auth.uid() and private.is_tournament_public(tournament_id))));
commit;
