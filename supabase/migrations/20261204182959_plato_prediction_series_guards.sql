-- Keep the phase 7 archive guard in the database, and extend its scope to
-- every official backgammon series registered in the central series table.
create or replace function private.plato_prediction_archive_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_event_key text;
  v_lifecycle_status text;
  v_campaign public.plato_land_prediction_campaigns%rowtype;
begin
  if tg_table_name = 'plato_land_prediction_entries' then
    select * into v_campaign
      from public.plato_land_prediction_campaigns
      where id = new.campaign_id
      for share;
    if not found then
      raise exception 'Prediction campaign does not exist' using errcode = '55000';
    end if;
    v_event_key := v_campaign.event_key;
    if v_campaign.status is distinct from 'published'
        or v_campaign.is_open is distinct from true
        or (v_campaign.opens_at is not null and v_campaign.opens_at > clock_timestamp())
        or (v_campaign.closes_at is not null and v_campaign.closes_at <= clock_timestamp()) then
      raise exception 'Prediction is closed' using errcode = '55000';
    end if;
  else
    v_event_key := new.event_key;
    if tg_op = 'UPDATE' and old.event_key is distinct from new.event_key then
      raise exception 'Prediction series cannot be changed' using errcode = '55000';
    end if;
  end if;

  select s.lifecycle_status into v_lifecycle_status
    from public.plato_land_league_series s
    where s.league_code = 'official_backgammon'
      and ('series' || s.series_number::text) = v_event_key
    for share;
  if not found then
    raise exception 'Prediction series is not registered' using errcode = '55000';
  end if;

  if v_lifecycle_status = 'archived' then
    if tg_table_name = 'plato_land_prediction_entries' or tg_op = 'INSERT' then
      raise exception 'Archived series cannot accept new predictions' using errcode = '55000';
    end if;
    if new.is_open or (new.status = 'published' and old.status is distinct from 'published') then
      raise exception 'Archived series cannot reopen predictions' using errcode = '55000';
    end if;
  end if;

  return new;
end;
$$;
