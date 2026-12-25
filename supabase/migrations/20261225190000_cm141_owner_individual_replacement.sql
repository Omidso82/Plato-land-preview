-- CM141: atomic owner-attested replacement of an individual before draw/start.
-- No public reopening, no actor impersonation, no client access to the context.
CREATE TABLE private.cm141_replacement_context (
  tx xid8 PRIMARY KEY,
  tournament_id uuid NOT NULL,
  outgoing_id uuid NOT NULL,
  incoming_id uuid NOT NULL,
  incoming_player uuid NOT NULL,
  plato_id text NOT NULL,
  display_name text NOT NULL,
  accepted_at timestamptz NOT NULL
);
ALTER TABLE private.cm141_replacement_context ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.cm141_replacement_context FROM PUBLIC, anon, authenticated, service_role;
CREATE FUNCTION private.cm141_owner_actor() RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $f$
DECLARE a uuid:=auth.uid();
BEGIN
  IF a IS NULL OR private.has_role(ARRAY['owner']::text[]) IS DISTINCT FROM true
     OR NOT EXISTS(SELECT 1 FROM auth.users u WHERE u.id=a AND u.email_confirmed_at IS NOT NULL AND u.deleted_at IS NULL
          AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp())) THEN
    RAISE EXCEPTION 'Owner required' USING ERRCODE='42501';
  END IF;
  RETURN a;
END $f$;
REVOKE ALL ON FUNCTION private.cm141_owner_actor() FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION private.cm141_replacement_target(p_tournament uuid,p_outgoing uuid,p_new_id text)
RETURNS TABLE(outgoing_id uuid,outgoing_plato_id text,outgoing_name text,incoming_player uuid,incoming_plato_id text,incoming_name text,rules_hash text,rules_text text)
LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $f$
DECLARE t public.tournaments%ROWTYPE; c private.p02_registration_config%ROWTYPE;
  old_r public.registrations%ROWTYPE; new_p public.profiles%ROWTYPE; n integer;
