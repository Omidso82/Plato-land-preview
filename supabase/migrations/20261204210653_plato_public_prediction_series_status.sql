create or replace function public.plato_public_prediction_series_status(p_event_key text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'series_number', s.series_number,
    'series_name', s.series_name,
    'lifecycle_status', s.lifecycle_status
  )
  from public.plato_land_league_series s
  where p_event_key ~ '^series[1-9][0-9]*$'
    and s.league_code = 'official_backgammon'
    and ('series' || s.series_number::text) = p_event_key
  limit 1;
$$;
