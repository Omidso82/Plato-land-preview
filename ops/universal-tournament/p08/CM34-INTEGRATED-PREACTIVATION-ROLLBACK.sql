-- REVIEW CANDIDATE. Never apply this driver to Production or shared Staging.
-- Run with psql -X -v ON_ERROR_STOP=1 -f this-file in the SEC015 restored,
-- disposable network-none PostgreSQL copy only. The final candidate migrations COMMIT.
-- Then revert the committed install before activation. Preserve the existing
-- SEC015 cleanup and compare its independent before/after pg_dump snapshots.
-- This does not test hosted Edge/IR TLS or grant the runtime login.
\set ON_ERROR_STOP on
do $guard$
begin
  if current_setting('listen_addresses') <> '' or inet_server_addr() is not null then
    raise exception 'P08 acceptance requires isolated socket-only restore';
  end if;
  if exists (select from pg_roles where rolname in ('p08_match_writer','p08_ir_service')) then
    raise exception 'P08 roles already exist; refuse this fresh-install rehearsal';
  end if;
  if not exists (select from pg_attribute where attrelid='public.plato_land_suspension_records'::regclass and attname='source_series_id' and attnotnull and not attisdropped) or exists (select from pg_attribute where attrelid='public.plato_land_suspension_records'::regclass and attname='external_source_series_id' and not attisdropped) then
    raise exception 'Unexpected legacy suspension schema';
  end if;
  if to_regclass('private.p02_registration_config') is not null then
    raise exception 'P08 already installed; refuse rehearsal';
  end if;
end
$guard$;
-- Capture exact legacy bodies, owners and ACLs before applying P06.
create temp table p08_acceptance_legacy_defs on commit preserve rows as
select p.oid, pg_get_functiondef(p.oid) as body, p.proowner, p.proacl
from pg_proc p where p.oid in (
  'public.tournament_knockout_public_index()'::regprocedure,
  'public.tournament_knockout_public_bracket(uuid)'::regprocedure,
  'public.plato_land_suspension_admin(text,uuid,uuid,uuid,text,boolean,uuid[],uuid,integer,integer)'::regprocedure,
  'public.plato_land_temp_player_suspension_history(uuid)'::regprocedure,
  'public.capture_audit_event()'::regprocedure
);
do $check$ begin
  if (select count(*) from pg_temp.p08_acceptance_legacy_defs) <> 5 then
    raise exception 'All five legacy functions must exist';
  end if;
end $check$;
\echo P08_CM31_INSTALL_20261216010000
\ir ../p02/20261216010000_tournament_registration_candidate.sql
\echo P08_CM31_INSTALL_20261216020000
\ir ../p03/20261216020000_group_storage_candidate.sql
\echo P08_CM31_INSTALL_20261216030000
\ir ../p04/20261216030000_versioned_knockout_candidate.sql
\echo P08_CM31_INSTALL_20261216040000
\ir ../p05/20261216040000_adaptive_admin_candidate.sql
\echo P08_CM31_INSTALL_20261216050000
\ir ../p06/20261216050000_publication_candidate.sql
\echo P08_CM31_INSTALL_20261216060000
\ir ../p07/20261216060000_prediction_registry_candidate.sql
\echo P08_CM31_INSTALL_CM27
\ir CM27-CENTRAL-SUSPENSION-CANDIDATE.sql
\echo P08_CM34_INSTALL_AUTH_COMPAT
\ir CM34-AUTH-COMPAT-CANDIDATE.sql
\echo P08_CM31_INSTALL_CORE
\ir CORE-RUNTIME-ACCESS-CANDIDATE.sql
\echo P08_CM31_INSTALL_P06
\ir P06-RUNTIME-ACCESS-CANDIDATE.sql
\echo P08_CM31_INSTALL_P07
\ir P07-RUNTIME-ACCESS-CANDIDATE.sql
\echo P08_CM31_INSTALL_CM28
\ir CM28-REGISTRATION-ELIGIBILITY-CANDIDATE.sql
\echo P08_CM31_INSTALL_CM30
\ir CM30-OFFICIAL-LIFECYCLE-CANDIDATE.sql
-- The migrations above were individually committed, not rolled back
-- by wrapping the install in a transaction.
\echo P08_INSTALL_COMMITTED
begin;
-- Prevent concurrent activation/data writes while checking and undoing.
lock table public.tournaments, public.registrations, public.registration_members,
  public.matches, public.tournament_results, public.tournament_knockout_draws,
  private.p07_registry_revision,
  private.p07_registry_roster,
  private.p07_evaluation,
  private.p07_custom_key,
  private.p07_answer,
  private.p07_question,
  private.p07_legacy_mench_event,
  private.p06_delivery,
  private.p06_publication,
  private.p05_member_history,
  private.p05_member_change_token,
  private.p03_group_audit,
  private.p03_group_stage,
  private.p02_registration_config,
  private.p02_legacy_tournament_link,
  private.p02_external_series,
  private.p02_league_game, public.plato_land_suspension_records in access exclusive mode;
