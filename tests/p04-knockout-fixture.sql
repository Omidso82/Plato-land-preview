-- Synthetic data. Load before restoring the fixture's triggers.
delete from public.registrations;
insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type,status)
select fi(n+100),fi(1),fi(n),'P'||n,'individual','approved' from generate_series(3,34) n;
update public.tournaments set capacity=32 where id=fi(1);
update public.tournaments set game_type='mench' where id=fi(2);
insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type,status)
values (fi(201),fi(2),fi(201),'A','individual','approved'),(fi(202),fi(2),fi(202),'B','individual','approved');

-- The P02 activation RPC remains limited to official backgammon. This opt-in
-- Mench row exists only to exercise the direct format in the isolated fixture.
insert into public.tournaments(id,game_type,status,capacity,platform_settings) values(fi(3),'mench','published',24,'{}');
insert into public.plato_land_league_series values (fi(11),'official_backgammon',8,'planned',null,null);
insert into private.p02_registration_config(tournament_id,series_id,rules,roster_locked_at)
select fi(3),fi(11),jsonb_set((rules-'group')||'{"game_code":"mench","format":"knockout_only"}','{knockout,allow_bye}','true'),now()
from private.p02_registration_config where tournament_id=fi(1);
insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type,status)
select fi(n+300),fi(3),fi(n+300),'M'||n,'individual','approved' from generate_series(1,24) n;
