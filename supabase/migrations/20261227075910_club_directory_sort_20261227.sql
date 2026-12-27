-- CM161 — Read-only member directory ordering, before pagination.
-- Preserve the existing two-argument directory endpoint and authorization.
CREATE FUNCTION public.rewards_club_directory_sorted(p_search text,p_offset integer,p_sort text)
RETURNS TABLE(display_name text,plato_id text,points bigint,has_photo boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='pg_catalog' AS $$
BEGIN
 PERFORM rewards.cm154_require_viewer();
 IF p_search IS NULL OR length(p_search)>80 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000 THEN RAISE EXCEPTION 'Invalid search'; END IF;
 IF p_sort IS NULL OR p_sort NOT IN ('points_desc','points_asc','name_asc','name_desc','id_asc') THEN RAISE EXCEPTION 'Invalid sort'; END IF;
 RETURN QUERY SELECT m.display_name,m.plato_id,m.total,m.avatar_key IS NOT NULL FROM rewards.cm154_members() m
 WHERE strpos(lower(m.display_name),lower(btrim(p_search)))>0 OR strpos(m.normalized_id,lower(btrim(p_search)))>0 OR btrim(p_search)=''
 ORDER BY CASE WHEN p_sort='points_desc' THEN m.total END DESC NULLS LAST,
 CASE WHEN p_sort='points_asc' THEN m.total END ASC NULLS LAST,
 CASE WHEN p_sort IN ('points_desc','points_asc','name_asc') THEN lower(coalesce(nullif(btrim(m.display_name),''),m.plato_id)) END COLLATE pg_catalog."fa-x-icu" ASC NULLS LAST,
 CASE WHEN p_sort='name_desc' THEN lower(coalesce(nullif(btrim(m.display_name),''),m.plato_id)) END COLLATE pg_catalog."fa-x-icu" DESC NULLS LAST,
 m.normalized_id COLLATE pg_catalog."C" ASC LIMIT 21 OFFSET p_offset;
END $$;
REVOKE ALL ON FUNCTION public.rewards_club_directory_sorted(text,integer,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_club_directory_sorted(text,integer,text) TO authenticated;
DO $$BEGIN
 IF has_function_privilege('anon','public.rewards_club_directory_sorted(text,integer,text)','EXECUTE') OR has_function_privilege('service_role','public.rewards_club_directory_sorted(text,integer,text)','EXECUTE') OR NOT has_function_privilege('authenticated','public.rewards_club_directory_sorted(text,integer,text)','EXECUTE') THEN RAISE EXCEPTION 'Unexpected directory privileges'; END IF;
 BEGIN
  PERFORM public.rewards_club_directory_sorted('',0,'points_desc');
  RAISE EXCEPTION 'Unverified directory access';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
