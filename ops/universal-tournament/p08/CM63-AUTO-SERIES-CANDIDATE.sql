-- CM63: owner-only automatic official series allocation. Candidate, not a production migration.
begin;
create table private.p10_series_history_floor (
 game_code text not null references private.p02_league_game(game_code),
 format text not null check (format in ('groups_knockout','knockout_only')),
 technical_floor integer not null check (technical_floor>=0),
 display_floor integer not null check (display_floor between 0 and technical_floor),
 evidence text not null,
 primary key(game_code,format)
);
-- Verified historical inventory from CM50/CM63: backgammon group series 1–4;
-- completed legacy Mench individual knockout series 1 (not linked in P02).
-- The unpublished-to-registration legacy football announcement is NOT counted.
insert into private.p10_series_history_floor values
 ('backgammon','groups_knockout',4,4,'CM63: confirmed historical group series 1–4'),
 ('mench','knockout_only',1,1,'CM63: completed legacy individual knockout series 1');
alter table private.p10_series_history_floor enable row level security;
revoke all on private.p10_series_history_floor from public,anon,authenticated,service_role,p08_ir_service;

create table private.p10_series_display (
 tournament_id uuid primary key references private.p02_registration_config(tournament_id),
 game_code text not null references private.p02_league_game(game_code),
 format text not null check (format in ('groups_knockout','knockout_only')),
 technical_number integer not null check (technical_number>0),
 display_number integer not null check (display_number>0),
 assigned_at timestamptz not null default clock_timestamp(),
 unique(game_code,technical_number),
 unique(game_code,format,display_number)
);
alter table private.p10_series_display enable row level security;
revoke all on private.p10_series_display from public,anon,authenticated,service_role,p08_ir_service;

-- Allocate under the game row lock, in the same transaction as the draft/config.
-- Do not advance past an unstarted or cancelled managed event until an explicit
-- cancellation/parallel-series policy has been approved. No mutation of history.
create function private.p10_activate_auto_series(p_tournament_id uuid,p_rules jsonb,p_expected_series_id uuid default null)
returns integer language plpgsql security definer set search_path='' as $$
declare
 mapping private.p02_league_game%rowtype;
 fmt text:=p_rules->>'format';
 floor_n integer;
 next_n integer;
 display_n integer;
 sid uuid;
 candidate record;
