begin;
-- Preserve published history and notifications on rollback. Remove only new API capabilities.
drop function private.p11_edit_public_rules(uuid,integer,text,text);
drop function private.p11_read_public_rules(uuid);
-- The additive notification type and anti-spoof policy remain valid so delivered notices are never deleted.
commit;
