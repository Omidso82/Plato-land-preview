-- P08/P05 access candidate; never run on Production until isolated acceptance.
-- NOLOGIN is intentional. Credential provisioning and activation are separate.
begin;
do $guard$
begin
  if exists (select 1 from pg_roles where rolname='p08_ir_service') then
    raise exception 'P08 runtime role already exists';
  end if;
  if to_regclass('private.p02_registration_config') is null
      or to_regclass('private.p03_group_stage') is null
      or to_regclass('private.p05_member_history') is null
      or not exists(select 1 from pg_roles where rolname='p08_match_writer' and not rolcanlogin and not rolbypassrls and not rolsuper) then
    raise exception 'P02-P05 installation prerequisite missing';
  end if;
end
$guard$;
create role p08_ir_service nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant p08_match_writer to p08_ir_service with inherit false, set true;
grant usage on schema public, private to p08_ir_service;
grant execute on function private.p08_runtime_uid() to p08_ir_service,p08_match_writer;
do $managed_auth$ begin
  if has_schema_privilege('p08_ir_service','auth','USAGE') or has_schema_privilege('p08_match_writer','auth','USAGE')
     or not has_function_privilege('p08_ir_service','auth.uid()','EXECUTE')
     or not has_function_privilege('p08_match_writer','auth.uid()','EXECUTE') then
    raise exception 'P08 roles must not require auth schema access';
  end if;
end $managed_auth$;
grant execute on function private.has_role(text[]),
 private.can_manage_tournament_section(uuid,text), private.can_manage_tournament(uuid),
 private.p02_is_eligible(uuid,text), private.plato_land_check_suspension(uuid,text),
 private.plato_land_suspension_targets(uuid),
 public.p02_activate_registration(uuid,uuid,jsonb), public.p02_lock_registration_roster(uuid),
 public.review_tournament_registration(uuid,boolean),
 private.p05_replace_member(uuid,uuid,text,text,text,text)
 to p08_ir_service;

-- These helpers are SECURITY INVOKER, and never broaden existing permissions.
create function private.p08_core_managed(event_id uuid, sections text[])
 returns boolean language sql stable security invoker set search_path='' as $$
 select private.p08_runtime_uid() is not null
   and exists(select from private.p02_registration_config c where c.tournament_id=event_id)
   and exists(select from unnest(sections) s where private.can_manage_tournament_section(event_id,s))
 $$;
revoke all on function private.p08_core_managed(uuid,text[]) from public;
grant execute on function private.p08_core_managed(uuid,text[]) to p08_ir_service;

-- Config predicate does not call p08_core_managed (avoid recursive RLS).
grant select on private.p02_registration_config,private.p02_league_game,private.p02_legacy_tournament_link to p08_ir_service;
grant execute on function private.p02_external_draft_series() to p08_ir_service;
create policy p08_core_config_read on private.p02_registration_config for select to p08_ir_service
 using (auth.uid() is not null and (select private.has_role(array['owner']) or private.can_manage_tournament(tournament_id)));
create policy p08_core_game_read on private.p02_league_game for select to p08_ir_service using (auth.uid() is not null);
create policy p08_core_link_read on private.p02_legacy_tournament_link for select to p08_ir_service
 using (auth.uid() is not null and (select private.has_role(array['owner'])));

grant select (id,title,game_type,status,registration_open,capacity,platform_settings,created_by,completed_at) on public.tournaments to p08_ir_service;
grant insert (id,title,game_type,status,registration_open,capacity,platform_settings,created_by) on public.tournaments to p08_ir_service;
grant update (status,registration_open,platform_settings,completed_at) on public.tournaments to p08_ir_service;
create policy p08_core_tournament_read on public.tournaments for select to p08_ir_service
 using (private.p08_core_managed(id,array['registrations','groups','schedule','results']));
create policy p08_core_tournament_insert on public.tournaments for insert to p08_ir_service
 with check (auth.uid() is not null and (select private.has_role(array['owner'])) and created_by=auth.uid() and status='draft' and not registration_open);
-- SELECT FOR UPDATE also checks UPDATE USING. Managers can lock a scoped event;
-- only the owner may persist a lifecycle/settings change (WITH CHECK).
create policy p08_core_tournament_update on public.tournaments for update to p08_ir_service
 using (private.p08_core_managed(id,array['registrations','groups','schedule','results']))
 with check (private.p08_core_managed(id,array['registrations']) and (select private.has_role(array['owner'])));

