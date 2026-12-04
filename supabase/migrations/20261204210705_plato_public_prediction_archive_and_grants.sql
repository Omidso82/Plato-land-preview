create or replace function public.plato_public_prediction_archive(p_event_key text)
returns table(
  id uuid,title text,description text,campaign_type text,status text,is_open boolean,
  opens_at timestamptz,closes_at timestamptz,questions jsonb,prize_rules jsonb,public_config jsonb
)
language sql
stable
security definer
set search_path = ''
as $$
  select c.id,c.title,c.description,c.campaign_type,c.status,false,c.opens_at,c.closes_at,
    coalesce((select jsonb_agg(q.item - 'actualAnswer') from jsonb_array_elements(c.questions) as q(item)), '[]'::jsonb),
    c.prize_rules,
    case when c.public_config #>> '{result,status}'='published'
      then jsonb_build_object('result',c.public_config->'result') else '{}'::jsonb end
  from public.plato_land_prediction_campaigns c
  join public.plato_land_league_series s
    on s.league_code='official_backgammon' and ('series'||s.series_number::text)=c.event_key
  where p_event_key ~ '^series[1-9][0-9]*$' and c.event_key=p_event_key
    and s.lifecycle_status='archived'
    and c.status in ('published','closed','archived')
    and (c.published_at is not null or c.public_config #>> '{result,status}'='published')
  order by c.created_at desc;
$$;
revoke all on function public.plato_owner_prediction_series() from public, anon, authenticated;
revoke all on function public.plato_owner_prediction_answer_keys(uuid),
  public.plato_owner_replace_prediction_answer_keys(uuid,jsonb) from public, anon, authenticated;
revoke all on function public.plato_public_prediction_series_status(text) from public, anon, authenticated;
revoke all on function public.plato_public_prediction_campaigns(text),
  public.plato_public_prediction_archive(text) from public, anon, authenticated;
grant execute on function public.plato_owner_prediction_series() to authenticated;
grant execute on function public.plato_owner_prediction_answer_keys(uuid),
  public.plato_owner_replace_prediction_answer_keys(uuid,jsonb) to authenticated;
grant execute on function public.plato_public_prediction_series_status(text) to anon, authenticated;
grant execute on function public.plato_public_prediction_campaigns(text),
  public.plato_public_prediction_archive(text) to anon, authenticated;
