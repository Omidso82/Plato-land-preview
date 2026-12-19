-- CM27 candidate: extend the SAME central case ledger, never a second ledger.
-- Apply after P02 (and before release); keep external admission/publication closed.
begin;
alter table public.plato_land_suspension_records
  alter column source_series_id drop not null,
  add column external_source_series_id uuid references private.p02_external_series(id) on delete restrict,
  add constraint p08_suspension_one_source check (num_nonnulls(source_series_id,external_source_series_id)=1),
  add constraint p08_suspension_external_numbered check (external_source_series_id is null or
    (target_league_code is not null and target_league_code <> 'official_backgammon' and target_numbers is not null));

-- Only explicitly linked, officially started sources. Both lifecycle records
-- must agree; neither a draft nor a merely published event is a source.
create function private.p02_external_suspension_sources()
returns table(id uuid,league_code text,series_number integer,series_name text,game_label text,tournament_id uuid)
language sql stable set search_path='' as $sources$
  select s.id,s.league_code,s.series_number,s.series_name,m.game_label,t.id
  from private.p02_external_series s
  join private.p02_league_game m using(league_code)
  join (
    select external_series_id,tournament_id from private.p02_registration_config where external_series_id is not null
    union all
    select external_series_id,tournament_id from private.p02_legacy_tournament_link where external_series_id is not null
  ) l on l.external_series_id=s.id
  join public.tournaments t on t.id=l.tournament_id
  where s.lifecycle_status in ('started','completed','archived')
    and t.status in ('ongoing','completed') and not t.registration_open
    and not exists(select from public.plato_land_league_series old where old.id=s.id)
    and private.p02_game_matches(t.game_type,m)
$sources$;

-- Authoritative accepted roster, including non-captain team members.
-- A captain already represented by a member row is not listed twice.
create function private.p02_external_suspension_players(p_source uuid)
returns table(id uuid,plato_id text,source_table text)
language sql stable set search_path='' as $players$
  select m.id,btrim(m.plato_id),'public.registration_members'::text
  from private.p02_external_suspension_sources() s
  join public.registrations r on r.tournament_id=s.tournament_id
  join public.registration_members m on m.registration_id=r.id and m.tournament_id=r.tournament_id
  where s.id=p_source and r.status in ('approved','registered') and not r.is_reserve
    and nullif(btrim(m.plato_id),'') is not null
  union all
  select r.id,btrim(r.plato_id),'public.registrations'::text
  from private.p02_external_suspension_sources() s join public.registrations r on r.tournament_id=s.tournament_id
  where s.id=p_source and r.status in ('approved','registered') and not r.is_reserve
    and nullif(btrim(r.plato_id),'') is not null
    and not exists(select from public.registration_members m where m.registration_id=r.id
      and m.tournament_id=r.tournament_id and btrim(m.plato_id) collate pg_catalog."C" = btrim(r.plato_id) collate pg_catalog."C")
$players$;

-- Internal to the existing owner RPC. No additional public endpoint or grant.
create function private.p02_external_suspension_admin(p_operation text,p_source uuid,p_registration uuid,
 p_reason text,p_confirmed boolean,p_expected uuid[],p_operation_id uuid)
returns jsonb language plpgsql set search_path='' as $external$
declare
 actor uuid:=auth.uid();
 src record;
 player record;
 prior public.plato_land_suspension_records%rowtype;
 nums integer[];
 tokens uuid[];
 details jsonb;
