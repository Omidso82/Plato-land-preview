create or replace function public.plato_owner_prediction_series()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or public.current_user_role() is distinct from 'owner' then
    raise exception 'owner authorization required' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'series_number', s.series_number,
      'series_name', s.series_name,
      'event_key', 'series' || s.series_number::text,
      'lifecycle_status', s.lifecycle_status,
      'registration_status', s.registration_status,
      'campaign_count', (select count(*) from public.plato_land_prediction_campaigns c
                         where c.event_key = 'series' || s.series_number::text)
    ) order by s.series_number)
    from public.plato_land_league_series s
    where s.league_code = 'official_backgammon'
  ), '[]'::jsonb);
end;
$$;
