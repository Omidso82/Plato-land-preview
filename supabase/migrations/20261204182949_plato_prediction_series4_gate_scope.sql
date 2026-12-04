create or replace function private.series4_gate_prediction_campaign()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.event_key is distinct from 'series4' then
    return new;
  end if;
  if new.is_open and (new.status is distinct from 'published'
      or new.public_config #>> '{result,status}'='published') then
    raise exception 'Series 4 prediction cannot accept responses' using errcode='55000';
  end if;
  if new.public_config #>> '{result,status}'='published' and new.status not in ('closed','archived') then
    raise exception 'Close the prediction before publishing its result' using errcode='55000';
  end if;
  if (new.status='published' or new.is_open)
    and not public.series4_public_features_status() then
    raise exception 'Series 4 public features are disabled' using errcode='55000';
  end if;
  return new;
end;
$$;