-- The adapters use to_jsonb(row) for historical compatibility. Their reads
-- remain restricted by tournament/actor RLS; no unrelated profile/auth tables.
grant select on public.registrations,public.registration_members to p08_ir_service;
grant update (status,is_reserve,reserve_position) on public.registrations to p08_ir_service;
create policy p08_core_registration_read on public.registrations for select to p08_ir_service
 using (private.p08_core_managed(tournament_id,array['registrations'])
   or (status in ('approved','registered') and not is_reserve and private.p08_core_managed(tournament_id,array['groups','schedule','results'])));
create policy p08_core_registration_update on public.registrations for update to p08_ir_service
 using (private.p08_core_managed(tournament_id,array['registrations']))
 with check (private.p08_core_managed(tournament_id,array['registrations']));
create policy p08_core_member_read on public.registration_members for select to p08_ir_service
 using (exists(select from public.registrations r where r.id=registration_id and r.tournament_id=registration_members.tournament_id));
-- review_tournament_registration is SECURITY INVOKER and updates evidence review metadata.
grant select (registration_id), update (reviewer_id,reviewed_at,extraction_status) on public.registration_evidence to p08_ir_service;
create policy p08_core_evidence_read on public.registration_evidence for select to p08_ir_service
 using (exists(select from public.registrations r where r.id=registration_id and private.p08_core_managed(r.tournament_id,array['registrations'])));
create policy p08_core_evidence_update on public.registration_evidence for update to p08_ir_service
 using (exists(select from public.registrations r where r.id=registration_id and private.p08_core_managed(r.tournament_id,array['registrations'])))
 with check (reviewer_id=auth.uid() and extraction_status='reviewed' and exists(select from public.registrations r where r.id=registration_id and private.p08_core_managed(r.tournament_id,array['registrations'])));

-- Suspension checks are INVOKER; metadata must include all series needed by the
-- existing target computation, but suspension records are scoped to managed rosters.
grant select (id,series_number,series_name,league_code,lifecycle_status,registration_source_table,registration_source_key) on public.plato_land_league_series to p08_ir_service;
grant select (series_id,event_type) on public.plato_land_league_series_events to p08_ir_service;
grant select (record_status,plato_id_normalized,source_series_id,target_numbers,target_league_code) on public.plato_land_suspension_records to p08_ir_service;
create policy p08_core_series_read on public.plato_land_league_series for select to p08_ir_service using (auth.uid() is not null);
create policy p08_core_series_event_read on public.plato_land_league_series_events for select to p08_ir_service using (auth.uid() is not null);
create policy p08_core_suspension_read on public.plato_land_suspension_records for select to p08_ir_service
 using (record_status='active' and exists (
   select from public.registrations r
   where private.p08_core_managed(r.tournament_id,array['registrations'])
     and (btrim(r.plato_id) collate pg_catalog."C" = plato_land_suspension_records.plato_id_normalized collate pg_catalog."C"
       or exists(select from public.registration_members m where m.registration_id=r.id and m.tournament_id=r.tournament_id
          and btrim(m.plato_id) collate pg_catalog."C" = plato_land_suspension_records.plato_id_normalized collate pg_catalog."C"))
 ));

grant select on public.matches,public.tournament_results to p08_ir_service;
create policy p08_core_match_read on public.matches for select to p08_ir_service
 using (private.p08_core_managed(tournament_id,array['groups','schedule','results']));
create policy p08_core_standing_read on public.tournament_results for select to p08_ir_service
 using (private.p08_core_managed(tournament_id,array['groups','results']));
grant select on private.p03_group_stage to p08_ir_service;
grant insert (tournament_id,groups), update (revision,finalized) on private.p03_group_stage to p08_ir_service;
grant select,insert on private.p03_group_audit to p08_ir_service;
create policy p08_core_group_read on private.p03_group_stage for select to p08_ir_service
 using (private.p08_core_managed(tournament_id,array['groups','schedule','results']));
create policy p08_core_group_create on private.p03_group_stage for insert to p08_ir_service
 with check (private.p08_core_managed(tournament_id,array['groups']));
