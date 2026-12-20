\set ON_ERROR_STOP on
CREATE SCHEMA private;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='p08_ir_service') THEN CREATE ROLE p08_ir_service NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $$;
CREATE TABLE public.tournaments(id uuid primary key,status text,platform_settings jsonb);
CREATE TABLE private.p06_publication(tournament_id uuid,document jsonb,active boolean,published_at timestamptz);
CREATE TABLE private.p02_registration_config(tournament_id uuid);
CREATE TABLE public.registrations(id uuid primary key,tournament_id uuid,status text,is_reserve boolean,display_name text,private_data text);
CREATE FUNCTION private.is_tournament_public(event_id uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT status IN ('published','ongoing','completed','cancelled') AND NOT COALESCE((platform_settings->>'hidden')::boolean,false)
 FROM public.tournaments WHERE id=event_id
$$;
CREATE OR REPLACE FUNCTION private.p08_read_publication(event_id uuid)
 RETURNS TABLE(id uuid, title text, status text, archived boolean, team boolean, document jsonb, published_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select t.id,p.document->>'title',t.status::text,
    coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed',
    coalesce((p.document->>'team')::boolean,false),
    (case when coalesce(t.platform_settings->>'publicBracket'='true',false)
       then p.document else p.document-'bracket'-'knockoutMatches'-'podium' end)
       || jsonb_build_object('status',t.status,'archived',coalesce(t.platform_settings->>'p05_archived'='true',false) and t.status='completed'),
    p.published_at
 from private.p06_publication p join public.tournaments t on t.id=p.tournament_id
 where p.active and private.is_tournament_public(t.id)
   and exists(select from private.p02_registration_config c where c.tournament_id=t.id)
   and (event_id is null or t.id=event_id)
$function$;
REVOKE ALL ON FUNCTION private.p08_read_publication(uuid) FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA private TO p08_ir_service;
GRANT EXECUTE ON FUNCTION private.p08_read_publication(uuid) TO p08_ir_service;
INSERT INTO public.tournaments SELECT id::uuid,'published','{"participation":"individual","publicBracket":false}'::jsonb FROM unnest(ARRAY['3e8240e1-b35f-448f-9224-1e6d4c85cd0b','1b55621a-a63d-4e98-afa5-ed2942a4b070','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa']) id;
INSERT INTO private.p02_registration_config SELECT id FROM public.tournaments;
INSERT INTO private.p06_publication VALUES
 ('3e8240e1-b35f-448f-9224-1e6d4c85cd0b','{"title":"Football","team":false,"revision":2}',true,now()),
 ('1b55621a-a63d-4e98-afa5-ed2942a4b070','{"title":"Monster","team":false,"revision":3,"roster":[{"publicId":"E1","displayName":"old"}]}',true,now()),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','{"title":"Other","team":false,"roster":[{"publicId":"E1","displayName":"immutable"}]}',true,now());
INSERT INTO public.registrations VALUES
 ('00000000-0000-0000-0000-000000000001','3e8240e1-b35f-448f-9224-1e6d4c85cd0b','approved',false,' Alpha ','private'),
 ('00000000-0000-0000-0000-000000000002','3e8240e1-b35f-448f-9224-1e6d4c85cd0b','registered',false,'B'||chr(8238)||'eta','private'),
 ('00000000-0000-0000-0000-000000000003','3e8240e1-b35f-448f-9224-1e6d4c85cd0b','approved',true,'Reserve','private'),
 ('00000000-0000-0000-0000-000000000004','3e8240e1-b35f-448f-9224-1e6d4c85cd0b','pending',false,'Pending','private'),
 ('00000000-0000-0000-0000-000000000005','3e8240e1-b35f-448f-9224-1e6d4c85cd0b','rejected',false,'Rejected','private'),
 ('00000000-0000-0000-0000-000000000006','1b55621a-a63d-4e98-afa5-ed2942a4b070','approved',false,'Monster 1','private'),
 ('00000000-0000-0000-0000-000000000007','1b55621a-a63d-4e98-afa5-ed2942a4b070','registered',false,'   ','private'),
 ('00000000-0000-0000-0000-000000000008','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','approved',false,'Other changed','private');
CREATE TEMP TABLE baseline AS SELECT * FROM private.p06_publication;
CREATE TEMP TABLE baseline_function AS SELECT proacl,proowner,provolatile,prosecdef,proconfig FROM pg_proc WHERE oid='private.p08_read_publication(uuid)'::regprocedure;
CREATE TEMP TABLE baseline_summary AS SELECT * FROM private.p08_read_publication(null);
\ir ../ops/universal-tournament/p08/CM107-LIVE-ROSTER-READ-CANDIDATE.sql
DO $$ DECLARE d jsonb; BEGIN
 SELECT document INTO d FROM private.p08_read_publication('3e8240e1-b35f-448f-9224-1e6d4c85cd0b');
 IF d->'roster' IS DISTINCT FROM '[{"publicId":"E1","displayName":"Alpha"},{"publicId":"E2","displayName":"Beta"}]'::jsonb THEN RAISE EXCEPTION 'Football roster mismatch: %',d; END IF;
 SELECT document INTO d FROM private.p08_read_publication('1b55621a-a63d-4e98-afa5-ed2942a4b070');
 IF d->'roster' IS DISTINCT FROM '[{"publicId":"E1","displayName":"Monster 1"},{"publicId":"E2","displayName":"شرکت‌کننده ۲"}]'::jsonb THEN RAISE EXCEPTION 'Monster roster mismatch: %',d; END IF;
 IF (SELECT document->'roster' FROM private.p08_read_publication('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')) IS DISTINCT FROM '[{"publicId":"E1","displayName":"immutable"}]'::jsonb THEN RAISE EXCEPTION 'unrelated event changed'; END IF;
 IF EXISTS (SELECT * FROM private.p08_read_publication(null) EXCEPT SELECT * FROM baseline_summary) OR EXISTS (SELECT * FROM baseline_summary EXCEPT SELECT * FROM private.p08_read_publication(null)) THEN RAISE EXCEPTION 'summary changed'; END IF;
 IF EXISTS (SELECT proacl,proowner,provolatile,prosecdef,proconfig FROM pg_proc WHERE oid='private.p08_read_publication(uuid)'::regprocedure EXCEPT SELECT * FROM baseline_function) THEN RAISE EXCEPTION 'security attributes changed'; END IF;
 IF has_function_privilege('anon','private.p08_read_publication(uuid)','EXECUTE') OR has_function_privilege('authenticated','private.p08_read_publication(uuid)','EXECUTE') OR NOT has_function_privilege('p08_ir_service','private.p08_read_publication(uuid)','EXECUTE') THEN RAISE EXCEPTION 'bad ACL'; END IF;
END $$;
SET ROLE p08_ir_service;
DO $$ BEGIN
 IF (SELECT jsonb_array_length(document->'roster') FROM private.p08_read_publication('3e8240e1-b35f-448f-9224-1e6d4c85cd0b')) IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'restricted route failed'; END IF;
 IF has_table_privilege('public.registrations','SELECT') THEN RAISE EXCEPTION 'direct table access granted'; END IF;
END $$;
RESET ROLE;
UPDATE public.registrations SET status='approved' WHERE id='00000000-0000-0000-0000-000000000004';
DO $$ BEGIN IF (SELECT jsonb_array_length(document->'roster') FROM private.p08_read_publication('3e8240e1-b35f-448f-9224-1e6d4c85cd0b')) IS DISTINCT FROM 3 THEN RAISE EXCEPTION 'approval did not appear'; END IF; END $$;
UPDATE public.registrations SET status='withdrawn' WHERE id='00000000-0000-0000-0000-000000000001';
DO $$ BEGIN
 IF (SELECT jsonb_array_length(document->'roster') FROM private.p08_read_publication('3e8240e1-b35f-448f-9224-1e6d4c85cd0b')) IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'withdrawn retained'; END IF;
 IF EXISTS(SELECT * FROM private.p06_publication EXCEPT SELECT * FROM baseline) OR EXISTS(SELECT * FROM baseline EXCEPT SELECT * FROM private.p06_publication) THEN RAISE EXCEPTION 'snapshot mutated'; END IF;
END $$;
UPDATE private.p06_publication SET document=document||'{"groups":[]}'::jsonb WHERE tournament_id='3e8240e1-b35f-448f-9224-1e6d4c85cd0b';
DO $$ BEGIN IF (SELECT document ? 'roster' FROM private.p08_read_publication('3e8240e1-b35f-448f-9224-1e6d4c85cd0b')) IS DISTINCT FROM false THEN RAISE EXCEPTION 'official groups overridden'; END IF; END $$;
UPDATE private.p06_publication SET document=document-'groups' WHERE tournament_id='3e8240e1-b35f-448f-9224-1e6d4c85cd0b';
UPDATE public.tournaments SET platform_settings=platform_settings||'{"publicBracket":true}' WHERE id='3e8240e1-b35f-448f-9224-1e6d4c85cd0b';
DO $$ BEGIN IF (SELECT document ? 'roster' FROM private.p08_read_publication('3e8240e1-b35f-448f-9224-1e6d4c85cd0b')) IS DISTINCT FROM false THEN RAISE EXCEPTION 'official bracket overridden'; END IF; END $$;
UPDATE public.tournaments SET platform_settings=platform_settings||'{"publicBracket":false}' WHERE id='3e8240e1-b35f-448f-9224-1e6d4c85cd0b';
UPDATE public.tournaments SET status='completed',platform_settings=platform_settings||'{"p05_archived":true}' WHERE id='1b55621a-a63d-4e98-afa5-ed2942a4b070';
DO $$ BEGIN IF (SELECT document->'roster' FROM private.p08_read_publication('1b55621a-a63d-4e98-afa5-ed2942a4b070')) IS DISTINCT FROM '[{"publicId":"E1","displayName":"old"}]'::jsonb THEN RAISE EXCEPTION 'archive overridden'; END IF; END $$;
UPDATE public.tournaments SET platform_settings=platform_settings||'{"hidden":true}' WHERE id='3e8240e1-b35f-448f-9224-1e6d4c85cd0b';
DO $$ BEGIN IF EXISTS(SELECT FROM private.p08_read_publication('3e8240e1-b35f-448f-9224-1e6d4c85cd0b')) THEN RAISE EXCEPTION 'hidden tournament exposed'; END IF; END $$;
UPDATE public.tournaments SET platform_settings=platform_settings-'hidden' WHERE id='3e8240e1-b35f-448f-9224-1e6d4c85cd0b';
UPDATE private.p06_publication SET active=false WHERE tournament_id='3e8240e1-b35f-448f-9224-1e6d4c85cd0b';
DO $$ BEGIN IF EXISTS(SELECT FROM private.p08_read_publication('3e8240e1-b35f-448f-9224-1e6d4c85cd0b')) THEN RAISE EXCEPTION 'revoked publication exposed'; END IF; END $$;
UPDATE private.p06_publication SET active=true WHERE tournament_id='3e8240e1-b35f-448f-9224-1e6d4c85cd0b';
DELETE FROM private.p02_registration_config WHERE tournament_id='3e8240e1-b35f-448f-9224-1e6d4c85cd0b';
DO $$ BEGIN IF EXISTS(SELECT FROM private.p08_read_publication('3e8240e1-b35f-448f-9224-1e6d4c85cd0b')) THEN RAISE EXCEPTION 'missing configuration exposed'; END IF; END $$;
\echo CM107 LIVE PUBLIC ROSTER AND SECURITY PASS
