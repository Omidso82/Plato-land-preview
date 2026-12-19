-- Owner-only, pre-start reset for the existing locked knockout draw.
-- The draw remains stored only in tournament_knockout_draws; audit rows never contain player identities.
begin;

create table private.tournament_knockout_draw_reset_audit (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  tournament_id uuid not null references public.tournaments(id) on delete restrict,
  reset_by uuid not null references auth.users(id) on delete restrict,
  reset_at timestamptz not null default pg_catalog.clock_timestamp(),
  action text not null check (action = 'RESET_DRAW_AND_REOPEN_REGISTRATION'),
  draw_revision integer not null check (draw_revision > 0),
  draw_locked_at timestamptz not null,
  entrant_count integer not null check (entrant_count >= 2),
  registration_was_open boolean not null,
  registration_starts_at timestamptz,
  registration_ends_at timestamptz
);
create index tournament_knockout_draw_reset_audit_tournament_idx
  on private.tournament_knockout_draw_reset_audit(tournament_id, reset_at desc);
alter table private.tournament_knockout_draw_reset_audit enable row level security;
revoke all on private.tournament_knockout_draw_reset_audit from public, anon, authenticated, service_role;

create or replace function public.tournament_knockout_reset_draw(
  p_tournament_id uuid,
  p_confirmation text
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_tournament public.tournaments%rowtype;
  v_draw public.tournament_knockout_draws%rowtype;
  v_reset_id uuid;
  v_reset_at timestamptz;
  v_entrant_count integer;
begin
  if auth.uid() is null or not exists (
    select 1 from public.user_roles r where r.user_id=auth.uid() and r.role='owner'
  ) then
    raise exception 'فقط مالک می‌تواند قرعه را پاک و ثبت‌نام را باز کند.' using errcode='42501';
  end if;
  if p_confirmation is distinct from 'RESET_DRAW_AND_REOPEN_REGISTRATION' then
    raise exception 'تأیید صریح پاک‌کردن قرعه لازم است.' using errcode='22023';
  end if;

  select * into v_tournament
  from public.tournaments t
  where t.id=p_tournament_id
  for update;
  if not found then raise exception 'مسابقه پیدا نشد.' using errcode='P0002'; end if;
  if not (
    lower(pg_catalog.btrim(coalesce(v_tournament.game_type,''))) like '%منچ%'
    or lower(coalesce(v_tournament.game_type,'')) ~ '(mench|ludo)'
  ) then
    raise exception 'بازنشانی این مسیر فقط برای قرعهٔ منچ مجاز است.' using errcode='22023';
  end if;
  if v_tournament.status <> 'published'
     or v_tournament.starts_at is null
     or v_tournament.starts_at <= pg_catalog.clock_timestamp() then
    raise exception 'پس از شروع رسمی یا بدون زمان شروع آینده، پاک‌کردن قرعه مجاز نیست.' using errcode='22023';
  end if;

  select * into v_draw
  from public.tournament_knockout_draws d
  where d.tournament_id=p_tournament_id
  for update;
  if not found then raise exception 'قرعهٔ قفل‌شده‌ای برای پاک‌کردن وجود ندارد.' using errcode='P0002'; end if;

  if exists (
    select 1 from public.tournament_results r where r.tournament_id=p_tournament_id
  ) or exists (
    select 1 from public.tournament_knockout_result_history h where h.tournament_id=p_tournament_id
  ) or exists (
    select 1
    from pg_catalog.jsonb_array_elements(coalesce(v_draw.draw->'matches','[]'::jsonb)) as item(value)
    where item.value->'score_one' is distinct from 'null'::jsonb
       or item.value->'score_two' is distinct from 'null'::jsonb
       or item.value->>'winner_registration_id' is not null
  ) then
    raise exception 'قرعه‌ای که نتیجه یا سابقهٔ نتیجه دارد قابل پاک‌کردن نیست.' using errcode='22023';
  end if;

  v_entrant_count := coalesce((v_draw.draw->>'entrant_count')::integer,0);
  if v_entrant_count < 2 then
    raise exception 'اطلاعات قرعه معتبر نیست؛ بازنشانی انجام نشد.' using errcode='22023';
  end if;

  insert into private.tournament_knockout_draw_reset_audit(
    tournament_id,reset_by,action,draw_revision,draw_locked_at,entrant_count,
    registration_was_open,registration_starts_at,registration_ends_at
  ) values (
    p_tournament_id,auth.uid(),'RESET_DRAW_AND_REOPEN_REGISTRATION',
    v_draw.revision,v_draw.locked_at,v_entrant_count,
    v_tournament.registration_open,v_tournament.registration_starts_at,v_tournament.registration_ends_at
  ) returning id,reset_at into v_reset_id,v_reset_at;

  delete from public.tournament_knockout_draws d where d.tournament_id=p_tournament_id;
  update public.tournaments
  set registration_open=true,registration_starts_at=null,registration_ends_at=null,updated_at=pg_catalog.clock_timestamp()
  where id=p_tournament_id;

  return jsonb_build_object(
    'reset_id',v_reset_id,'reset_at',v_reset_at,'entrant_count',v_entrant_count,
    'registration_open',true,'draw_removed',true
  );
end;
$function$;
revoke all on function public.tournament_knockout_reset_draw(uuid,text) from public, anon, authenticated, service_role;
grant execute on function public.tournament_knockout_reset_draw(uuid,text) to authenticated;

create or replace function public.tournament_knockout_admin_snapshot(p_tournament_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_eligible integer;
  v_draw public.tournament_knockout_draws%rowtype;
  v_tournament public.tournaments%rowtype;
  v_can_reset boolean := false;
  v_is_owner boolean := false;
begin
  perform private.assert_tournament_knockout_manager(p_tournament_id);
  select count(*)::integer into v_eligible from public.registrations r
  where r.tournament_id=p_tournament_id and r.status in ('approved','registered')
    and coalesce(r.is_reserve,false)=false and r.registration_type='individual'
    and nullif(pg_catalog.btrim(r.plato_id),'') is not null;
  select * into v_tournament from public.tournaments t where t.id=p_tournament_id;
  if not found then
    return jsonb_build_object('eligible_count',v_eligible,'locked',false,'draw',null,'can_reset_draw',false,'reset_history','[]'::jsonb);
  end if;
  select * into v_draw from public.tournament_knockout_draws d where d.tournament_id=p_tournament_id;
  v_is_owner := exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role='owner');

  if found and v_is_owner
     and v_tournament.status='published'
     and v_tournament.starts_at is not null
     and v_tournament.starts_at > pg_catalog.clock_timestamp()
     and not exists(select 1 from public.tournament_results r where r.tournament_id=p_tournament_id)
     and not exists(select 1 from public.tournament_knockout_result_history h where h.tournament_id=p_tournament_id)
     and not exists(
       select 1 from pg_catalog.jsonb_array_elements(coalesce(v_draw.draw->'matches','[]'::jsonb)) as item(value)
       where item.value->'score_one' is distinct from 'null'::jsonb
          or item.value->'score_two' is distinct from 'null'::jsonb
          or item.value->>'winner_registration_id' is not null
     ) then
    v_can_reset := true;
  end if;

  return jsonb_build_object(
    'eligible_count',v_eligible,
    'locked',v_draw.tournament_id is not null,
    'revision',v_draw.revision,
    'locked_at',v_draw.locked_at,
    'draw',v_draw.draw,
    'can_reset_draw',v_can_reset,
    'result_history',(
      select coalesce(jsonb_agg(jsonb_build_object(
        'match_key',h.match_key,'previous_result',h.previous_result,'new_result',h.new_result,
        'reason',h.reason,'created_at',h.created_at
      ) order by h.created_at desc),'[]'::jsonb)
      from public.tournament_knockout_result_history h where h.tournament_id=p_tournament_id
    ),
    'reset_history',case when v_is_owner then (
      select coalesce(jsonb_agg(jsonb_build_object(
        'reset_at',a.reset_at,'draw_revision',a.draw_revision,'draw_locked_at',a.draw_locked_at,
        'entrant_count',a.entrant_count,'registration_was_open',a.registration_was_open,
        'registration_starts_at',a.registration_starts_at,'registration_ends_at',a.registration_ends_at
      ) order by a.reset_at desc),'[]'::jsonb)
      from private.tournament_knockout_draw_reset_audit a where a.tournament_id=p_tournament_id
    ) else '[]'::jsonb end
  );
end;
$function$;
revoke all on function public.tournament_knockout_admin_snapshot(uuid) from public, anon;
grant execute on function public.tournament_knockout_admin_snapshot(uuid) to authenticated;

commit;
