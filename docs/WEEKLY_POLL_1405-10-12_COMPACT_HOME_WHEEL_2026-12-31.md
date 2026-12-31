# Weekly game poll — 12 Dey 1405 — compact home wheel (v1.0, 2026-12-31)
Owner approval: five games in given order, anonymous browser-level voting as CM136, close Saturday 12 Dey 12:00 Tehran, first-place prize 10,000 Plato items, place below homepage wheel. Owner also requested a more compact homepage wheel card. No gameplay, permissions, points, dialog, or rewards logic changes. IR only.

Implementation: preserve old poll and votes; accept both exact known poll option sets, format deadline from server in Tehran Persian calendar, preserve existing browser token/unique poll-token constraint, retain tie/no-vote handling. Compact CSS is scoped to #admin-challenge-home; 200px wheel max, reduced padding/spacing, 44px entry control retained. Modal unchanged. Result visibility through Friday 18 Dey (chosen to follow prior poll pattern, not a confirmed tournament schedule).

Local model tests: 7/7 passed, including new options and Persian deadline. Browser acceptance and typecheck/build pending CI.

Production data seed (only once after verifying absent ID; unpublished by default):
```sql
begin;
insert into weekly_game_poll_private.polls(id,title,event_label,prize_label,opens_at,closes_at,visible_until,published)
values ('week-1405-10-17','تور حذفی بعدی را شما انتخاب کنید','بازی دارای بیشترین رأی برای تور حذفی بعدی انتخاب می‌شود.','۱۰ هزار آیتم پلاتو برای نفر اول','2026-12-31 00:00:00+03:30','2027-01-02 12:00:00+03:30','2027-01-09 00:00:00+03:30',false);
insert into weekly_game_poll_private.options(poll_id,id,label,display_order) values
('week-1405-10-17','mench','منچ',1),('week-1405-10-17','dice','دایس',2),('week-1405-10-17','plox','پلاکس',3),('week-1405-10-17','basketball','بسکتبال',4),('week-1405-10-17','bowling','بولینگ',5);
commit;
```

Activate only after approved R114/SEC015 release of matching frontend on IR, confirmed exact options and deadline, no concurrent published poll, and no existing votes in this new poll. Set only this poll published=true; verify public read-only RPC and live page without casting a production vote. Rollback by setting published=false; keep votes and old poll archive. No deployment to ORG/XYZ, no infrastructure or cost changes.