do $guard$
begin
  if (select count(*) from pg_roles where rolname in ('p08_ir_service','p08_match_writer') and not rolcanlogin and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls) <> 2 then
    raise exception 'Unexpected runtime roles; refuse rollback';
  end if;
  if exists (select from pg_shdepend where refclassid='pg_authid'::regclass and deptype='o' and refobjid in (select oid from pg_roles where rolname in ('p08_ir_service','p08_match_writer'))) then
    raise exception 'Fresh runtime role owns objects; refuse rollback';
  end if;
  if exists (select from pg_auth_members m
    join pg_roles r on r.oid=m.roleid join pg_roles u on u.oid=m.member
    where (r.rolname in ('p08_ir_service','p08_match_writer') or u.rolname in ('p08_ir_service','p08_match_writer'))
      and not (r.rolname='p08_match_writer' and u.rolname in (current_user,'p08_ir_service'))) then
    raise exception 'Unexpected runtime membership; refuse rollback';
  end if;
  if exists (select from pg_stat_activity where usename in ('p08_ir_service','p08_match_writer')) then
    raise exception 'Runtime session detected';
  end if;
  if exists (select from public.plato_land_suspension_records where external_source_series_id is not null or source_series_id is null) then
    raise exception 'Refuse rollback: new suspension records exist';
  end if;
  if has_table_privilege('p08_ir_service','private.p02_external_series','SELECT') then
    raise exception 'Unexpected raw external series access';
  end if;
  if exists (select from private.p07_registry_revision) then
    raise exception 'Refuse rollback: private.p07_registry_revision contains data';
  end if;
  if exists (select from private.p07_registry_roster) then
    raise exception 'Refuse rollback: private.p07_registry_roster contains data';
  end if;
  if exists (select from private.p07_evaluation) then
    raise exception 'Refuse rollback: private.p07_evaluation contains data';
  end if;
  if exists (select from private.p07_custom_key) then
    raise exception 'Refuse rollback: private.p07_custom_key contains data';
  end if;
  if exists (select from private.p07_answer) then
    raise exception 'Refuse rollback: private.p07_answer contains data';
  end if;
  if exists (select from private.p07_question) then
    raise exception 'Refuse rollback: private.p07_question contains data';
  end if;
  if exists (select from private.p07_legacy_mench_event) then
    raise exception 'Refuse rollback: private.p07_legacy_mench_event contains data';
  end if;
  if exists (select from private.p06_delivery) then
    raise exception 'Refuse rollback: private.p06_delivery contains data';
  end if;
  if exists (select from private.p06_publication) then
    raise exception 'Refuse rollback: private.p06_publication contains data';
  end if;
  if exists (select from private.p05_member_history) then
    raise exception 'Refuse rollback: private.p05_member_history contains data';
  end if;
  if exists (select from private.p05_member_change_token) then
    raise exception 'Refuse rollback: private.p05_member_change_token contains data';
  end if;
  if exists (select from private.p03_group_audit) then
    raise exception 'Refuse rollback: private.p03_group_audit contains data';
  end if;
  if exists (select from private.p03_group_stage) then
    raise exception 'Refuse rollback: private.p03_group_stage contains data';
  end if;
  if exists (select from private.p02_registration_config) then
    raise exception 'Refuse rollback: private.p02_registration_config contains data';
  end if;
  if exists (select from private.p02_external_series) then
    raise exception 'Refuse rollback: private.p02_external_series contains data';
  end if;
  if exists (select from private.p02_legacy_tournament_link) then
    raise exception 'Refuse rollback: private.p02_legacy_tournament_link contains data';
  end if;
  if exists (select from public.matches where p03_group_id is not null or p03_round is not null or p03_revision is not null or p03_outcome is not null or p03_playoff is not null or p05_team_legs is not null) then
    raise exception 'Refuse rollback: matches contain P08 data';
  end if;
  if (select count(*) from private.p02_league_game) <> 3 or exists (
    select league_code,game_code,game_label,game_aliases from private.p02_league_game
    except values
      ('official_backgammon','backgammon','تخته‌نرد',array['تخته نرد','تختهنرد']),
      ('official_mench','mench','منچ',array['ludo']),
      ('official_football','football','فوتبال',array['soccer'])
  ) then raise exception 'Refuse rollback: league mapping has changed'; end if;
