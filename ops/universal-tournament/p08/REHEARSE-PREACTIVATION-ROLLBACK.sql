-- REVIEW CANDIDATE. Never apply this driver to Production or shared Staging.
-- Run with psql -X -v ON_ERROR_STOP=1 -f this-file in the SEC015 restored,
-- disposable network-none PostgreSQL copy only. The six migrations COMMIT.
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
  'public.tournament_knockout_public_bracket(uuid)'::regprocedure
);
do $check$ begin
  if (select count(*) from pg_temp.p08_acceptance_legacy_defs) <> 2 then
    raise exception 'Both legacy functions must exist';
  end if;
end $check$;
\ir ../p02/20261216010000_tournament_registration_candidate.sql
\ir ../p03/20261216020000_group_storage_candidate.sql
\ir ../p04/20261216030000_versioned_knockout_candidate.sql
\ir ../p05/20261216040000_adaptive_admin_candidate.sql
\ir ../p06/20261216050000_publication_candidate.sql
\ir ../p07/20261216060000_prediction_registry_candidate.sql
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
  private.p02_league_game in access exclusive mode;
do $guard$
begin
  if exists (select from pg_roles where rolname='p08_ir_service') then
    raise exception 'Runtime login exists; use approved disable/preservation path';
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
drop function private.p06_can_read_raw(uuid,text[]),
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
-- Remove explicit grants on legacy objects before dropping the new role.
revoke all privileges on schema public, private from p08_match_writer;
revoke all privileges on table public.matches, public.tournament_results from p08_match_writer;
revoke all privileges (id,tournament_id,player_one_id,player_two_id,status,reported_by,p03_group_id,p03_round,p03_revision,p03_playoff,player_one_score,player_two_score,winner_id,p03_outcome,updated_at,scheduled_at,p05_team_legs) on table public.matches from p08_match_writer;
revoke all privileges (tournament_id,player_id,points,wins,losses,score_for,score_against) on table public.tournament_results from p08_match_writer;
alter table public.matches
  drop column p03_group_id restrict,
  drop column p03_round restrict,
  drop column p03_revision restrict,
  drop column p03_outcome restrict,
  drop column p03_playoff restrict,
  drop column p05_team_legs restrict;
drop role p08_match_writer;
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
