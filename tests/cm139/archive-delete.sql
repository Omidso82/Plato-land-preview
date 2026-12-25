\set ON_ERROR_STOP on
-- Isolated synthetic schema; storage.objects here is a mock, not real Supabase Storage.
CREATE ROLE authenticated;
CREATE ROLE anon;
CREATE ROLE rewards_scanner_intake;
CREATE SCHEMA auth;
CREATE SCHEMA private;
CREATE SCHEMA storage;
CREATE SCHEMA rewards;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT nullif(current_setting('test.uid',true),'')::uuid
$$;
CREATE FUNCTION private.has_role(text[]) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER AS $$
 SELECT coalesce(current_setting('test.is_owner',true),'')='true'
$$;
GRANT USAGE ON SCHEMA auth,private TO authenticated,anon;
CREATE TABLE public.plato_id_scanner_access(user_id uuid PRIMARY KEY,status text);
CREATE TABLE public.plato_id_scanner_uploads(id uuid PRIMARY KEY,operator_id uuid,storage_path text UNIQUE,status text);
CREATE TABLE public.plato_id_scanner_ocr_jobs(scan_id uuid REFERENCES public.plato_id_scanner_uploads(id),status text);
CREATE TABLE public.plato_id_scanner_review_revisions(id uuid PRIMARY KEY,scan_id uuid REFERENCES public.plato_id_scanner_uploads(id));
CREATE TABLE rewards.scanner_activity_receipts(scan_id uuid REFERENCES public.plato_id_scanner_uploads(id),review_id uuid REFERENCES public.plato_id_scanner_review_revisions(id));
CREATE TABLE rewards.point_transactions(points int);
CREATE TABLE storage.objects(bucket_id text,name text);
ALTER TABLE public.plato_id_scanner_uploads ENABLE ROW LEVEL SECURITY;
CREATE POLICY mock_read ON public.plato_id_scanner_uploads FOR SELECT TO authenticated,rewards_scanner_intake USING(true);
CREATE POLICY mock_delete ON public.plato_id_scanner_uploads FOR DELETE TO authenticated USING(true);
CREATE POLICY mock_insert ON public.plato_id_scanner_uploads FOR INSERT TO authenticated WITH CHECK(true);
GRANT SELECT,INSERT,DELETE ON public.plato_id_scanner_uploads TO authenticated;
GRANT SELECT ON public.plato_id_scanner_uploads TO rewards_scanner_intake;
GRANT INSERT ON public.plato_id_scanner_review_revisions TO authenticated;
INSERT INTO public.plato_id_scanner_access VALUES
 ('00000000-0000-4000-8000-000000000011','approved'),
 ('00000000-0000-4000-8000-000000000012','approved');
INSERT INTO public.plato_id_scanner_uploads VALUES
 ('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000011','synthetic/one.jpg','needs_review'),
 ('00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000012','synthetic/two.jpg','needs_review'),
 ('00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000011','synthetic/three.jpg','queued');
INSERT INTO public.plato_id_scanner_ocr_jobs VALUES('00000000-0000-4000-8000-000000000003','queued');
INSERT INTO public.plato_id_scanner_review_revisions VALUES('00000000-0000-4000-8000-000000000021','00000000-0000-4000-8000-000000000001');
INSERT INTO rewards.scanner_activity_receipts VALUES('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000021');
INSERT INTO rewards.point_transactions VALUES(10);
INSERT INTO storage.objects VALUES('plato-id-scans','synthetic/one.jpg');
\ir ../../supabase/migrations/20261225140000_cm139_scanner_image_archive_delete.sql
SET ROLE authenticated;
SELECT set_config('test.uid','00000000-0000-4000-8000-000000000011',false);
DO $$ BEGIN
 BEGIN
  PERFORM public.delete_plato_id_scanner_upload('00000000-0000-4000-8000-000000000001');
  RAISE EXCEPTION 'discarded image still in storage';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Image still exists; remove using Storage API first' THEN RAISE; END IF; END;
 BEGIN
  PERFORM public.delete_plato_id_scanner_upload('00000000-0000-4000-8000-000000000002');
  RAISE EXCEPTION 'operator could delete another scan';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Scanner image not found' THEN RAISE; END IF; END;
 BEGIN
  PERFORM public.delete_plato_id_scanner_upload('00000000-0000-4000-8000-000000000003');
  RAISE EXCEPTION 'queued image could be deleted';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Wait for OCR processing to finish' THEN RAISE; END IF; END;
END $$;
RESET ROLE;
-- Simulate successful physical Storage API deletion in the mock catalog only.
DELETE FROM storage.objects WHERE name='synthetic/one.jpg';
SET ROLE authenticated;
SELECT public.delete_plato_id_scanner_upload('00000000-0000-4000-8000-000000000001');
SELECT public.delete_plato_id_scanner_upload('00000000-0000-4000-8000-000000000001'); -- retry is idempotent
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM public.plato_id_scanner_uploads WHERE id='00000000-0000-4000-8000-000000000001') THEN RAISE EXCEPTION 'deleted image visible'; END IF;
 IF has_table_privilege('authenticated','public.plato_id_scanner_uploads','DELETE') THEN RAISE EXCEPTION 'hard delete still granted'; END IF;
 BEGIN
  INSERT INTO public.plato_id_scanner_review_revisions VALUES('00000000-0000-4000-8000-000000000022','00000000-0000-4000-8000-000000000001');
  RAISE EXCEPTION 'deleted scan could be rescored';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Scanner image was removed or cannot be found' THEN RAISE; END IF; END;
END $$;
SELECT set_config('test.is_owner','true',false);
SELECT public.delete_plato_id_scanner_upload('00000000-0000-4000-8000-000000000002');
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM public.plato_id_scanner_uploads WHERE image_deleted_at IS NOT NULL)<>2 THEN RAISE EXCEPTION 'deletion marker missing'; END IF;
 IF (SELECT count(*) FROM public.plato_id_scanner_review_revisions)<>1 OR (SELECT count(*) FROM rewards.scanner_activity_receipts)<>1 OR (SELECT sum(points) FROM rewards.point_transactions)<>10 THEN RAISE EXCEPTION 'audit or points changed'; END IF;
 IF has_function_privilege('anon','public.delete_plato_id_scanner_upload(uuid)','EXECUTE') THEN RAISE EXCEPTION 'unauthenticated delete granted'; END IF;
END $$;
SET ROLE rewards_scanner_intake;
DO $$ BEGIN
 IF (SELECT count(*) FROM public.plato_id_scanner_uploads)<>1 THEN RAISE EXCEPTION 'deleted images visible to scoring intake'; END IF;
END $$;
RESET ROLE;
SELECT 'CM139 archive access, physical-file precondition, immutable scoring history, retry, owner and operator permissions PASS' AS result;
