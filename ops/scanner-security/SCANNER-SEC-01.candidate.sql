-- SCANNER-SEC-01 candidate; apply only after isolated acceptance.
begin;
alter policy scanner_uploads_read_owner_or_approved_all on public.plato_id_scanner_uploads using (
 private.has_role(array['owner']::text[]) or (operator_id=auth.uid() and exists(select 1 from public.plato_id_scanner_access a where a.user_id=auth.uid() and a.status='approved')));
alter policy scanner_uploads_delete_owner_or_approved_all on public.plato_id_scanner_uploads using (
 private.has_role(array['owner']::text[]) or (operator_id=auth.uid() and exists(select 1 from public.plato_id_scanner_access a where a.user_id=auth.uid() and a.status='approved')));
alter policy scanner_storage_read_owner_or_approved_all on storage.objects using (
 bucket_id='plato-id-scans' and (private.has_role(array['owner']::text[]) or ((storage.foldername(name))[1]=auth.uid()::text and exists(select 1 from public.plato_id_scanner_access a where a.user_id=auth.uid() and a.status='approved'))));
alter policy scanner_storage_delete_owner_or_approved_all on storage.objects using (
 bucket_id='plato-id-scans' and (private.has_role(array['owner']::text[]) or ((storage.foldername(name))[1]=auth.uid()::text and exists(select 1 from public.plato_id_scanner_access a where a.user_id=auth.uid() and a.status='approved'))));
create or replace function public.delete_plato_id_scanner_upload(p_scan_id uuid)
returns text language plpgsql security definer set search_path to '' as $function$
declare
 v_path text;
 v_uid uuid := auth.uid();
begin
 if v_uid is null then raise exception 'Authentication required'; end if;
 if not (private.has_role(array['owner']::text[]) or exists(select 1 from public.plato_id_scanner_access a where a.user_id=v_uid and a.status='approved')) then raise exception 'Scanner access is not approved'; end if;
 select u.storage_path into v_path from public.plato_id_scanner_uploads u
 where u.id=p_scan_id and (u.operator_id=v_uid or private.has_role(array['owner']::text[])) for update;
 if v_path is null then raise exception 'Scanner image not found'; end if;
 delete from public.plato_id_scanner_ocr_attempts where scan_id=p_scan_id;
 delete from public.plato_id_scanner_ocr_jobs where scan_id=p_scan_id;
 delete from public.plato_id_scanner_review_revisions where scan_id=p_scan_id;
 delete from public.plato_id_scanner_uploads where id=p_scan_id;
 return v_path;
end;
$function$;
commit;