begin
 if actor is null or not exists(select from public.user_roles where user_id=actor and role='owner') then
   raise exception 'owner_required' using errcode='42501';
 end if;
 if p_operation not in ('players','preview','create') or p_operation is null then raise exception 'invalid_operation'; end if;
 if p_operation='create' then
   if p_confirmed is distinct from true or p_operation_id is null or nullif(btrim(p_reason),'') is null then
     raise exception 'confirmation_reason_and_request_id_required';
   end if;
   perform pg_advisory_xact_lock(hashtextextended('plato_land_suspension:'||p_operation_id::text,0));
   select * into prior from public.plato_land_suspension_records where request_id=p_operation_id;
   if found then
     if prior.created_by is distinct from actor or prior.external_source_series_id is distinct from p_source
       or prior.source_registration_key is distinct from p_registration::text or prior.reason is distinct from btrim(p_reason)
       or p_expected is distinct from array(select private.plato_land_target_token(prior.target_league_code,n)
           from unnest(prior.target_numbers) with ordinality u(n,pos) order by pos) then
       raise exception 'request_id_conflict';
     end if;
     return jsonb_build_object('id',prior.id,'status',prior.record_status);
   end if;
   perform 1 from private.p02_external_series where id=p_source for share;
 end if;
 select * into strict src from private.p02_external_suspension_sources() where id=p_source;
 if p_operation='players' then
   return coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'plato_id',p.plato_id) order by p.plato_id,p.id)
     from private.p02_external_suspension_players(p_source) p),'[]'::jsonb);
 end if;
 if p_operation='create' then
   perform 1 from public.tournaments where id=src.tournament_id for share;
   perform 1 from public.registrations where tournament_id=src.tournament_id for share;
   perform 1 from public.registration_members where tournament_id=src.tournament_id for share;
   select * into strict src from private.p02_external_suspension_sources() where id=p_source;
 end if;
 select * into strict player from private.p02_external_suspension_players(p_source) where id=p_registration;
 nums:=private.p02_suspension_target_numbers(src.league_code,src.series_number);
 if nums is null then raise exception 'source_mapping_unavailable'; end if;
 select array_agg(private.plato_land_target_token(src.league_code,u.n) order by u.pos),
   jsonb_agg(jsonb_build_object('id',private.plato_land_target_token(src.league_code,u.n),'number',u.n,
       'name',coalesce(s.series_name,'هنوز تعریف نشده')) order by u.pos)
 into tokens,details from unnest(nums) with ordinality u(n,pos)
 left join private.p02_external_series s on s.league_code=src.league_code and s.series_number=u.n and s.lifecycle_status<>'cancelled';
 if p_operation='preview' then return jsonb_build_object('status','ready','plato_id',player.plato_id,'targets',details); end if;
 if p_expected is distinct from tokens then return jsonb_build_object('status','targets_changed','targets',details); end if;
 perform pg_advisory_xact_lock(hashtextextended('plato_land_eligibility:'||btrim(player.plato_id),0));
 insert into public.plato_land_suspension_records
   (plato_id,external_source_series_id,source_registration_table,source_registration_key,violation_type,
    reason,record_status,created_by,request_id,target_numbers,target_league_code)
 values(player.plato_id,p_source,player.source_table,p_registration::text,'unauthorized_withdrawal_after_official_start',
    btrim(p_reason),'active',actor,p_operation_id,nums,src.league_code) returning * into prior;
 return jsonb_build_object('id',prior.id,'status','active','targets',details);
end;
$external$;

-- Same numbered case semantics; exact legacy ID normalization retained.
-- No service grant: intended to be consumed by the registration guard once
-- its lock/identity/role integration is validated. Unknown destinations deny.
create function private.p02_external_suspension_status(p_destination uuid,p_plato_id text)
returns text language sql stable set search_path='' as $status$
 select case when nullif(btrim(p_plato_id),'') is null then 'invalid_plato_id'
  when not exists(select from private.p02_external_series s where s.id=p_destination and s.lifecycle_status in ('planned','started'))
    or exists(select from public.plato_land_league_series old where old.id=p_destination) then 'destination_unavailable'
  when exists(select from private.p02_external_series s join public.plato_land_suspension_records r
     on r.target_league_code=s.league_code and s.series_number=any(r.target_numbers)
     where s.id=p_destination and r.record_status='active'
       and r.plato_id_normalized collate pg_catalog."C"=btrim(p_plato_id) collate pg_catalog."C") then 'suspended'
  else 'eligible' end
$status$;
revoke all on function private.p02_external_suspension_sources(),private.p02_external_suspension_players(uuid),
 private.p02_external_suspension_admin(text,uuid,uuid,text,boolean,uuid[],uuid),private.p02_external_suspension_status(uuid,text)
 from public,anon,authenticated,service_role;