end
$guard$;

-- Revert restrictive read policies and exact prior public functions before
-- removing their new dependencies. No CASCADE or broad role cleanup.
drop policy p08_core_config_read on private.p02_registration_config;
drop policy p08_core_game_read on private.p02_league_game;
drop policy p08_core_link_read on private.p02_legacy_tournament_link;
drop policy p08_core_tournament_read on public.tournaments;
drop policy p08_core_tournament_insert on public.tournaments;
drop policy p08_core_tournament_update on public.tournaments;
drop policy p08_core_registration_read on public.registrations;
drop policy p08_core_registration_update on public.registrations;
drop policy p08_core_member_read on public.registration_members;
drop policy p08_core_evidence_read on public.registration_evidence;
drop policy p08_core_evidence_update on public.registration_evidence;
drop policy p08_core_series_read on public.plato_land_league_series;
drop policy p08_core_series_event_read on public.plato_land_league_series_events;
drop policy p08_core_suspension_read on public.plato_land_suspension_records;
drop policy p08_core_match_read on public.matches;
drop policy p08_core_standing_read on public.tournament_results;
drop policy p08_core_group_read on private.p03_group_stage;
drop policy p08_core_group_create on private.p03_group_stage;
drop policy p08_core_group_update on private.p03_group_stage;
drop policy p08_core_group_audit_read on private.p03_group_audit;
drop policy p08_core_group_audit_insert on private.p03_group_audit;
drop policy p08_core_draw_read on public.tournament_knockout_draws;
drop policy p08_core_draw_insert on public.tournament_knockout_draws;
drop policy p08_core_draw_update on public.tournament_knockout_draws;
drop policy p08_core_draw_history_insert on public.tournament_knockout_result_history;
drop policy p08_core_audit_trigger_insert on public.audit_logs;
drop policy p08_core_writer_audit_trigger_insert on public.audit_logs;
drop policy p08_core_registration_notification_trigger_insert on public.user_notifications;
drop policy p08_p06_owner_read on private.p06_publication;
drop policy p08_p06_owner_insert on private.p06_publication;
drop policy p08_p06_owner_update on private.p06_publication;
drop policy p08_p07_question_read on private.p07_question;
drop policy p08_p07_question_insert on private.p07_question;
drop policy p08_p07_question_update on private.p07_question;
drop policy p08_p07_answer_read on private.p07_answer;
drop policy p08_p07_answer_insert on private.p07_answer;
drop policy p08_p07_key_read on private.p07_custom_key;
drop policy p08_p07_key_insert on private.p07_custom_key;
drop policy p08_p07_evaluation_read on private.p07_evaluation;
drop policy p08_p07_evaluation_insert on private.p07_evaluation;
drop policy p08_match_writer_scope on public.matches;
drop policy p08_standing_writer_scope on public.tournament_results;
drop policy p06_registration_raw_read on public.registrations;
drop policy p06_member_raw_read on public.registration_members;
drop policy p06_match_raw_read on public.matches;
drop policy p06_result_raw_read on public.tournament_results;
do $restore$
declare f record;
begin
  for f in select * from pg_temp.p08_acceptance_legacy_defs order by oid loop
    execute f.body;
  end loop;
