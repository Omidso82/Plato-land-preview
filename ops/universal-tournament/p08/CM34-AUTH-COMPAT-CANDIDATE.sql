-- CM34: No auth schema grants or elevated memberships. Apply after P05 and before CORE runtime access.
-- Review candidate only; exact prior audit body is checked before modifying.
begin;
do $guard$
begin
  if not has_schema_privilege(current_user,'auth','USAGE')
     or not exists (select from pg_proc p, lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
       where p.oid='auth.uid()'::regprocedure and a.grantee=0 and a.privilege_type='EXECUTE')
     or to_regprocedure('private.p08_runtime_uid()') is not null then
    raise exception 'P08 authentication compatibility prerequisites differ';
  end if;
  if pg_get_functiondef('public.capture_audit_event()'::regprocedure) is distinct from $old_audit$CREATE OR REPLACE FUNCTION public.capture_audit_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_new jsonb;
  v_old jsonb;
  v_row jsonb;
  v_entity_id text;
  v_tournament_id text;
  v_actor uuid := auth.uid();
begin
  if tg_op = 'INSERT' then
    v_new := to_jsonb(new);
    v_row := v_new;
  elsif tg_op = 'UPDATE' then
    v_new := to_jsonb(new);
    v_old := to_jsonb(old);
    v_row := v_new;
  else
    v_old := to_jsonb(old);
    v_row := v_old;
  end if;

  v_entity_id := coalesce(v_row->>'id', v_row->>'slug');
  if v_entity_id is null and v_row ? 'player_id' then
    v_entity_id := coalesce(v_row->>'tournament_id','') || ':' || coalesce(v_row->>'player_id','');
  end if;
  v_tournament_id := coalesce(v_new->>'tournament_id', v_old->>'tournament_id');
  if tg_table_name = 'tournaments' then
    v_tournament_id := coalesce(v_new->>'id', v_old->>'id');
  end if;

  insert into public.audit_logs(actor_id, action, entity_type, entity_id, details, created_at)
  values (
    v_actor,
    lower(tg_op),
    tg_table_name,
    v_entity_id,
    jsonb_strip_nulls(jsonb_build_object(
      'tournament_id', v_tournament_id,
      'status_before', v_old->>'status',
      'status_after', v_new->>'status'
    )),
    now()
  );

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$function$
$old_audit$
     or exists(select from pg_proc where oid='public.capture_audit_event()'::regprocedure and prosecdef) then
    raise exception 'Unexpected legacy audit definition; refuse P08 compatibility change';
  end if;
end
$guard$;
-- SQL-standard body is bound to the existing auth.uid() at definition.
-- Invocation checks EXECUTE (already PUBLIC in the managed target), not
-- new USAGE on the auth schema. No SECURITY DEFINER or altered claims.
create function private.p08_runtime_uid()
  returns uuid language sql stable security invoker set search_path=''
  return auth.uid();
revoke all on function private.p08_runtime_uid() from public,anon,authenticated,service_role;
-- Do not grant the helper until the two exact NOLOGIN P08 roles are installed.
CREATE OR REPLACE FUNCTION public.capture_audit_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_new jsonb;
  v_old jsonb;
  v_row jsonb;
  v_entity_id text;
  v_tournament_id text;
  v_actor uuid;
begin
  if current_user in ('p08_ir_service','p08_match_writer') then
    v_actor := private.p08_runtime_uid();
  else
    v_actor := auth.uid();
  end if;
  if tg_op = 'INSERT' then
    v_new := to_jsonb(new);
    v_row := v_new;
  elsif tg_op = 'UPDATE' then
    v_new := to_jsonb(new);
    v_old := to_jsonb(old);
    v_row := v_new;
  else
    v_old := to_jsonb(old);
    v_row := v_old;
  end if;

  v_entity_id := coalesce(v_row->>'id', v_row->>'slug');
  if v_entity_id is null and v_row ? 'player_id' then
    v_entity_id := coalesce(v_row->>'tournament_id','') || ':' || coalesce(v_row->>'player_id','');
  end if;
  v_tournament_id := coalesce(v_new->>'tournament_id', v_old->>'tournament_id');
  if tg_table_name = 'tournaments' then
    v_tournament_id := coalesce(v_new->>'id', v_old->>'id');
  end if;

  insert into public.audit_logs(actor_id, action, entity_type, entity_id, details, created_at)
  values (
    v_actor,
    lower(tg_op),
    tg_table_name,
    v_entity_id,
    jsonb_strip_nulls(jsonb_build_object(
      'tournament_id', v_tournament_id,
      'status_before', v_old->>'status',
      'status_after', v_new->>'status'
    )),
    now()
  );

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$function$
;
commit;
