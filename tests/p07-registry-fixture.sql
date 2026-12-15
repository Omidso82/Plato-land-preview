create table public.plato_land_temp_player_id_history(player_id uuid,plato_id_normalized text);
create function private.p07_fixture_identity() returns trigger language plpgsql as $$
begin
  insert into public.plato_land_temp_player_id_history values(new.id,new.plato_id_normalized);
  return new;
end $$;
create trigger fixture_identity after insert on public.plato_land_temp_players
  for each row execute function private.p07_fixture_identity();
create table public.plato_land_suspension_records(id uuid default gen_random_uuid(),plato_id text,
  plato_id_normalized text generated always as (lower(btrim(plato_id))) stored,
  reason text,created_at timestamptz default now(),record_status text,source_series_id uuid);
create table public.plato_land_suspension_target_assignments(suspension_record_id uuid,target_series_id uuid,target_position integer);
create table public.plato_land_suspension_events(id uuid,suspension_record_id uuid,event_type text,reason text,occurred_at timestamptz);
create function private.plato_land_suspension_targets(uuid) returns uuid[] language sql as $$select '{}'::uuid[]$$;