create view private.p02_suspension_series_names with (security_invoker=true) as
 select id,league_code,series_number,series_name,lifecycle_status from public.plato_land_league_series
 union all
 select s.id,s.league_code,s.series_number,m.game_label||' — '||s.series_name,s.lifecycle_status
 from private.p02_external_series s join private.p02_league_game m using(league_code);
revoke all on private.p02_suspension_series_names from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.plato_land_suspension_admin(operation text, source_id uuid DEFAULT NULL::uuid, registration_id uuid DEFAULT NULL::uuid, case_id uuid DEFAULT NULL::uuid, decision_reason text DEFAULT NULL::text, confirmed boolean DEFAULT false, expected_targets uuid[] DEFAULT NULL::uuid[], operation_id uuid DEFAULT NULL::uuid, case_offset integer DEFAULT 0, series_number_filter integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  actor uuid := auth.uid();
  source_series public.plato_land_league_series%ROWTYPE;
  existing_case public.plato_land_suspension_records%ROWTYPE;
  player_id text;
  registration_table regclass;
  targets uuid[];
  target_numbers integer[];
  target_details jsonb;
  response jsonb;
BEGIN
  IF actor IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.user_roles u WHERE u.user_id = actor AND u.role = 'owner'
  ) THEN
    RAISE EXCEPTION 'owner_required' USING ERRCODE = '42501';
  END IF;

  -- External sources have the same owner API; legacy lifecycle operations remain unchanged.
  IF operation IN ('players','preview','create') AND EXISTS
    (SELECT FROM private.p02_external_series WHERE id=source_id) THEN
    IF EXISTS (SELECT FROM public.plato_land_league_series WHERE id=source_id) THEN
      RAISE EXCEPTION 'ambiguous_series_identity';
    END IF;
    RETURN private.p02_external_suspension_admin(operation,source_id,registration_id,decision_reason,confirmed,expected_targets,operation_id);
  END IF;

  IF operation = 'series_status' THEN
    SELECT jsonb_build_object('id',s.id,'status',s.lifecycle_status) INTO response
    FROM public.plato_land_league_series s
    WHERE s.series_number = series_number_filter AND s.series_number >= 3;
    RETURN coalesce(response, jsonb_build_object('status','unavailable'));
  END IF;

  IF operation IN ('start_series', 'finish_series') THEN
    LOCK TABLE public.plato_land_league_series, public.plato_land_league_series_events IN SHARE ROW EXCLUSIVE MODE;
    SELECT * INTO source_series
    FROM public.plato_land_league_series s
    WHERE s.id = source_id AND s.series_number >= 3
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'series_not_found';
    END IF;

    IF operation = 'start_series' AND source_series.lifecycle_status = 'planned' THEN
      UPDATE public.plato_land_league_series
      SET lifecycle_status = 'started', registration_status = 'closed'
      WHERE id = source_id;

      INSERT INTO public.plato_land_league_series_events (series_id, event_type, actor_id)
      VALUES (source_id, 'official_start', actor);
      RETURN jsonb_build_object('status', 'started');
    END IF;

    IF operation = 'finish_series' AND source_series.lifecycle_status = 'started' THEN
      UPDATE public.plato_land_league_series
      SET lifecycle_status = 'completed', registration_status = 'closed'
      WHERE id = source_id;
      RETURN jsonb_build_object('status', 'completed');
    END IF;

    RETURN jsonb_build_object('status', source_series.lifecycle_status);
  END IF;

  IF operation = 'sources' THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'number', s.series_number,
                     'name', s.series_name,
                     'roster_available', private.plato_land_suspension_registration_source(s) IS NOT NULL)
                     ORDER BY s.series_number), '[]'::jsonb)
    INTO response
    FROM public.plato_land_league_series s
    WHERE s.league_code = 'official_backgammon'
      AND s.series_number >= 3
      AND s.lifecycle_status <> 'cancelled'
      AND NOT EXISTS (
        SELECT 1 FROM public.plato_land_league_series_events e
        WHERE e.series_id = s.id AND e.event_type = 'official_cancellation'
      );
    RETURN response || coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'number',s.series_number,
       'name',s.game_label||' — '||s.series_name,'roster_available',true) ORDER BY s.game_label,s.series_number)
       FROM private.p02_external_suspension_sources() s),'[]'::jsonb);
  END IF;

  IF operation = 'cases' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(r)
      || jsonb_build_object(
        'current_target_ids', CASE WHEN r.record_status = 'active' AND r.external_source_series_id IS NOT NULL
          THEN ARRAY(SELECT s.id FROM private.p02_external_series s WHERE s.league_code=r.target_league_code
            AND s.series_number=any(r.target_numbers) AND s.lifecycle_status<>'cancelled' ORDER BY s.series_number)
          WHEN r.record_status = 'active' THEN private.plato_land_suspension_targets(r.source_series_id) ELSE '{}'::uuid[] END,
        'current_target_names', CASE WHEN r.target_numbers IS NOT NULL THEN
          CASE WHEN r.record_status='active' THEN ARRAY(SELECT coalesce(s.series_name,'سری '||t.n::text||' — هنوز تعریف نشده') FROM unnest(r.target_numbers) WITH ORDINALITY t(n,pos) LEFT JOIN private.p02_suspension_series_names s ON s.league_code=r.target_league_code AND s.series_number=t.n ORDER BY t.pos) ELSE '{}'::text[] END
          ELSE ARRAY(SELECT s.series_name FROM unnest(CASE WHEN r.record_status = 'active' THEN private.plato_land_suspension_targets(r.source_series_id) ELSE '{}'::uuid[] END) WITH ORDINALITY t(id,pos) JOIN public.plato_land_league_series s ON s.id=t.id ORDER BY t.pos) END,
        'issued_target_names', CASE WHEN r.target_numbers IS NOT NULL THEN ARRAY(
          SELECT coalesce(s.series_name, 'سری '||t.n::text||' — هنوز تعریف نشده') FROM unnest(r.target_numbers) WITH ORDINALITY t(n,pos)
          LEFT JOIN private.p02_suspension_series_names s ON s.league_code=r.target_league_code AND s.series_number=t.n ORDER BY t.pos
        ) ELSE ARRAY(SELECT s.series_name FROM public.plato_land_suspension_target_assignments a JOIN public.plato_land_league_series s ON s.id=a.target_series_id WHERE a.suspension_record_id=r.id ORDER BY a.target_position) END,
        'source_name', (SELECT s.series_name FROM private.p02_suspension_series_names s WHERE s.id=coalesce(r.source_series_id,r.external_source_series_id)
          AND (r.external_source_series_id IS NULL AND s.league_code='official_backgammon'
            OR r.external_source_series_id IS NOT NULL AND s.league_code=r.target_league_code)),
        'issued_target_ids', ARRAY(
          SELECT t.target_series_id FROM public.plato_land_suspension_target_assignments t
          WHERE t.suspension_record_id = r.id ORDER BY t.target_position
        ),
        'events', coalesce((
          SELECT jsonb_agg(to_jsonb(e) ORDER BY e.occurred_at, e.id)
          FROM public.plato_land_suspension_events e WHERE e.suspension_record_id = r.id
        ), '[]'::jsonb)
      ) ORDER BY r.created_at DESC, r.id DESC), '[]'::jsonb)
    INTO response
    FROM (SELECT * FROM public.plato_land_suspension_records
          ORDER BY created_at DESC, id DESC LIMIT 50 OFFSET greatest(case_offset, 0)) r;
    RETURN response;
  END IF;

  IF operation = 'lift' THEN
    IF nullif(btrim(decision_reason), '') IS NULL THEN
      RAISE EXCEPTION 'lift_reason_required';
    END IF;
    UPDATE public.plato_land_suspension_records SET record_status = 'lifted'
    WHERE id = case_id AND record_status = 'active';
    IF NOT FOUND THEN
      RAISE EXCEPTION 'active_case_not_found';
    END IF;
    INSERT INTO public.plato_land_suspension_events
      (suspension_record_id, event_type, reason, actor_id)
    VALUES (case_id, 'lifted', btrim(decision_reason), actor);
    RETURN jsonb_build_object('id', case_id, 'status', 'lifted');
  END IF;

  IF operation IS NULL OR operation NOT IN ('players', 'preview', 'create') THEN
    RAISE EXCEPTION 'invalid_operation';
  END IF;

  IF operation = 'create' THEN
    IF confirmed IS DISTINCT FROM true OR operation_id IS NULL
      OR nullif(btrim(decision_reason), '') IS NULL THEN
      RAISE EXCEPTION 'confirmation_reason_and_request_id_required';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('plato_land_suspension:' || operation_id::text, 0));
    SELECT * INTO existing_case FROM public.plato_land_suspension_records r
    WHERE r.request_id = operation_id;
    IF FOUND THEN
      IF existing_case.created_by IS DISTINCT FROM actor
        OR existing_case.source_series_id IS DISTINCT FROM source_id
        OR existing_case.source_registration_key IS DISTINCT FROM registration_id::text
        OR existing_case.reason IS DISTINCT FROM btrim(decision_reason)
        OR expected_targets IS DISTINCT FROM (CASE WHEN existing_case.target_numbers IS NOT NULL THEN ARRAY(
          SELECT private.plato_land_target_token(existing_case.target_league_code,t.n) FROM unnest(existing_case.target_numbers) WITH ORDINALITY t(n,pos) ORDER BY t.pos
        ) ELSE ARRAY(
          SELECT t.target_series_id FROM public.plato_land_suspension_target_assignments t
          WHERE t.suspension_record_id = existing_case.id ORDER BY t.target_position
        ) END) THEN
        RAISE EXCEPTION 'request_id_conflict';
      END IF;
      RETURN jsonb_build_object('id', existing_case.id, 'status', existing_case.record_status);
    END IF;
    LOCK TABLE public.plato_land_league_series, public.plato_land_league_series_events IN SHARE MODE;
  END IF;

  SELECT * INTO source_series FROM public.plato_land_league_series s
  WHERE s.id = source_id AND s.league_code = 'official_backgammon'
    AND s.series_number >= 3 AND s.lifecycle_status <> 'cancelled'
    AND NOT EXISTS (
      SELECT 1 FROM public.plato_land_league_series_events e
      WHERE e.series_id = s.id AND e.event_type = 'official_cancellation'
    );
  IF NOT FOUND THEN
    RAISE EXCEPTION 'source_mapping_unavailable';
  END IF;

  registration_table := private.plato_land_suspension_registration_source(source_series);
  IF registration_table IS NULL THEN
    RAISE EXCEPTION 'source_mapping_unavailable';
  END IF;

  IF operation = 'players' THEN
    EXECUTE format($query$
      SELECT coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'plato_id', r.plato_id)
                      ORDER BY r.plato_id COLLATE pg_catalog."C", r.id), '[]'::jsonb)
      FROM %s r
      WHERE nullif(btrim(r.plato_id), '') IS NOT NULL
    $query$, registration_table) INTO response;
    RETURN response;
  END IF;

  IF source_series.lifecycle_status NOT IN ('started', 'completed', 'archived') THEN
    RETURN jsonb_build_object('status', 'official_start_unverified');
  END IF;

  EXECUTE format('SELECT r.plato_id FROM %s r WHERE r.id = $1 FOR SHARE', registration_table)
    INTO player_id USING registration_id;
  IF nullif(btrim(player_id), '') IS NULL THEN
    RAISE EXCEPTION 'registration_not_found';
  END IF;

  target_numbers := ARRAY[source_series.series_number+1,source_series.series_number+2];
  SELECT array_agg(private.plato_land_target_token(source_series.league_code,t.n) ORDER BY t.pos),
         jsonb_agg(jsonb_build_object('id',private.plato_land_target_token(source_series.league_code,t.n),'number',t.n,
           'name',coalesce(s.series_name,'هنوز تعریف نشده')) ORDER BY t.pos)
  INTO targets,target_details
  FROM unnest(target_numbers) WITH ORDINALITY t(n,pos)
  LEFT JOIN public.plato_land_league_series s ON s.league_code=source_series.league_code
    AND s.series_number=t.n AND s.lifecycle_status <> 'cancelled'
    AND NOT EXISTS (SELECT 1 FROM public.plato_land_league_series_events e
      WHERE e.series_id=s.id AND e.event_type='official_cancellation');
  IF operation = 'preview' THEN
    RETURN jsonb_build_object('status', 'ready', 'plato_id', player_id, 'targets', target_details);
  END IF;
  IF expected_targets IS DISTINCT FROM targets THEN
    RETURN jsonb_build_object('status', 'targets_changed', 'targets', target_details);
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('plato_land_eligibility:' || btrim(player_id), 0));

  INSERT INTO public.plato_land_suspension_records
    (plato_id, source_series_id, source_registration_table, source_registration_key,
     violation_type, reason, record_status, created_by, request_id, target_numbers, target_league_code)
  VALUES (player_id, source_id, source_series.registration_source_table, registration_id::text,
          'unauthorized_withdrawal_after_official_start', btrim(decision_reason), 'active', actor, operation_id, target_numbers, source_series.league_code)
  RETURNING * INTO existing_case;

  -- Numbered targets are stored on the case, without foreign keys to future series.

  RETURN jsonb_build_object('id', existing_case.id, 'status', 'active', 'targets', target_details);