create policy p08_core_group_update on private.p03_group_stage for update to p08_ir_service
 using (private.p08_core_managed(tournament_id,array['groups','results']))
 with check (private.p08_core_managed(tournament_id,array['groups','results']));
create policy p08_core_group_audit_read on private.p03_group_audit for select to p08_ir_service
 using (private.p08_core_managed(tournament_id,array['groups','schedule','results']));
create policy p08_core_group_audit_insert on private.p03_group_audit for insert to p08_ir_service
 with check (actor_id=auth.uid() and private.p08_core_managed(tournament_id,array['groups','results']));

grant select on public.tournament_knockout_draws to p08_ir_service;
grant insert (tournament_id,draw,locked_by), update (draw,revision,updated_at) on public.tournament_knockout_draws to p08_ir_service;
grant insert (tournament_id,match_key,previous_result,new_result,reason,recorded_by) on public.tournament_knockout_result_history to p08_ir_service;
create policy p08_core_draw_read on public.tournament_knockout_draws for select to p08_ir_service
 using (private.p08_core_managed(tournament_id,array['groups','schedule','results']));
create policy p08_core_draw_insert on public.tournament_knockout_draws for insert to p08_ir_service
 with check (locked_by=auth.uid() and private.p08_core_managed(tournament_id,array['results']));
create policy p08_core_draw_update on public.tournament_knockout_draws for update to p08_ir_service
 using (private.p08_core_managed(tournament_id,array['results','schedule']))
 with check (private.p08_core_managed(tournament_id,array['results','schedule']));
create policy p08_core_draw_history_insert on public.tournament_knockout_result_history for insert to p08_ir_service
 with check (recorded_by=auth.uid() and private.p08_core_managed(tournament_id,array['results']));

-- Existing audit/notification triggers are SECURITY INVOKER. Preserve them.
-- A direct INSERT, even by an authenticated owner claim, must not create
-- audit rows or notifications through the runtime role (trigger depth > 0).
grant insert (actor_id,action,entity_type,entity_id,details,created_at)
  on public.audit_logs to p08_ir_service,p08_match_writer;
create policy p08_core_audit_trigger_insert on public.audit_logs for insert to p08_ir_service
 with check (pg_trigger_depth()>0 and actor_id=auth.uid() and
   case when (details->>'tournament_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
     (entity_type='tournaments' and entity_id=details->>'tournament_id'
       and (select private.has_role(array['owner']))
       and ((action='insert' and details->>'status_after'='draft')
         or (action='update' and private.p08_core_managed((details->>'tournament_id')::uuid,array['registrations']))))
     or (entity_type='registrations' and action='update'
       and private.p08_core_managed((details->>'tournament_id')::uuid,array['registrations'])
       and exists(select from public.registrations r where r.id::text=entity_id and r.tournament_id::text=details->>'tournament_id'))
   else false end);

-- The group/standing writer already has a single-event GUC and protected
-- table rows. Allow the existing audit trigger, not direct log writes.
grant execute on function private.can_manage_tournament_section(uuid,text) to p08_match_writer;
create policy p08_core_writer_audit_trigger_insert on public.audit_logs for insert to p08_match_writer
 with check (pg_trigger_depth()>0 and actor_id=auth.uid() and entity_type='tournament_results'
   and action in ('insert','update') and details->>'tournament_id'=current_setting('plato.p08_write_tournament',true)
   and case when (details->>'tournament_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
     (private.can_manage_tournament_section((details->>'tournament_id')::uuid,'results') or private.can_manage_tournament_section((details->>'tournament_id')::uuid,'groups'))
   else false end);

-- Existing in-account registration notifications, never Telegram/external send.
grant insert (user_id,tournament_id,notification_type,title,body) on public.user_notifications to p08_ir_service;
create policy p08_core_registration_notification_trigger_insert on public.user_notifications for insert to p08_ir_service
 with check (pg_trigger_depth()>0 and
   notification_type in ('registration_approved','registration_rejected','registration_withdrawn','reserve_promoted')
   and private.p08_core_managed(tournament_id,array['registrations'])
   and exists(select from public.registrations r where r.player_id=user_notifications.user_id and r.tournament_id=user_notifications.tournament_id));

-- P06/P07 access is intentionally absent. Do not unlock the shared Edge yet.
-- All existing policies and grants for browser roles remain unchanged.
commit;
