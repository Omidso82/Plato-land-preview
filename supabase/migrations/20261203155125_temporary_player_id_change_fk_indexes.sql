-- Cover foreign keys added by temporary_player_id_change.
create index if not exists plato_land_temp_player_id_changes_player_changed_idx
  on public.plato_land_temp_player_id_changes(player_id,changed_at desc);
create index if not exists plato_land_temp_player_id_changes_changed_by_idx
  on public.plato_land_temp_player_id_changes(changed_by)
  where changed_by is not null;
create index if not exists plato_land_temp_player_id_history_changed_by_idx
  on public.plato_land_temp_player_id_history(changed_by)
  where changed_by is not null;
