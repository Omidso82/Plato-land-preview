create or replace function public.plato_owner_replace_prediction_answer_keys(p_campaign_id uuid,p_answers jsonb)
returns void language plpgsql security definer set search_path=''
as $$
declare c public.plato_land_prediction_campaigns%rowtype; k text; v text;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'owner' then raise exception 'owner authorization required' using errcode='42501'; end if;
 if p_answers is null or jsonb_typeof(p_answers)<>'object' then raise exception 'invalid answer keys' using errcode='22023'; end if;
 select * into c from public.plato_land_prediction_campaigns where id=p_campaign_id for update;
 if not found or c.is_open or c.status='archived' or c.public_config#>>'{result,status}'='published' then raise exception 'prediction answer key is locked' using errcode='55000'; end if;
 if not exists(select 1 from public.plato_land_league_series s where s.league_code='official_backgammon' and ('series'||s.series_number::text)=c.event_key and s.lifecycle_status<>'archived' for share) then raise exception 'prediction series is archived or not registered' using errcode='55000'; end if;
 for k,v in select key,btrim(value) from jsonb_each_text(p_answers) loop
  if length(btrim(k)) not between 1 and 120 or length(v) not between 1 and 500 then raise exception 'invalid answer key' using errcode='22023'; end if;
  if not exists(select 1 from jsonb_array_elements(c.questions) as q(item) where q.item->>'id'=k and (q.item->>'type'<>'select' or q.item->'options' @> jsonb_build_array(v))) then raise exception 'answer key must match a configured question and option' using errcode='22023'; end if;
 end loop;
 update plato_temp_internal.prediction_answer_keys set actual_answer=null,updated_by=auth.uid(),updated_at=clock_timestamp() where campaign_id=p_campaign_id;
 insert into plato_temp_internal.prediction_answer_keys(campaign_id,question_id,actual_answer,updated_by) select p_campaign_id,key,btrim(value),auth.uid() from jsonb_each_text(p_answers) on conflict(campaign_id,question_id) do update set actual_answer=excluded.actual_answer,updated_by=excluded.updated_by,updated_at=clock_timestamp();
end;
$$;
