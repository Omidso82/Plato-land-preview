create or replace function public.plato_owner_prediction_answer_keys(p_campaign_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null or public.current_user_role() is distinct from 'owner' then
    raise exception 'owner authorization required' using errcode = '42501';
  end if;
  if not exists(select 1 from public.plato_land_prediction_campaigns where id=p_campaign_id) then
    raise exception 'prediction campaign not found' using errcode = 'P0002';
  end if;
  return coalesce((select jsonb_object_agg(k.question_id,k.actual_answer)
    from plato_temp_internal.prediction_answer_keys k where k.campaign_id=p_campaign_id),'{}'::jsonb);
end;
$$;
