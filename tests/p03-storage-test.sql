-- Isolated fixture. Install after p02-registration-bootstrap.sql and the P02 candidate.
create table public.matches (
  id uuid primary key, tournament_id uuid not null references public.tournaments,
  player_one_id uuid, player_two_id uuid, player_one_score integer, player_two_score integer,
  winner_id uuid, status text, reported_by uuid, scheduled_at timestamptz, updated_at timestamptz
);
create table public.tournament_results (
  tournament_id uuid not null references public.tournaments, player_id uuid not null,
  points integer, wins integer, losses integer, score_for integer, score_against integer,
  primary key (tournament_id,player_id)
);
grant select,insert,update,delete on public.matches, public.tournament_results to authenticated;
insert into public.tournaments(id,game_type,status,capacity,platform_settings) values
 (fi(1),'backgammon','published',4,'{}'),(fi(2),'backgammon','published',4,'{}');
insert into public.plato_land_league_series values (fi(10),'official_backgammon',7,'planned',null,null);
insert into private.p02_registration_config(tournament_id,series_id,rules,roster_locked_at) values (
  fi(1),fi(10),
  '{"schema_version":1,"rules_revision":1,"game_code":"backgammon","format":"groups_knockout","capacity_unit":"players","seeding":"ranked","knockout":{"third_place":true,"allow_bye":false,"score":{"min":0,"max":7,"winner_min":5,"loser_max":4,"allow_draw":false,"winner_method":"score","no_show":"manual_review"},"stage_scores":{}},"group":{"score":{"min":0,"max":7,"winner_min":5,"loser_max":4,"allow_draw":false,"winner_method":"score","no_show":"double_no_show"},"unresolved_tie":"hold","size":4,"legs":1,"qualifiers":2,"points":{"win":3,"draw":0,"loss":0},"tie_breakers":["head_to_head"]}}',
  now()
);
insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type,status)
select fi(n+20),fi(1),fi(n),'P'||n,'individual','approved' from generate_series(3,6) n;