BEGIN
  IF p_tournament IS NULL OR p_outgoing IS NULL OR coalesce(btrim(p_new_id),'') !~ '^[A-Za-z0-9_-]{1,80}$' THEN RAISE EXCEPTION 'Invalid replacement' USING ERRCODE='22023'; END IF;
  SELECT * INTO STRICT t FROM public.tournaments WHERE id=p_tournament;
  SELECT * INTO STRICT c FROM private.p02_registration_config WHERE tournament_id=p_tournament;
  IF t.status<>'published' OR t.registration_open IS DISTINCT FROM false OR t.starts_at IS NULL OR t.starts_at<=clock_timestamp()
     OR c.roster_locked_at IS NOT NULL OR c.rules->>'capacity_unit' IS DISTINCT FROM 'players'
     OR coalesce(t.platform_settings->>'participation','individual')='team'
     OR coalesce((t.platform_settings->>'require_profile_screenshot')::boolean,true)
     OR t.capacity IS NULL OR t.capacity<1
     OR EXISTS(SELECT 1 FROM private.p03_group_stage g WHERE g.tournament_id=p_tournament)
     OR EXISTS(SELECT 1 FROM public.tournament_knockout_draws d WHERE d.tournament_id=p_tournament)
     OR EXISTS(SELECT 1 FROM private.p09_group_seeding s WHERE s.tournament_id=p_tournament) THEN
    RAISE EXCEPTION 'Replacement needs closed signup, unlocked undrawn individual tournament without required evidence' USING ERRCODE='55000';
  END IF;
  IF EXISTS(SELECT 1 FROM public.registrations r WHERE r.tournament_id=p_tournament AND r.status IN ('pending','registered','approved') AND (r.is_reserve OR r.status<>'approved'))
     OR (SELECT coalesce(sum(r.slot_count),0) FROM public.registrations r WHERE r.tournament_id=p_tournament AND r.status='approved' AND NOT r.is_reserve)>t.capacity THEN
    RAISE EXCEPTION 'Resolve pending registrations or reserve priority first' USING ERRCODE='55000';
  END IF;
  SELECT * INTO STRICT old_r FROM public.registrations r WHERE r.id=p_outgoing AND r.tournament_id=p_tournament
     AND r.status='approved' AND NOT r.is_reserve AND r.registration_type='individual' AND r.slot_count=1;
  SELECT count(*) INTO n FROM public.profiles p WHERE lower(btrim(p.plato_id))=lower(btrim(p_new_id));
  IF n<>1 THEN RAISE EXCEPTION 'Unique profile required' USING ERRCODE='22023'; END IF;
  SELECT * INTO STRICT new_p FROM public.profiles p WHERE lower(btrim(p.plato_id))=lower(btrim(p_new_id));
  IF new_p.plato_id IS DISTINCT FROM btrim(new_p.plato_id) OR new_p.plato_id !~ '^[A-Za-z0-9_-]{1,80}$'
     OR length(btrim(coalesce(new_p.display_name,''))) NOT BETWEEN 1 AND 80
     OR NOT EXISTS(SELECT 1 FROM auth.users u WHERE u.id=new_p.id AND u.email_confirmed_at IS NOT NULL AND u.deleted_at IS NULL
       AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp())) THEN
    RAISE EXCEPTION 'Verified profile required' USING ERRCODE='42501';
  END IF;
  IF EXISTS(SELECT 1 FROM public.registrations r WHERE r.tournament_id=p_tournament AND
      (r.player_id=new_p.id OR lower(btrim(r.plato_id))=lower(btrim(new_p.plato_id))))
     OR EXISTS(SELECT 1 FROM public.registration_members m WHERE m.tournament_id=p_tournament AND lower(btrim(m.plato_id))=lower(btrim(new_p.plato_id))) THEN
    RAISE EXCEPTION 'Participant already registered (including historical entries)' USING ERRCODE='23505';
  END IF;
  IF private.p02_internal_eligible(coalesce(c.series_id,c.external_series_id),new_p.plato_id) IS DISTINCT FROM true
     OR EXISTS(SELECT 1 FROM public.player_bans b WHERE b.normalized_plato_id=lower(btrim(new_p.plato_id)) AND b.active
         AND (b.starts_at IS NULL OR b.starts_at<=clock_timestamp()) AND (b.ends_at IS NULL OR b.ends_at>=clock_timestamp())
         AND (b.tournament_id IS NULL OR b.tournament_id=p_tournament)) THEN
    RAISE EXCEPTION 'Participant not eligible' USING ERRCODE='42501';
  END IF;
  RETURN QUERY SELECT old_r.id,old_r.plato_id,old_r.display_name,new_p.id,new_p.plato_id,btrim(new_p.display_name),md5(coalesce(t.rules,'')),coalesce(t.rules,'');
