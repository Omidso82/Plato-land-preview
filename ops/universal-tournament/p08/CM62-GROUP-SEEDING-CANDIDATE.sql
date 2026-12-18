-- CM62: isolated candidate, not an automatic production migration.
begin;
create table private.p09_group_seeding (
 tournament_id uuid not null references public.tournaments(id),
 revision int not null check(revision>0),
 metric text not null check(metric in ('win_rate','wins','games')),
 stats jsonb not null check(jsonb_typeof(stats)='array'),
 ordered_player_ids jsonb not null check(jsonb_typeof(ordered_player_ids)='array'),
 recorded_by uuid not null,
 recorded_at timestamptz not null default clock_timestamp(),
 primary key(tournament_id,revision)
);
alter table private.p09_group_seeding enable row level security;
revoke all on private.p09_group_seeding from public,anon,authenticated,service_role,p08_ir_service;
create function private.p09_read_group_seeding(p_tournament uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not coalesce(private.can_manage_tournament_section(p_tournament,'groups'),false)
    or not exists(select from private.p02_registration_config c where c.tournament_id=p_tournament
       and c.rules->>'format'='groups_knockout' and c.rules->>'seeding'='ranked') then
   raise exception 'Seeding permission required' using errcode='42501';
 end if;
 return (select jsonb_build_object('revision',revision,'metric',metric,'stats',stats,'orderedPlayerIds',ordered_player_ids)
    from private.p09_group_seeding where tournament_id=p_tournament order by revision desc limit 1);
end $$;
create function private.p09_save_group_seeding(p_tournament uuid,p_expected int,p_metric text,p_stats jsonb,p_order jsonb)
returns int language plpgsql security definer set search_path='' as $$
declare current_revision int; n int; row_data record;
begin
 if auth.uid() is null or not coalesce(private.has_role(array['owner']),false)
    or not coalesce(private.can_manage_tournament_section(p_tournament,'groups'),false) then
   raise exception 'Owner permission required' using errcode='42501';
 end if;
 perform 1 from public.tournaments t join private.p02_registration_config c on c.tournament_id=t.id
 where t.id=p_tournament and t.status='published' and not t.registration_open and c.roster_locked_at is not null
   and c.rules->>'format'='groups_knockout' and c.rules->>'seeding'='ranked' for update of t;
 if not found or exists(select from private.p03_group_stage where tournament_id=p_tournament)
    or exists(select from public.tournament_knockout_draws where tournament_id=p_tournament)
    or exists(select from public.matches where tournament_id=p_tournament) then
   raise exception 'Seeding requires locked roster before official draw' using errcode='55000';
 end if;
 select coalesce(max(revision),0) into current_revision from private.p09_group_seeding where tournament_id=p_tournament;
 if p_expected is distinct from current_revision then raise exception 'Stale seeding revision' using errcode='40001'; end if;
 if p_metric is null or p_metric not in ('win_rate','wins','games')
   or jsonb_typeof(p_stats) is distinct from 'array' or jsonb_typeof(p_order) is distinct from 'array' then
   raise exception 'Invalid seeding payload' using errcode='22023';
 end if;
 n:=jsonb_array_length(p_stats);
 if n<2 or n>128 or jsonb_array_length(p_order)<>n then raise exception 'Invalid roster length' using errcode='22023'; end if;
 for row_data in select value as v from jsonb_array_elements(p_stats) loop
   if jsonb_typeof(row_data.v) is distinct from 'object'
      or jsonb_typeof(row_data.v->'player_id') is distinct from 'string'
      or not (row_data.v ? 'games_played' and row_data.v ? 'games_won')
      or ((row_data.v->'games_played'='null'::jsonb) is distinct from (row_data.v->'games_won'='null'::jsonb)) then
     raise exception 'Invalid seed statistics' using errcode='22023';
   end if;
   if row_data.v->'games_played'<>'null'::jsonb then
     if jsonb_typeof(row_data.v->'games_played') is distinct from 'number'
        or jsonb_typeof(row_data.v->'games_won') is distinct from 'number'
        or (row_data.v->>'games_played') !~ '^[0-9]{1,10}$'
        or (row_data.v->>'games_won') !~ '^[0-9]{1,10}$'
        or (row_data.v->>'games_played')::numeric>1000000000
        or (row_data.v->>'games_won')::numeric>(row_data.v->>'games_played')::numeric then
       raise exception 'Invalid seed statistics' using errcode='22023';
     end if;
   end if;
 end loop;
 if (select count(distinct value->>'player_id') from jsonb_array_elements(p_stats))<>n
    or (select count(distinct value) from jsonb_array_elements_text(p_order))<>n
    or (select count(*) from public.registrations where tournament_id=p_tournament and status in ('approved','registered') and not is_reserve)<>n
    or exists(select from jsonb_array_elements(p_stats) a where not exists(
      select from public.registrations r where r.tournament_id=p_tournament and r.status in ('approved','registered') and not r.is_reserve
        and r.player_id::text=a->>'player_id'))
    or exists(select from jsonb_array_elements_text(p_order) o where not exists(
      select from jsonb_array_elements(p_stats) a where a->>'player_id'=o)) then
   raise exception 'Seeding does not match official main roster' using errcode='22023';
 end if;
 insert into private.p09_group_seeding(tournament_id,revision,metric,stats,ordered_player_ids,recorded_by)
 values(p_tournament,current_revision+1,p_metric,
   (select jsonb_agg(jsonb_build_object('player_id',a->>'player_id','games_played',a->'games_played','games_won',a->'games_won'))
    from jsonb_array_elements(p_stats) a),p_order,auth.uid());
 return current_revision+1;
end $$;
revoke all on function private.p09_read_group_seeding(uuid),private.p09_save_group_seeding(uuid,int,text,jsonb,jsonb) from public,anon,authenticated,service_role;
grant execute on function private.p09_read_group_seeding(uuid),private.p09_save_group_seeding(uuid,int,text,jsonb,jsonb) to p08_ir_service;
commit;
