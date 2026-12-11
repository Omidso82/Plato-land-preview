-- R01: publish explicitly identified non-backgammon first editions while keeping
-- legacy backgammon Series 1 private; enforce the same schedule and capacity gate
-- for direct table writes and both submit_tournament_registration overloads.
CREATE OR REPLACE FUNCTION private.is_tournament_public(p_tournament_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
 SELECT EXISTS (
 SELECT 1 FROM public.tournaments t
 WHERE t.id=p_tournament_id
 AND t.status IN ('published','ongoing','completed','cancelled')
 AND (
 regexp_replace(translate(lower(btrim(coalesce(t.series_name,''))), 'يىك‌','ییک '), '\\s+', ' ', 'g') NOT IN ('سری اول','series 1','series one')
 OR (t.status IN ('published','ongoing','completed','cancelled') AND coalesce(btrim(t.game_type),'') <> '' AND regexp_replace(translate(lower(btrim(t.game_type)), 'يىك‌','ییک '), '[[:space:]_-]+','','g') !~ '(تخته.*نرد|backgammon)')
 )
 );
$function$;

CREATE OR REPLACE FUNCTION private.assign_registration_reserve()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
 v_tournament public.tournaments%ROWTYPE;
 v_slots_used bigint;
 v_new_slots bigint;
 v_reserve_enabled boolean;
 v_close_days integer;
BEGIN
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

CREATE OR REPLACE FUNCTION public.submit_tournament_registration(p_tournament_id uuid, p_evidence_path text, p_extracted_data jsonb, p_display_name text, p_plato_id text, p_rules_text text, p_registration_type text DEFAULT 'individual'::text, p_team_name text DEFAULT NULL::text, p_members jsonb DEFAULT '[]'::jsonb)
 RETURNS uuid
 LANGUAGE plpgsql SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_tournament public.tournaments%rowtype;
  v_registration_id uuid;
  v_accepted_at timestamptz := now();
  v_is_reserve boolean := false;
  v_reserve_position bigint;
  v_slots_used bigint;
  v_member jsonb;
  v_seen text[] := array[]::text[];
  v_capacity_unit text;
  v_reserve_enabled boolean;
  v_expected_team_size integer;
  v_require_screenshot boolean;
begin
  if v_user_id is null then
    raise exception 'برای ثبت‌نام ابتدا وارد حساب کاربری شو.' using errcode='42501';
  end if;

  if length(btrim(coalesce(p_display_name,''))) not between 1 and 80 then
    raise exception 'نام بازیکن را کامل وارد کن.' using errcode='22023';
  end if;
  if length(btrim(coalesce(p_plato_id,''))) not between 1 and 80
     or btrim(p_plato_id) !~ '^[A-Za-z0-9_-]+$' then
    raise exception 'Plato ID فقط باید با حروف انگلیسی، عدد، خط تیره یا زیرخط وارد شود.' using errcode='22023';
  end if;
  if p_registration_type not in ('individual','team') then
    raise exception 'نوع ثبت‌نام معتبر نیست.' using errcode='22023';
  end if;
  if jsonb_typeof(p_extracted_data) <> 'object'
     or jsonb_typeof(coalesce(p_members,'[]'::jsonb)) <> 'array' then
    raise exception 'اطلاعات ثبت‌نام معتبر نیست.' using errcode='22023';
  end if;

  -- Serialize registrations per tournament without requiring UPDATE privileges on the tournament row.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_tournament_id::text, 0));

  select * into v_tournament
  from public.tournaments
  where id=p_tournament_id;

  if not found or v_tournament.status <> 'published' or not v_tournament.registration_open
     or (v_tournament.registration_starts_at is not null and v_tournament.registration_starts_at > now())
     or (v_tournament.registration_ends_at is not null and v_tournament.registration_ends_at <= now()) then
    raise exception 'ثبت‌نام این مسابقه در حال حاضر باز نیست.' using errcode='22023';
  end if;

  if p_rules_text is distinct from coalesce(v_tournament.rules,'') then
    raise exception 'برای ثبت‌نام باید آخرین نسخهٔ قوانین مسابقه را بپذیری.' using errcode='22023';
  end if;

  v_require_screenshot := coalesce((v_tournament.platform_settings->>'require_profile_screenshot')::boolean, true);
  if v_require_screenshot and p_evidence_path is null then
    raise exception 'بارگذاری تصویر کامل پروفایل Plato برای این مسابقه الزامی است.' using errcode='22023';
  end if;
  if p_evidence_path is not null then
    if p_evidence_path !~ ('^' || v_user_id::text || '/' || p_tournament_id::text || '/[^/]+$') then
      raise exception 'مسیر تصویر ارسالی معتبر نیست.' using errcode='22023';
    end if;
    if not exists (
      select 1 from storage.objects o
      where o.bucket_id='registration-evidence' and o.name=p_evidence_path
    ) then
      raise exception 'فایل تصویر در فضای خصوصی پیدا نشد.' using errcode='22023';
    end if;
  end if;

  if exists (
    select 1 from public.registrations
    where tournament_id=p_tournament_id and player_id=v_user_id
  ) then
    raise exception 'این حساب قبلاً در این مسابقه ثبت‌نام کرده است.' using errcode='23505';
  end if;

  if not exists (
    select 1 from public.profiles p
    where p.id=v_user_id and lower(btrim(p.plato_id))=lower(btrim(p_plato_id))
  ) then
    raise exception 'Plato ID واردشده باید با Plato ID پروفایل حساب کاربری یکسان باشد.' using errcode='22023';
  end if;

  v_capacity_unit := coalesce(
    v_tournament.platform_settings->>'capacity_unit',
    case when coalesce(v_tournament.platform_settings->>'participation','individual')='team' then 'teams' else 'players' end
  );
  v_reserve_enabled := coalesce((v_tournament.platform_settings->>'reserve_enabled')::boolean,false);
  v_expected_team_size := nullif(v_tournament.platform_settings->>'teamSize','')::integer;

  if p_registration_type='team' then
    if coalesce(v_tournament.platform_settings->>'participation','individual') not in ('team','both') then
      raise exception 'این مسابقه ثبت‌نام تیمی نمی‌پذیرد.' using errcode='22023';
    end if;
    if length(btrim(coalesce(p_team_name,''))) not between 1 and 100 then
      raise exception 'نام تیم الزامی است.' using errcode='22023';
    end if;
    if v_capacity_unit <> 'teams' then
      raise exception 'واحد ظرفیت مسابقهٔ تیمی باید تیم باشد.' using errcode='22023';
    end if;
    if jsonb_array_length(coalesce(p_members,'[]'::jsonb)) < 2
       or (v_expected_team_size is not null and jsonb_array_length(p_members) <> v_expected_team_size) then
      raise exception 'تعداد اعضای تیم با تنظیمات مسابقه مطابقت ندارد.' using errcode='22023';
    end if;
  else
    if coalesce(v_tournament.platform_settings->>'participation','individual')='team' then
      raise exception 'این مسابقه فقط ثبت‌نام تیمی می‌پذیرد.' using errcode='22023';
    end if;
    if v_capacity_unit <> 'players' then
      raise exception 'واحد ظرفیت مسابقهٔ انفرادی باید بازیکن باشد.' using errcode='22023';
    end if;
    if jsonb_array_length(coalesce(p_members,'[]'::jsonb)) > 0 then
      raise exception 'ثبت‌نام انفرادی نباید اعضای تیم داشته باشد.' using errcode='22023';
    end if;
  end if;

  if p_registration_type='team' then
    if not exists (
      select 1 from jsonb_array_elements(p_members) m
      where lower(btrim(m->>'platoId'))=lower(btrim(p_plato_id))
        and btrim(m->>'displayName')=btrim(p_display_name)
    ) then
      raise exception 'فهرست تیم باید شامل سرگروه ثبت‌کننده باشد.' using errcode='22023';
    end if;

    for v_member in select value from jsonb_array_elements(p_members) loop
      if length(btrim(coalesce(v_member->>'displayName',''))) not between 1 and 80 then
        raise exception 'نام تمام اعضای تیم الزامی است.' using errcode='22023';
      end if;
      if length(btrim(coalesce(v_member->>'platoId',''))) not between 1 and 80
         or btrim(v_member->>'platoId') !~ '^[A-Za-z0-9_-]+$' then
        raise exception 'Plato ID تمام اعضای تیم باید فقط با حروف انگلیسی، عدد، خط تیره یا زیرخط وارد شود.' using errcode='22023';
      end if;
      if lower(btrim(v_member->>'platoId')) = any(v_seen) then
        raise exception 'در فهرست اعضای تیم Plato ID تکراری وجود دارد.' using errcode='23505';
      end if;
      v_seen := array_append(v_seen,lower(btrim(v_member->>'platoId')));
    end loop;
  else
    v_seen := array[lower(btrim(p_plato_id))];
  end if;

  if exists (
    select 1 from public.player_bans b
    where b.normalized_plato_id = any(v_seen)
      and b.active is true
      and (b.starts_at is null or b.starts_at <= now())
      and (b.ends_at is null or b.ends_at >= now())
      and (b.tournament_id is null or b.tournament_id=p_tournament_id)
  ) then
    raise exception 'یک یا چند عضو تیم در این مسابقه محروم هستند.' using errcode='42501';
  end if;

  -- Any Plato ID already used in this tournament is permanently blocked from a second entry,
  -- whether it was previously the captain/individual player or a teammate.
  if exists (
    select 1
    from public.registration_members rm
    where rm.tournament_id=p_tournament_id
      and lower(btrim(rm.plato_id))=any(v_seen)
  ) or exists (
    select 1
    from public.registrations r
    where r.tournament_id=p_tournament_id
      and lower(btrim(coalesce(r.plato_id,'')))=any(v_seen)
  ) then
    raise exception 'یک یا چند Plato ID قبلاً در این مسابقه ثبت‌نام کرده‌اند؛ ثبت‌نام دوباره مجاز نیست.' using errcode='23505';
  end if;

  select coalesce(sum(r.slot_count),0) into v_slots_used
  from public.registrations r
  where r.tournament_id=p_tournament_id
    and r.status in ('pending','approved','registered')
    and not r.is_reserve;

  if v_tournament.capacity is not null and v_slots_used >= v_tournament.capacity then
    if not v_reserve_enabled then
      raise exception 'ظرفیت مسابقه تکمیل شده است.' using errcode='22023';
    end if;
    if v_tournament.starts_at is not null and now() >= (
      v_tournament.starts_at::date - make_interval(days => greatest(
        0, coalesce(nullif(v_tournament.platform_settings->>'reserve_close_days_before','')::integer, 1)
      ))
    ) then
      raise exception 'مهلت ثبت‌نام در صف ذخیره به پایان رسیده است.' using errcode='22023';
    end if;
    v_is_reserve := true;
    select coalesce(max(reserve_position),0)+1 into v_reserve_position
    from public.registrations
    where tournament_id=p_tournament_id and is_reserve and status='pending';
  end if;

  insert into public.registrations(
    tournament_id,player_id,status,rules_accepted_at,evidence_path,registration_type,
    is_reserve,display_name,plato_id,team_name,reserve_position,slot_count
  ) values (
    p_tournament_id,v_user_id,'pending',v_accepted_at,p_evidence_path,p_registration_type,
    v_is_reserve,btrim(p_display_name),btrim(p_plato_id),
    case when p_registration_type='team' then btrim(p_team_name) else null end,
    v_reserve_position,1
  ) returning id into v_registration_id;

  if p_registration_type='team' then
    insert into public.registration_members(registration_id,tournament_id,display_name,plato_id,is_captain)
    select v_registration_id,p_tournament_id,btrim(m->>'displayName'),btrim(m->>'platoId'),
      lower(btrim(m->>'platoId'))=lower(btrim(p_plato_id))
    from jsonb_array_elements(p_members) m;
  else
    insert into public.registration_members(registration_id,tournament_id,display_name,plato_id,is_captain)
    values(v_registration_id,p_tournament_id,btrim(p_display_name),btrim(p_plato_id),true);
  end if;

  if p_evidence_path is not null then
    insert into public.registration_evidence(
      registration_id,submitted_by,storage_path,rules_accepted_at,extracted_data,extraction_status
    ) values(
      v_registration_id,v_user_id,p_evidence_path,v_accepted_at,p_extracted_data,'pending_review'
    );
  end if;

  return v_registration_id;