END $f$;
REVOKE ALL ON FUNCTION private.cm141_replacement_target(uuid,uuid,text) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION private.cm141_replace_core(p_tournament uuid,p_outgoing uuid,p_expected_outgoing_id text,p_new_id text,
  p_expected_new_player uuid,p_expected_rules_hash text,p_reason text,p_consent boolean,p_actor uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $f$
DECLARE x record; c private.p02_registration_config%ROWTYPE; new_id uuid:=gen_random_uuid(); at_time timestamptz:=clock_timestamp();
  before_n bigint; after_n bigint; affected integer;
BEGIN
  IF p_actor IS NULL THEN
    IF session_user<>'postgres' OR current_user<>'postgres' OR auth.uid() IS NOT NULL THEN RAISE EXCEPTION 'Maintenance role required' USING ERRCODE='42501'; END IF;
  ELSIF p_actor IS DISTINCT FROM private.cm141_owner_actor() THEN RAISE EXCEPTION 'Owner required' USING ERRCODE='42501'; END IF;
  IF p_consent IS DISTINCT FROM true OR length(btrim(coalesce(p_reason,''))) NOT BETWEEN 1 AND 300
     OR p_expected_outgoing_id IS NULL OR p_expected_new_player IS NULL OR p_expected_rules_hash IS NULL THEN
    RAISE EXCEPTION 'Owner attestation of rules acceptance and reason required' USING ERRCODE='22023';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_tournament::text,0));
  PERFORM 1 FROM public.tournaments WHERE id=p_tournament FOR UPDATE;
  SELECT * INTO STRICT c FROM private.p02_registration_config WHERE tournament_id=p_tournament FOR UPDATE;
  PERFORM 1 FROM public.registrations WHERE id=p_outgoing AND tournament_id=p_tournament FOR UPDATE;
  PERFORM 1 FROM public.profiles WHERE id=p_expected_new_player FOR SHARE;
  PERFORM 1 FROM auth.users WHERE id=p_expected_new_player FOR SHARE;
  PERFORM private.p02_lock_planned_series(p_tournament);
  SELECT * INTO STRICT x FROM private.cm141_replacement_target(p_tournament,p_outgoing,p_new_id);
  IF x.outgoing_plato_id COLLATE pg_catalog."C" IS DISTINCT FROM p_expected_outgoing_id COLLATE pg_catalog."C"
     OR x.incoming_player IS DISTINCT FROM p_expected_new_player OR x.incoming_plato_id COLLATE pg_catalog."C" IS DISTINCT FROM p_new_id COLLATE pg_catalog."C"
     OR x.rules_hash IS DISTINCT FROM p_expected_rules_hash THEN RAISE EXCEPTION 'Replacement changed; preview again' USING ERRCODE='55000'; END IF;
  PERFORM private.p02_check_eligible(coalesce(c.series_id,c.external_series_id),x.incoming_plato_id);
  SELECT count(*) INTO before_n FROM public.registrations WHERE tournament_id=p_tournament AND status='approved' AND NOT is_reserve;
  INSERT INTO private.cm141_replacement_context VALUES(pg_current_xact_id(),p_tournament,p_outgoing,new_id,x.incoming_player,x.incoming_plato_id,x.incoming_name,at_time);
  UPDATE public.registrations SET status='withdrawn' WHERE id=p_outgoing AND tournament_id=p_tournament AND status='approved';
  GET DIAGNOSTICS affected=ROW_COUNT;
  IF affected<>1 THEN RAISE EXCEPTION 'Outgoing registration changed'; END IF;
  INSERT INTO public.registrations(id,tournament_id,player_id,status,rules_accepted_at,registration_type,is_reserve,display_name,plato_id,slot_count)
    VALUES(new_id,p_tournament,x.incoming_player,'pending',at_time,'individual',false,x.incoming_name,x.incoming_plato_id,1);
  INSERT INTO public.registration_members(registration_id,tournament_id,display_name,plato_id,is_captain)
    VALUES(new_id,p_tournament,x.incoming_name,x.incoming_plato_id,true);
  PERFORM private.p02_validate_members(p_tournament,new_id);
  UPDATE public.registrations SET status='approved' WHERE id=new_id AND tournament_id=p_tournament AND status='pending';
  GET DIAGNOSTICS affected=ROW_COUNT;
  IF affected<>1 THEN RAISE EXCEPTION 'Incoming approval failed'; END IF;
  SELECT count(*) INTO after_n FROM public.registrations WHERE tournament_id=p_tournament AND status='approved' AND NOT is_reserve;
  IF after_n IS DISTINCT FROM before_n THEN RAISE EXCEPTION 'Roster capacity mismatch'; END IF;
  INSERT INTO public.audit_logs(actor_id,action,entity_type,entity_id,details)
    VALUES(p_actor,'owner_attested_individual_replacement','registrations',new_id::text,
    jsonb_build_object('tournament_id',p_tournament,'outgoing_registration_id',p_outgoing,'status_after','approved',
      'reason',btrim(p_reason),'consent_method','owner_attested_player_rules_acceptance','recorded_at',at_time,
      'rules_hash',x.rules_hash,'execution',CASE WHEN p_actor IS NULL THEN 'owner_approved_database_maintenance' ELSE 'authenticated_owner' END));
  DELETE FROM private.cm141_replacement_context WHERE tx=pg_current_xact_id();
  RETURN new_id;