END;
$function$;

CREATE OR REPLACE FUNCTION public.plato_land_temp_player_suspension_history(p_player_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare history jsonb;
begin
  if auth.uid() is null or not exists(select 1 from public.user_roles u
    where u.user_id=(select auth.uid()) and u.role in ('owner','مالک کل')) then
    raise exception 'owner_required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',r.id,'plato_id',r.plato_id,'reason',r.reason,'created_at',r.created_at,
    'source_name',coalesce(origin.series_name,external_origin.series_name),
    'status',case when r.record_status='lifted' then 'lifted'
      when r.target_numbers IS NOT NULL AND (select count(*) from private.p02_suspension_series_names s where s.league_code=r.target_league_code and s.series_number=any(r.target_numbers) and s.lifecycle_status in ('completed','archived'))=2 then 'completed'
      when r.target_numbers IS NULL and cardinality(effective.ids)=2 and not exists(select 1 from public.plato_land_league_series s
        where s.id=any(effective.ids) and s.lifecycle_status not in ('completed','archived')) then 'completed'
      else r.record_status end,
    'issued_targets',case when r.target_numbers is not null then array(select coalesce(s.series_name,'سری '||t.n::text||' — هنوز تعریف نشده') from unnest(r.target_numbers) with ordinality t(n,pos) left join private.p02_suspension_series_names s on s.league_code=r.target_league_code and s.series_number=t.n order by t.pos) else array(select s.series_name from public.plato_land_suspension_target_assignments a
      join public.plato_land_league_series s on s.id=a.target_series_id
      where a.suspension_record_id=r.id order by a.target_position) end,
    'current_targets',case when r.target_numbers is not null then case when r.record_status='active' then array(select coalesce(s.series_name,'سری '||t.n::text||' — هنوز تعریف نشده') from unnest(r.target_numbers) with ordinality t(n,pos) left join private.p02_suspension_series_names s on s.league_code=r.target_league_code and s.series_number=t.n order by t.pos) else '{}'::text[] end else array(select s.series_name from unnest(effective.ids) with ordinality target(id,position)
      join public.plato_land_league_series s on s.id=target.id order by target.position) end,
    'events',coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'type',e.event_type,
      'reason',e.reason,'occurred_at',e.occurred_at) order by e.occurred_at,e.id)
      from public.plato_land_suspension_events e where e.suspension_record_id=r.id),'[]'::jsonb)
  ) order by r.created_at desc,r.id desc),'[]'::jsonb)
  into history
  from public.plato_land_temp_players p
  join public.plato_land_temp_player_id_history h on h.player_id=p.id
  join public.plato_land_suspension_records r on r.plato_id_normalized=h.plato_id_normalized
  left join public.plato_land_league_series origin on origin.id=r.source_series_id
  left join private.p02_suspension_series_names external_origin on external_origin.id=r.external_source_series_id and external_origin.league_code=r.target_league_code
  cross join lateral(select case when r.record_status='active'
    then private.plato_land_suspension_targets(r.source_series_id) else '{}'::uuid[] end as ids) effective
  where p.id=p_player_id;
  return history;
end;
$function$;
commit;
