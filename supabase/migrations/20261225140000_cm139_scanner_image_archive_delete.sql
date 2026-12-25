-- CM139: physically delete only the image via Storage API.
-- Retain upload metadata, reviews, OCR history, receipts and ledger. No wallet mutation.
ALTER TABLE public.plato_id_scanner_uploads
  ADD COLUMN image_deleted_at timestamptz,
  ADD COLUMN image_deleted_by uuid,
  ADD CONSTRAINT scanner_image_deletion_pair CHECK
    ((image_deleted_at IS NULL) = (image_deleted_by IS NULL));

-- All authenticated current-client queries (including older bundles) exclude deleted images.
CREATE POLICY scanner_uploads_not_deleted_select
  ON public.plato_id_scanner_uploads AS RESTRICTIVE FOR SELECT
  TO authenticated, rewards_scanner_intake USING (image_deleted_at IS NULL);
CREATE POLICY scanner_uploads_not_deleted_insert
  ON public.plato_id_scanner_uploads AS RESTRICTIVE FOR INSERT
  TO authenticated WITH CHECK (image_deleted_at IS NULL AND image_deleted_by IS NULL);
REVOKE DELETE ON public.plato_id_scanner_uploads FROM authenticated;

CREATE OR REPLACE FUNCTION public.delete_plato_id_scanner_upload(p_scan_id uuid)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
 v_upload public.plato_id_scanner_uploads%ROWTYPE;
 v_uid uuid := auth.uid();
 v_owner boolean;
BEGIN
 IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 v_owner := coalesce(private.has_role(ARRAY['owner']::text[]),false);
 IF NOT (v_owner OR EXISTS (SELECT 1 FROM public.plato_id_scanner_access a WHERE a.user_id=v_uid AND a.status='approved')) THEN
   RAISE EXCEPTION 'Scanner access is not approved';
 END IF;
 SELECT * INTO v_upload FROM public.plato_id_scanner_uploads u
  WHERE u.id=p_scan_id AND (u.operator_id=v_uid OR v_owner) FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Scanner image not found'; END IF;
 IF v_upload.image_deleted_at IS NOT NULL THEN RETURN v_upload.storage_path; END IF;
 IF v_upload.status IN ('queued','processing') OR EXISTS (
   SELECT 1 FROM public.plato_id_scanner_ocr_jobs j WHERE j.scan_id=p_scan_id AND j.status IN ('queued','processing')
 ) THEN RAISE EXCEPTION 'Wait for OCR processing to finish'; END IF;
 -- Reading the catalog is safe; never delete from storage.objects using SQL.
 IF EXISTS (SELECT 1 FROM storage.objects o WHERE o.bucket_id='plato-id-scans' AND o.name=v_upload.storage_path) THEN
   RAISE EXCEPTION 'Image still exists; remove using Storage API first';
 END IF;
 UPDATE public.plato_id_scanner_uploads
 SET image_deleted_at=clock_timestamp(),image_deleted_by=v_uid
 WHERE id=p_scan_id;
 RETURN v_upload.storage_path;
END $function$;
REVOKE ALL ON FUNCTION public.delete_plato_id_scanner_upload(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_plato_id_scanner_upload(uuid) TO authenticated;

-- Prevent old tabs and concurrent approvals from generating new receipt entries for removed images.
CREATE FUNCTION private.scanner_guard_deleted_image_review() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_path text; v_deleted timestamptz;
BEGIN
 SELECT u.storage_path,u.image_deleted_at INTO v_path,v_deleted
 FROM public.plato_id_scanner_uploads u WHERE u.id=NEW.scan_id FOR UPDATE;
 IF NOT FOUND OR v_deleted IS NOT NULL OR NOT EXISTS (
   SELECT 1 FROM storage.objects o WHERE o.bucket_id='plato-id-scans' AND o.name=v_path
 ) THEN
   RAISE EXCEPTION 'Scanner image was removed or cannot be found';
 END IF;
 RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION private.scanner_guard_deleted_image_review() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER scanner_guard_deleted_image_review
 BEFORE INSERT ON public.plato_id_scanner_review_revisions
 FOR EACH ROW EXECUTE FUNCTION private.scanner_guard_deleted_image_review();
-- Enqueue already locks its parent; block attempts to change a tombstoned upload's status.
CREATE FUNCTION private.scanner_guard_deleted_image_upload() RETURNS trigger
LANGUAGE plpgsql SET search_path TO ''
AS $function$
BEGIN
 IF OLD.image_deleted_at IS NOT NULL THEN
   RAISE EXCEPTION 'Deleted scanner image cannot be changed';
 END IF;
 RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION private.scanner_guard_deleted_image_upload() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER scanner_guard_deleted_image_upload
 BEFORE UPDATE ON public.plato_id_scanner_uploads
 FOR EACH ROW EXECUTE FUNCTION private.scanner_guard_deleted_image_upload();
