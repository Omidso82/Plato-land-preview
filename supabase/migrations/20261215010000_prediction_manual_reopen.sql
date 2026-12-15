create function public.plato_owner_reopen_prediction(
  p_campaign_id uuid,
  p_event_key text,
  p_expected_updated_at timestamptz,
  p_closes_at timestamptz
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  campaign public.plato_land_prediction_campaigns%rowtype;
  series_status text;
  reopened_at timestamptz;
begin
  if auth.uid() is null or public.current_user_role() is distinct from 'owner' then
    raise exception 'Owner authorization required' using errcode = '42501';
  end if;

  select * into campaign
    from public.plato_land_prediction_campaigns
    where id = p_campaign_id and event_key = p_event_key
    for update;
  if not found or campaign.updated_at is distinct from p_expected_updated_at then
    raise exception 'Prediction campaign is missing or changed; refresh the list' using errcode = '55000';
  end if;

  select lifecycle_status into series_status
    from public.plato_land_league_series
    where league_code = 'official_backgammon'
      and 'series' || series_number::text = p_event_key
    for share;
  if not found or series_status is null or series_status = 'archived' then
    raise exception 'Series cannot reopen predictions' using errcode = '55000';
  end if;
  if p_event_key = 'series4' and public.series4_public_features_status() is distinct from true then
    raise exception 'Series 4 predictions are disabled' using errcode = '55000';
  end if;

  reopened_at := clock_timestamp();
  if p_closes_at is null or not isfinite(p_closes_at) or p_closes_at <= reopened_at then
    raise exception 'A finite future deadline is required' using errcode = '22023';
  end if;
  if campaign.status not in ('published', 'closed')
      or campaign.public_config #>> '{result,status}' = 'published'
      or (campaign.opens_at is not null and campaign.opens_at > reopened_at)
      or (campaign.status = 'published' and campaign.is_open
          and (campaign.closes_at is null or campaign.closes_at > reopened_at)) then
    raise exception 'Prediction cannot be reopened in its current state' using errcode = '55000';
  end if;

  update public.plato_land_prediction_campaigns
    set status = 'published', is_open = true, closes_at = p_closes_at, updated_at = reopened_at
    where id = campaign.id and event_key = p_event_key;
  return campaign.id;
end;
$$;

revoke all on function public.plato_owner_reopen_prediction(uuid, text, timestamptz, timestamptz) from public, anon, authenticated;
grant execute on function public.plato_owner_reopen_prediction(uuid, text, timestamptz, timestamptz) to authenticated;
