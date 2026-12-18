-- Only roll back before the first allocation; never discard series identity/history.
begin;
do $$ begin
 if exists(select from private.p10_series_display) then
   raise exception 'CM63 rollback requires preserving assigned series identity';
 end if;
end $$;
drop function private.p10_read_display_series(uuid);
drop function private.p10_activate_auto_series(uuid,jsonb,uuid);
drop table private.p10_series_display;
drop table private.p10_series_history_floor;
commit;
