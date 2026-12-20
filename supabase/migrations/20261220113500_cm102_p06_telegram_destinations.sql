-- Candidate only: owner-only Telegram destination reservations. Apply with SEC015 gate.
begin;
set local lock_timeout='5s';
alter table private.p06_delivery add column destination text
  check (destination in ('test_group','main_channel'));
-- Existing rows keep NULL: unknown, never guessed. Preserve uniqueness for legacy and each new destination.
alter table private.p06_delivery drop constraint p06_delivery_pkey;
create unique index p06_delivery_destination_unique on private.p06_delivery
  (tournament_id,revision,template,part,destination) nulls not distinct;
-- No public/API roles granted access. The existing restricted IR runtime gets only columns needed.
revoke all on private.p06_delivery from public,anon,authenticated,service_role;
grant select(tournament_id,revision,template,part,destination,state,created_at),
  insert(tournament_id,revision,template,part,actor_id,state,destination),
  update(state) on private.p06_delivery to p08_ir_service;
create policy cm102_delivery_select on private.p06_delivery for select to p08_ir_service
 using (private.has_role(array['owner']) and private.p08_core_managed(tournament_id,array['results']));
create policy cm102_delivery_insert on private.p06_delivery for insert to p08_ir_service
 with check (private.has_role(array['owner']) and private.p08_core_managed(tournament_id,array['results']) and actor_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid and private.is_tournament_public(tournament_id) and state='reserved' and destination is not null);
create policy cm102_delivery_update on private.p06_delivery for update to p08_ir_service
 using (private.has_role(array['owner']) and private.p08_core_managed(tournament_id,array['results']) and destination is not null and state='reserved')
 with check (private.has_role(array['owner']) and private.p08_core_managed(tournament_id,array['results']) and destination is not null and state in ('sent','unconfirmed'));
commit;