end;
$function$;


-- Retire the legacy overload: it lacks verified player identity and rule input.
-- Direct authenticated INSERTs must obey the same identity and duplicate-ID guarantees as the RPC.
CREATE OR REPLACE FUNCTION private.plato_land_registration_plato_id_available(p_tournament_id uuid,p_plato_id text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
 SELECT EXISTS(
   SELECT 1 FROM public.profiles p
   WHERE p.id=auth.uid() AND lower(btrim(p.plato_id))=lower(btrim(p_plato_id))
 )
 AND NOT EXISTS(
   SELECT 1 FROM public.registrations r
   WHERE r.tournament_id=p_tournament_id
     AND lower(btrim(coalesce(r.plato_id,'')))=lower(btrim(p_plato_id))
 )
 AND NOT EXISTS(
   SELECT 1 FROM public.registration_members rm
   WHERE rm.tournament_id=p_tournament_id
     AND lower(btrim(rm.plato_id))=lower(btrim(p_plato_id))
 );
$function$;
REVOKE ALL ON FUNCTION private.plato_land_registration_plato_id_available(uuid,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION private.plato_land_registration_plato_id_available(uuid,text) TO authenticated;
DROP POLICY IF EXISTS registrations_insert ON public.registrations;
CREATE POLICY registrations_insert ON public.registrations FOR INSERT TO authenticated
 WITH CHECK(player_id=auth.uid() AND rules_accepted_at IS NOT NULL
 AND private.plato_land_registration_plato_id_available(tournament_id,plato_id)
 AND (evidence_path IS NULL OR ((storage.foldername(evidence_path))[1]=auth.uid()::text AND EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='registration-evidence' AND o.name=registrations.evidence_path)))
 AND EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=auth.uid() AND NOT private.is_banned(p.plato_id,registrations.tournament_id))
 AND EXISTS(SELECT 1 FROM public.tournaments t WHERE t.id=registrations.tournament_id AND t.status='published' AND t.registration_open
  AND (t.registration_starts_at IS NULL OR t.registration_starts_at<=now())
  AND (t.registration_ends_at IS NULL OR t.registration_ends_at>now())
  AND ((registrations.evidence_path IS NOT NULL) OR COALESCE((t.platform_settings->>'require_profile_screenshot')::boolean,true)=false)));

REVOKE ALL ON FUNCTION public.submit_tournament_registration(uuid,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