begin
 if auth.uid() is null or not coalesce(private.has_role(array['owner']::text[]),false) then
   raise exception 'Owner required' using errcode='42501';
 end if;
 if not coalesce(private.p02_rules_valid(p_rules),false) then
   raise exception 'Invalid rules' using errcode='22023';
 end if;
 select * into mapping from private.p02_league_game where game_code=p_rules->>'game_code' for update;
 if not found then raise exception 'Game not approved' using errcode='22023';end if;
 -- Existing explicit P02 opt-in remains the final draft/rules/identity authority.
 if exists(select from private.p02_registration_config c join public.tournaments t on t.id=c.tournament_id
   where c.rules->>'game_code'=mapping.game_code and t.status not in ('ongoing','completed')) then
   raise exception 'P10_PREVIOUS_NOT_STARTED' using errcode='55000';
 end if;
 select coalesce(max(technical_floor),0) into floor_n from private.p10_series_history_floor where game_code=mapping.game_code;
 -- A historical legacy inventory link for any non-backgammon game must be
 -- reconciled before allocation: no assumptions about its format or numbers.
 if mapping.game_code<>'backgammon' and exists(
   select from private.p02_legacy_tournament_link l join private.p02_external_series s on s.id=l.external_series_id
   where s.league_code=mapping.league_code) then
   raise exception 'P10_HISTORY_RECONCILIATION_REQUIRED' using errcode='55000';
 end if;
 if mapping.game_code='backgammon' then
   if exists(select from public.plato_land_league_series where league_code=mapping.league_code and series_number>floor_n and lifecycle_status='cancelled') then
     raise exception 'P10_CANCELLED_SERIES_REQUIRES_POLICY' using errcode='55000';
   end if;
   select greatest(floor_n,coalesce(max(s.series_number) filter(where s.lifecycle_status<>'planned'
     or s.registration_source_table is not null or exists(select from private.p02_registration_config c where c.series_id=s.id)
     or exists(select from private.p02_legacy_tournament_link l where l.series_id=s.id)),0))+1
   into next_n from public.plato_land_league_series s where s.league_code=mapping.league_code;
   if exists(select from public.plato_land_league_series s where s.league_code=mapping.league_code and s.series_number>floor_n and s.series_number<next_n and s.lifecycle_status='planned'
     and s.registration_source_table is null and not exists(select from private.p02_registration_config c where c.series_id=s.id)
     and not exists(select from private.p02_legacy_tournament_link l where l.series_id=s.id)) then
     raise exception 'P10_SERIES_GAP' using errcode='55000';
   end if;
   select s.id,s.lifecycle_status,s.registration_source_table,s.registration_source_key into candidate
     from public.plato_land_league_series s where s.league_code=mapping.league_code and s.series_number=next_n for update;
   if found then
     if candidate.lifecycle_status<>'planned' or candidate.registration_source_table is not null or candidate.registration_source_key is not null
       or exists(select from private.p02_registration_config c where c.series_id=candidate.id)
       or exists(select from private.p02_legacy_tournament_link l where l.series_id=candidate.id) then
       raise exception 'Series already bound' using errcode='55000';
     end if;
     sid:=candidate.id;
   elsif exists(select from public.plato_land_league_series s where s.league_code=mapping.league_code and s.series_number>next_n) then
     raise exception 'P10_SERIES_GAP' using errcode='55000';
   elsif p_expected_series_id is null then
     insert into public.plato_land_league_series(league_code,series_number,series_name,lifecycle_status,registration_status,created_by)
     values(mapping.league_code,next_n,mapping.game_label||' - '||next_n,'planned','not_open',auth.uid()) returning id into sid;
   end if;
 else
   if exists(select from private.p02_external_series where league_code=mapping.league_code and series_number>floor_n and lifecycle_status='cancelled') then
     raise exception 'P10_CANCELLED_SERIES_REQUIRES_POLICY' using errcode='55000';
   end if;
   select greatest(floor_n,coalesce(max(s.series_number) filter(where s.lifecycle_status<>'planned'
       or exists(select from private.p02_registration_config c where c.external_series_id=s.id)),0))+1
   into next_n from private.p02_external_series s where s.league_code=mapping.league_code;
   if exists(select from private.p02_external_series s where s.league_code=mapping.league_code and s.series_number>floor_n and s.series_number<next_n and s.lifecycle_status='planned'
     and not exists(select from private.p02_registration_config c where c.external_series_id=s.id)) then
     raise exception 'P10_SERIES_GAP' using errcode='55000';
   end if;
   select s.id,s.lifecycle_status into candidate from private.p02_external_series s
     where s.league_code=mapping.league_code and s.series_number=next_n for update;
   if found then
     if candidate.lifecycle_status<>'planned' or exists(select from private.p02_registration_config c where c.external_series_id=candidate.id)
       or exists(select from private.p02_legacy_tournament_link l where l.external_series_id=candidate.id) then
       raise exception 'Series already bound' using errcode='55000';
     end if;
     sid:=candidate.id;
   elsif exists(select from private.p02_external_series s where s.league_code=mapping.league_code and s.series_number>next_n) then
     raise exception 'P10_SERIES_GAP' using errcode='55000';
   elsif p_expected_series_id is null then
     insert into private.p02_external_series(league_code,series_number,series_name,lifecycle_status)
     values(mapping.league_code,next_n,mapping.game_label||' - '||next_n,'planned') returning id into sid;
   end if;
 end if;
 if sid is null or (p_expected_series_id is not null and sid<>p_expected_series_id) then
   raise exception 'P10_SERIES_SELECTION_CHANGED' using errcode='55000';
 end if;
 -- Count every existing managed event including older events; they remain untouched.
 -- All newly allocated events have exactly one immutable display record.
 select greatest(
   coalesce((select display_floor from private.p10_series_history_floor where game_code=mapping.game_code and format=fmt),0)
     + (select count(*)::integer from private.p02_registration_config c where c.rules->>'game_code'=mapping.game_code
          and c.rules->>'format'=fmt),
   coalesce((select max(display_number) from private.p10_series_display where game_code=mapping.game_code and format=fmt),0)
 )+1 into display_n;
 perform public.p02_activate_registration(p_tournament_id,sid,p_rules);
 insert into private.p10_series_display(tournament_id,game_code,format,technical_number,display_number)
 values(p_tournament_id,mapping.game_code,fmt,next_n,display_n);
 return display_n;
end $$;
revoke all on function private.p10_activate_auto_series(uuid,jsonb,uuid) from public,anon,authenticated,service_role,p08_ir_service;
grant execute on function private.p10_activate_auto_series(uuid,jsonb,uuid) to p08_ir_service;

-- Only the tournament's authorized management session may read the series label.
create function private.p10_read_display_series(p_tournament_id uuid)
returns integer language sql stable security definer set search_path='' as $$
 select d.display_number from private.p10_series_display d
 where d.tournament_id=p_tournament_id and auth.uid() is not null
  and exists(select from unnest(array['registrations','groups','schedule','results']::text[]) p
       where private.can_manage_tournament_section(p_tournament_id,p))
$$;
revoke all on function private.p10_read_display_series(uuid) from public,anon,authenticated,service_role,p08_ir_service;
grant execute on function private.p10_read_display_series(uuid) to p08_ir_service;
commit;
