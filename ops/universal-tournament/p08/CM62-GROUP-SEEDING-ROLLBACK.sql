-- Roll back only the inaccessible, not-yet-used candidate before production owner acceptance.
-- Existing seeding history must never be destroyed: if used, stop and retain it.
begin;
do $$ begin
 if exists(select from private.p09_group_seeding) then raise exception 'Seeding history exists; preserve data and roll back application separately'; end if;
end $$;
drop function private.p09_save_group_seeding(uuid,int,text,jsonb,jsonb);
drop function private.p09_read_group_seeding(uuid);
drop table private.p09_group_seeding;
commit;