end
$restore$;
drop trigger p02_registration_guard on public.registrations;
drop trigger p02_registration_member_guard on public.registration_members;
drop trigger p02_registration_check on public.registrations;
drop trigger p02_registration_members_check on public.registration_members;
drop trigger p02_tournament_guard on public.tournaments;
drop trigger p03_protect_match on public.matches;
drop trigger p03_protect_standing on public.tournament_results;
drop trigger p04_guard_versioned_knockout on public.tournament_knockout_draws;
drop view private.p02_suspension_series_names restrict;
drop function private.p08_prediction_accepts(uuid,jsonb),
  private.p08_prediction_open(uuid),
  private.p08_prediction_event(uuid),
  private.p08_prediction_visible(uuid),
  private.p08_prediction_legacy(uuid),
  private.p08_read_publication(uuid),
  private.p08_core_managed(uuid,text[]),
  private.p08_runtime_uid(),
  private.p02_internal_eligible(uuid,text),
  private.p02_external_roster_eligible(uuid,text),
  private.p02_lock_planned_series(uuid),
  private.p02_external_suspension_sources(),
  private.p02_external_suspension_players(uuid),
  private.p02_external_suspension_admin(text,uuid,uuid,text,boolean,uuid[],uuid),
  private.p02_external_suspension_status(uuid,text),
  private.p02_suspension_target_numbers(text,integer),
  private.p06_can_read_raw(uuid,text[]),
  private.p05_replace_member(uuid,uuid,text,text,text,text),
  private.p04_guard_versioned_knockout(),
  private.p03_protect_group_rows(),
  private.p03_has_group_stage(uuid),
  public.p02_activate_registration(uuid,uuid,jsonb),
  private.p02_external_draft_series(),
  public.p02_link_legacy_tournament(uuid,uuid),
  public.p02_lock_registration_roster(uuid),
  private.p02_tournament_guard(),
  private.p02_registration_check_at_commit(),
  private.p02_registration_member_guard(),
  private.p02_registration_guard(),
  private.p02_validate_members(uuid,uuid),
  private.p02_check_eligible(uuid,text),
  private.p02_is_eligible(uuid,text),
  private.p02_game_matches(text,private.p02_league_game) restrict;
alter table public.plato_land_suspension_records
  drop constraint p08_suspension_external_numbered,
  drop constraint p08_suspension_one_source,
  drop column external_source_series_id restrict,
  alter column source_series_id set not null;
drop table private.p07_registry_revision,
  private.p07_registry_roster,
  private.p07_evaluation,
  private.p07_custom_key,
  private.p07_answer,
  private.p07_question,
  private.p07_legacy_mench_event,
  private.p06_delivery,
  private.p06_publication,
  private.p05_member_history,
  private.p05_member_change_token,
  private.p03_group_audit,
  private.p03_group_stage,
  private.p02_registration_config,
  private.p02_legacy_tournament_link,
  private.p02_external_series,
  private.p02_league_game restrict;
-- The registration config CHECK depends on p02_rules_valid; remove it only
-- after its owning table is gone. Keep RESTRICT for all objects.
drop function private.p02_rules_valid(jsonb),
  private.p02_score_rule_valid(jsonb),
  private.p02_rule_integer(jsonb,integer,integer) restrict;
-- Only fresh, verified object-free roles on the socket-only copy. Remove their grants.
drop owned by p08_ir_service, p08_match_writer restrict;
alter table public.matches
  drop column p03_group_id restrict,
  drop column p03_round restrict,
  drop column p03_revision restrict,
  drop column p03_outcome restrict,
  drop column p03_playoff restrict,
  drop column p05_team_legs restrict;
drop role p08_ir_service, p08_match_writer;
do $verify$
begin
  if exists (select from pg_temp.p08_acceptance_legacy_defs f
    left join pg_proc p on p.oid=f.oid
    where p.oid is null or pg_get_functiondef(p.oid) is distinct from f.body
      or p.proowner is distinct from f.proowner or p.proacl is distinct from f.proacl) then
    raise exception 'Legacy function definition, owner or ACL changed';
  end if;
end
$verify$;
commit;
drop table pg_temp.p08_acceptance_legacy_defs;
\echo P08_PREACTIVATION_ROLLBACK_COMMITTED
-- Independent full catalog/data snapshot equality is still mandatory.