END $f$;
REVOKE ALL ON FUNCTION private.cm141_replace_core(uuid,uuid,text,text,uuid,text,text,boolean,uuid) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION private.cm141_owner_preview(p_tournament uuid,p_outgoing uuid,p_new_id text)
RETURNS TABLE(outgoing_id uuid,outgoing_plato_id text,outgoing_name text,incoming_player uuid,incoming_plato_id text,incoming_name text,rules_hash text,rules_text text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
  PERFORM private.cm141_owner_actor();
  RETURN QUERY SELECT * FROM private.cm141_replacement_target(p_tournament,p_outgoing,p_new_id);
END $f$;
REVOKE ALL ON FUNCTION private.cm141_owner_preview(uuid,uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.cm141_owner_preview(uuid,uuid,text) TO authenticated;
CREATE FUNCTION private.cm141_owner_apply(p_tournament uuid,p_outgoing uuid,p_expected_outgoing_id text,p_new_id text,
  p_expected_new_player uuid,p_expected_rules_hash text,p_reason text,p_consent boolean)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE a uuid:=private.cm141_owner_actor();
BEGIN
  RETURN private.cm141_replace_core(p_tournament,p_outgoing,p_expected_outgoing_id,p_new_id,p_expected_new_player,p_expected_rules_hash,p_reason,p_consent,a);
END $f$;
REVOKE ALL ON FUNCTION private.cm141_owner_apply(uuid,uuid,text,text,uuid,text,text,boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.cm141_owner_apply(uuid,uuid,text,text,uuid,text,text,boolean) TO authenticated;

CREATE FUNCTION public.cm141_owner_preview(p_tournament uuid,p_outgoing uuid,p_new_id text)
RETURNS TABLE(outgoing_id uuid,outgoing_plato_id text,outgoing_name text,incoming_player uuid,incoming_plato_id text,incoming_name text,rules_hash text,rules_text text)
LANGUAGE sql SECURITY INVOKER SET search_path=''
AS $f$ SELECT * FROM private.cm141_owner_preview(p_tournament,p_outgoing,p_new_id) $f$;
REVOKE ALL ON FUNCTION public.cm141_owner_preview(uuid,uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cm141_owner_preview(uuid,uuid,text) TO authenticated;
CREATE FUNCTION public.cm141_owner_apply(p_tournament uuid,p_outgoing uuid,p_expected_outgoing_id text,p_new_id text,
   p_expected_new_player uuid,p_expected_rules_hash text,p_reason text,p_consent boolean)
RETURNS uuid LANGUAGE sql SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.cm141_owner_apply(p_tournament,p_outgoing,p_expected_outgoing_id,p_new_id,p_expected_new_player,p_expected_rules_hash,p_reason,p_consent) $f$;
REVOKE ALL ON FUNCTION public.cm141_owner_apply(uuid,uuid,text,text,uuid,text,text,boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cm141_owner_apply(uuid,uuid,text,text,uuid,text,text,boolean) TO authenticated;

CREATE OR REPLACE FUNCTION private.assign_registration_reserve()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_tournament public.tournaments%ROWTYPE;
 v_slots_used bigint;
 v_new_slots bigint;
 v_reserve_enabled boolean;
 v_close_days integer;
BEGIN
  IF TG_OP='INSERT' AND EXISTS(SELECT 1 FROM private.cm141_replacement_context x
       WHERE x.tx=pg_current_xact_id() AND x.tournament_id=NEW.tournament_id
         AND x.incoming_id=NEW.id AND x.incoming_player=NEW.player_id
         AND x.plato_id COLLATE pg_catalog."C"=NEW.plato_id COLLATE pg_catalog."C"
         AND x.display_name=NEW.display_name AND x.accepted_at=NEW.rules_accepted_at
         AND NEW.status='pending' AND NEW.registration_type='individual' AND NEW.slot_count=1
         AND NOT NEW.is_reserve AND NEW.reserve_position IS NULL AND NEW.team_name IS NULL AND NEW.evidence_path IS NULL) THEN
    RETURN NEW;
  END IF;

 IF auth.uid() IS NULL THEN
  RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501';
 END IF;

 SELECT * INTO v_tournament
 FROM public.tournaments
 WHERE id=NEW.tournament_id
 FOR UPDATE;

 IF NOT FOUND THEN RAISE EXCEPTION 'Tournament not found' USING ERRCODE='P0002'; END IF;
 IF v_tournament.status <> 'published'
    OR NOT v_tournament.registration_open
    OR (v_tournament.registration_starts_at IS NOT NULL AND v_tournament.registration_starts_at > pg_catalog.now())
    OR (v_tournament.registration_ends_at IS NOT NULL AND v_tournament.registration_ends_at <= pg_catalog.now())
    OR (v_tournament.starts_at IS NOT NULL AND v_tournament.starts_at <= pg_catalog.now()) THEN
  RAISE EXCEPTION 'Registration is closed' USING ERRCODE='22023';
 END IF;

 v_new_slots := greatest(1,coalesce(NEW.slot_count,1));
 NEW.slot_count := v_new_slots;
 v_reserve_enabled := coalesce((v_tournament.platform_settings->>'reserve_enabled')::boolean,false);
 IF v_tournament.capacity IS NULL THEN
  NEW.is_reserve := false;
  NEW.reserve_position := NULL;
  RETURN NEW;
 END IF;

 SELECT coalesce(pg_catalog.sum(r.slot_count),0) INTO v_slots_used
 FROM public.registrations r
 WHERE r.tournament_id=NEW.tournament_id
   AND r.status IN ('pending','approved','registered')
   AND NOT coalesce(r.is_reserve,false);

 IF v_slots_used + v_new_slots <= v_tournament.capacity THEN
  NEW.is_reserve := false;
  NEW.reserve_position := NULL;
  RETURN NEW;
 END IF;

 IF NOT v_reserve_enabled THEN
  RAISE EXCEPTION 'Tournament capacity is full' USING ERRCODE='22023';
 END IF;

 v_close_days := greatest(0,coalesce(nullif(v_tournament.platform_settings->>'reserve_close_days_before','')::integer,1));
 IF v_tournament.starts_at IS NOT NULL
    AND pg_catalog.now() >= (v_tournament.starts_at::date - pg_catalog.make_interval(days=>v_close_days)) THEN
  RAISE EXCEPTION 'Reserve registration deadline has passed' USING ERRCODE='22023';
 END IF;

 NEW.is_reserve := true;
 SELECT coalesce(pg_catalog.max(r.reserve_position),0)+1 INTO NEW.reserve_position
 FROM public.registrations r
 WHERE r.tournament_id=NEW.tournament_id
   AND r.is_reserve
   AND r.status='pending';
 RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION private.p02_registration_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  t public.tournaments%rowtype;
  config private.p02_registration_config%rowtype;
  target uuid := case when tg_op = 'DELETE' then old.tournament_id else new.tournament_id end;
  first_reserve uuid;
  first_eligible uuid;
begin
  IF TG_OP='INSERT' AND EXISTS(SELECT 1 FROM private.cm141_replacement_context x
       WHERE x.tx=pg_current_xact_id() AND x.tournament_id=NEW.tournament_id
         AND x.incoming_id=NEW.id AND x.incoming_player=NEW.player_id
         AND x.plato_id COLLATE pg_catalog."C"=NEW.plato_id COLLATE pg_catalog."C"
         AND x.display_name=NEW.display_name AND x.accepted_at=NEW.rules_accepted_at
         AND NEW.status='pending' AND NEW.registration_type='individual' AND NEW.slot_count=1
         AND NOT NEW.is_reserve AND NEW.reserve_position IS NULL AND NEW.team_name IS NULL AND NEW.evidence_path IS NULL) THEN
    RETURN NEW;
  END IF;

  IF TG_OP='UPDATE' AND (to_jsonb(NEW)-'status') IS NOT DISTINCT FROM (to_jsonb(OLD)-'status')
     AND EXISTS(SELECT 1 FROM private.cm141_replacement_context x WHERE x.tx=pg_current_xact_id() AND x.tournament_id=NEW.tournament_id
       AND ((x.outgoing_id=OLD.id AND OLD.status='approved' AND NEW.status='withdrawn')
         OR (x.incoming_id=OLD.id AND x.incoming_player=NEW.player_id AND OLD.status='pending' AND NEW.status='approved'))) THEN
    IF NEW.status='approved' THEN PERFORM private.p02_validate_members(NEW.tournament_id,NEW.id); END IF;
    RETURN NEW;
  END IF;

  if tg_op = 'UPDATE' and new.tournament_id is distinct from old.tournament_id
     and exists (select 1 from private.p02_registration_config where tournament_id = old.tournament_id) then
    raise exception 'Registration cannot move between tournaments' using errcode = '55000';
  end if;
  select * into config from private.p02_registration_config where tournament_id = target;
  if not found then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  -- Review locks a registration first. Fail with a retryable error instead of waiting
  -- behind a conflicting tournament-level operation while holding that row.
  select * into t from public.tournaments where id = target for update nowait;
  select * into config from private.p02_registration_config where tournament_id = target;

  -- CM137: tightly constrained reinstatement of a previously approved individual row.
  -- No application role gets access to the private maintenance entry point.
  if tg_op = 'UPDATE' and old.status='withdrawn' and new.status='approved'
     and session_user='postgres' and auth.uid() is null
     and current_setting('plato.cm137_reinstate',true)=old.id::text then
    if config.roster_locked_at is not null or t.status <> 'published'
       or t.starts_at is null or t.starts_at <= clock_timestamp()
       or t.registration_open is distinct from false
       or exists(select from private.p03_group_stage where tournament_id=target)
       or exists(select from public.tournament_knockout_draws where tournament_id=target) then
      raise exception 'Reinstatement requires closed signup, unlocked pre-draw roster' using errcode='55000';
    end if;
    perform private.p02_lock_planned_series(target);
    if (to_jsonb(new)-'status') is distinct from (to_jsonb(old)-'status')
       or old.registration_type is distinct from 'individual'
       or old.slot_count is distinct from 1
       or old.is_reserve is distinct from false
       or old.reserve_position is not null
       or old.rules_accepted_at is null
       or config.rules->>'capacity_unit' is distinct from 'players'
       or not exists(select from public.audit_logs a where a.entity_type='registrations'
             and a.entity_id=old.id::text and a.details->>'status_after'='approved')
       or not exists(select from public.profiles p where p.id=old.player_id
             and p.plato_id collate pg_catalog."C"=old.plato_id collate pg_catalog."C")
       or not exists(select from auth.users u where u.id=old.player_id
             and u.email_confirmed_at is not null and u.deleted_at is null
             and (u.banned_until is null or u.banned_until<=clock_timestamp())) then
       raise exception 'Reinstatement requires an unchanged previously approved verified individual' using errcode='42501';
    end if;
    if t.capacity is null or (select coalesce(sum(slot_count),0) from public.registrations
         where tournament_id=target and status in ('pending','approved','registered') and not is_reserve) >= t.capacity
       or exists(select from public.registrations where tournament_id=target
            and is_reserve and status in ('pending','approved','registered')) then
      raise exception 'No vacant main slot or reserve priority applies' using errcode='55000';
    end if;
    if nullif(btrim(current_setting('plato.cm137_reason',true)),'') is null
       or length(current_setting('plato.cm137_reason',true))>300 then
       raise exception 'Reinstatement reason required' using errcode='22023';
    end if;
    perform private.p02_validate_members(target,old.id);
    insert into public.audit_logs(actor_id,action,entity_type,entity_id,details)
      values(null,'owner_approved_maintenance_reinstatement','registrations',old.id::text,
        jsonb_build_object('tournament_id',target,'status_before','withdrawn','status_after','approved',
          'execution_role',session_user::text,'reason',btrim(current_setting('plato.cm137_reason',true))));
    return new;
  end if;
  if auth.uid() is null or config.roster_locked_at is not null
     or t.status <> 'published' or (t.starts_at is not null and t.starts_at <= clock_timestamp())
     or exists (select 1 from public.tournament_knockout_draws where tournament_id = target) then
    raise exception 'Registration roster is closed' using errcode = '55000';
  end if;
  perform private.p02_lock_planned_series(target);
  if tg_op = 'DELETE' then
    raise exception 'Use registration review to preserve roster history' using errcode = '55000';
  elsif tg_op = 'INSERT' then
    if new.player_id is distinct from auth.uid() or new.status is distinct from 'pending'
       or coalesce(new.slot_count,1) <> 1
       or new.registration_type is distinct from (case config.rules->>'capacity_unit'
           when 'teams' then 'team' else 'individual' end) then
      raise exception 'Invalid registration for opted-in tournament' using errcode = '22023';
    end if;
    if exists(select 1 from public.registrations where tournament_id = target and player_id = new.player_id) then
      raise exception 'Account already registered' using errcode = '23505';
    end if;
    if config.external_series_id is not null and not exists (
      select 1 from public.profiles p where p.id=new.player_id
        and btrim(p.plato_id) collate pg_catalog."C"=btrim(new.plato_id) collate pg_catalog."C"
    ) then raise exception 'Exact profile Plato ID required' using errcode='42501'; end if;
    perform private.p02_check_eligible(coalesce(config.series_id,config.external_series_id),new.plato_id);
    return new; -- The existing reserve trigger assigns the single player/team slot.
  end if;
  if not private.can_manage_tournament_section(target,'registrations') then
    raise exception 'Registration manager required' using errcode = '42501';
  end if;
  -- Explicit owner-recorded withdrawals preserve the row, member records and audit history.
  if new.status='withdrawn' and old.status in ('pending','approved','registered') then
    if private.cm115_can_remove_registration(target) is distinct from true then
      raise exception 'Removal permission required to record withdrawal' using errcode='42501';
    end if;
    if (to_jsonb(new)-'status') is distinct from (to_jsonb(old)-'status')
       or exists(select from private.p03_group_stage where tournament_id=target) then
      raise exception 'Withdrawal cannot modify registration details or a drawn roster' using errcode='55000';
    end if;
    return new;
  end if;
  if (to_jsonb(new) - array['status','is_reserve','reserve_position'])
      is distinct from (to_jsonb(old) - array['status','is_reserve','reserve_position'])
     or old.status <> 'pending'
     or new.status not in ('pending','approved','rejected')
     or (not old.is_reserve and new.is_reserve)
     or (new.is_reserve and new.status = 'approved')
     or (new.is_reserve is not distinct from old.is_reserve and new.reserve_position is distinct from old.reserve_position) then
    raise exception 'Invalid registration review transition' using errcode = '55000';
  end if;
  if old.is_reserve and not new.is_reserve then
    select id into first_reserve from public.registrations where tournament_id = target
      and is_reserve and status = 'pending' order by reserve_position nulls last, created_at, id limit 1;
    if new.reserve_position is not null
       or new.status <> 'pending'
       or (t.capacity is not null and (select coalesce(sum(slot_count),0) from public.registrations
         where tournament_id = target and status in ('pending','approved','registered') and not is_reserve) >= t.capacity) then
      raise exception 'Reserve order or capacity blocked promotion' using errcode = '55000';
    end if;
    select r.id into first_eligible from public.registrations r where r.tournament_id = target
      and r.is_reserve and r.status = 'pending'
      and private.p02_internal_eligible(coalesce(config.series_id,config.external_series_id),r.plato_id)
      and not exists (select 1 from public.registration_members m where m.registration_id = r.id
        and not private.p02_internal_eligible(coalesce(config.series_id,config.external_series_id),m.plato_id))
      order by r.reserve_position nulls last,r.created_at,r.id limit 1;
    if first_eligible is distinct from old.id then
      if first_reserve is distinct from old.id then
        raise exception 'Reserve order blocked promotion' using errcode = '55000';
      end if;
      -- The legacy review RPC attempts the head after rejecting a main entry.
      -- Retain skipped rows and positions. The nested update reuses this guard.
      if first_eligible is not null then
        update public.registrations set is_reserve=false,reserve_position=null where id=first_eligible;
      end if;
      return null;
    end if;
  end if;
  if new.status = 'approved' or (old.is_reserve and not new.is_reserve) then
    perform private.p02_validate_members(target,old.id);
  end if;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION private.p02_registration_member_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target uuid := case when tg_op = 'DELETE' then old.tournament_id else new.tournament_id end;
  parent uuid := case when tg_op = 'DELETE' then old.registration_id else new.registration_id end;
  parent_tournament uuid;
  config private.p02_registration_config%rowtype;
begin

  IF TG_OP='INSERT' AND EXISTS(SELECT 1 FROM private.cm141_replacement_context x JOIN public.registrations r ON r.id=x.incoming_id
     WHERE x.tx=pg_current_xact_id() AND x.tournament_id=NEW.tournament_id AND x.incoming_id=NEW.registration_id
       AND r.tournament_id=NEW.tournament_id AND r.player_id=x.incoming_player AND r.status='pending'
       AND x.plato_id COLLATE pg_catalog."C"=NEW.plato_id COLLATE pg_catalog."C"
       AND x.display_name=NEW.display_name AND NEW.is_captain) THEN RETURN NEW; END IF;

  if tg_op='UPDATE' and exists (
    select 1 from private.p05_member_change_token m where m.registration_id=old.registration_id and m.tx=pg_current_xact_id()
  ) then return new; end if;
  select tournament_id into parent_tournament from public.registrations where id = parent;
  if tg_op = 'UPDATE' and exists (select 1 from private.p02_registration_config where tournament_id = old.tournament_id) then
    raise exception 'Registration members cannot be edited' using errcode = '55000';
  end if;
  select * into config from private.p02_registration_config where tournament_id in (target,parent_tournament) limit 1;
  if not found then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  perform 1 from public.tournaments where id = target for update nowait;
  select * into config from private.p02_registration_config where tournament_id = target;
  if tg_op <> 'INSERT' or target is distinct from parent_tournament or config.roster_locked_at is not null
     or not exists (select 1 from public.registrations where id = parent and player_id = auth.uid() and status = 'pending') then
    raise exception 'Registration member change denied' using errcode = '42501';
  end if;
  if config.external_series_id is not null then
    perform private.p02_lock_planned_series(target);
    if not exists(select from public.tournaments t where t.id=target and t.registration_open and t.status='published') then
      raise exception 'Registration roster is closed' using errcode='55000';
    end if;
  end if;
  perform private.p02_check_eligible(coalesce(config.series_id,config.external_series_id),new.plato_id);
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION private.p02_withdrawal_promote_trigger()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin

  -- Core already refuses any active reserve; no promotion is skipped when one exists.
  IF OLD.status='approved' AND NEW.status='withdrawn' AND EXISTS(
    SELECT 1 FROM private.cm141_replacement_context x WHERE x.tx=pg_current_xact_id()
      AND x.tournament_id=NEW.tournament_id AND x.outgoing_id=NEW.id) THEN RETURN NEW; END IF;

  if new.status='withdrawn' and old.status in ('pending','approved','registered')
     and not old.is_reserve and exists(select from private.p02_registration_config where tournament_id=new.tournament_id) then
    perform private.p02_fill_capacity_reserves(new.tournament_id);
  end if;
  return new;
end $function$;
