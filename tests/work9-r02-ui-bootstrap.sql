\set ON_ERROR_STOP on
create table public.profiles(
 id uuid primary key references auth.users(id) on delete cascade,
 display_name text not null,
 plato_id text not null,
 avatar_url text,
 updated_at timestamptz not null default now()
);
create table public.user_roles(user_id uuid primary key references auth.users(id) on delete cascade,role text not null);
create table public.tournaments(
 id uuid primary key,title text not null,game_type text not null,series_name text,
 description text,rules text,status text not null,registration_open boolean not null default false,
 capacity integer,prize_details jsonb,registration_starts_at timestamptz,registration_ends_at timestamptz,
 starts_at timestamptz,completed_at timestamptz,platform_settings jsonb not null default '{}',
 created_by uuid references auth.users(id),created_at timestamptz not null default now(),updated_at timestamptz not null default now()
);
create table public.registrations(
 id uuid primary key default gen_random_uuid(),tournament_id uuid not null references public.tournaments(id),
 player_id uuid not null references auth.users(id),status text not null default 'pending',
 registration_type text not null default 'individual',is_reserve boolean not null default false,
 reserve_position integer,slot_count integer not null default 1,display_name text not null,plato_id text not null,
 team_name text,created_at timestamptz not null default now(),rules_text text not null,
 evidence_path text,extracted_data jsonb not null default '{}',plato_id_normalized text generated always as(lower(btrim(plato_id))) stored
);
create unique index registrations_unique_plato on public.registrations(tournament_id,plato_id_normalized);
create table public.registration_evidence(registration_id uuid primary key references public.registrations(id) on delete cascade,storage_path text not null);
create table public.registration_members(registration_id uuid not null references public.registrations(id) on delete cascade,display_name text not null,plato_id text not null,is_captain boolean not null default false);
create table public.site_settings(key text primary key,value jsonb not null default '{}',updated_by uuid,updated_at timestamptz default now());
create table public.site_announcements(id text primary key,title text,video_path text,enabled boolean default false,updated_at timestamptz);
create table public.tournament_manager_access(tournament_id uuid,user_id uuid,permissions_configured boolean default false);
create table public.tournament_manager_section_permissions(tournament_id uuid,user_id uuid,permission_key text);
create table public.plato_land_prediction_campaigns(
 id uuid primary key,event_key text not null,title text not null,description text not null default '',campaign_type text not null default 'champion',
 status text not null,is_open boolean not null,opens_at timestamptz,closes_at timestamptz,questions jsonb not null default '[]',
 prize_rules jsonb not null default '{}',public_config jsonb not null default '{}'
);
create table public.plato_land_prediction_entries(
 id uuid primary key default gen_random_uuid(),campaign_id uuid not null references public.plato_land_prediction_campaigns(id),
 voter_plato_id text not null,voter_plato_id_normalized text not null,response jsonb not null,created_at timestamptz not null default now(),
 constraint prediction_entry_one_per_plato unique(campaign_id,voter_plato_id_normalized)
);
grant all on public.plato_land_prediction_campaigns,public.plato_land_prediction_entries to service_role;

alter table public.profiles enable row level security;
alter table public.user_roles enable row level security;
alter table public.tournaments enable row level security;
alter table public.registrations enable row level security;
grant usage on schema public to anon,authenticated;
grant select,insert,update on public.profiles to authenticated;
grant select on public.user_roles to authenticated;
grant select on public.tournaments to anon,authenticated;
grant select on public.registrations to authenticated;
grant select on public.registration_evidence,public.registration_members,public.tournament_manager_access,public.tournament_manager_section_permissions to authenticated;
grant select,insert,update on public.site_settings,public.site_announcements to authenticated;
grant all on all tables in schema public to service_role;
grant usage,select on all sequences in schema public to service_role;
create policy profile_self on public.profiles for all to authenticated using(id=auth.uid()) with check(id=auth.uid());
create policy role_self on public.user_roles for select to authenticated using(user_id=auth.uid());
create policy public_published_tournament on public.tournaments for select to anon,authenticated using(status='published');
create policy owner_tournament_read on public.tournaments for select to authenticated using(exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role in('owner','مالک کل')));
create policy own_or_owner_registration_read on public.registrations for select to authenticated using(player_id=auth.uid() or exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role in('owner','مالک کل')));
create policy owner_registration_evidence_read on public.registration_evidence for select to authenticated using(exists(select 1 from public.registrations rg join public.user_roles r on r.user_id=auth.uid() where rg.id=registration_id and r.role in('owner','مالک کل')));
create policy owner_registration_members_read on public.registration_members for select to authenticated using(exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role in('owner','مالک کل')));
create policy owner_access_read on public.tournament_manager_access for select to authenticated using(user_id=auth.uid() or exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role in('owner','مالک کل')));
create policy owner_permission_read on public.tournament_manager_section_permissions for select to authenticated using(user_id=auth.uid() or exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role in('owner','مالک کل')));
create policy owner_settings_read on public.site_settings for select to authenticated using(exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role in('owner','مالک کل')));
create policy owner_announcement_read on public.site_announcements for select to authenticated using(exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role in('owner','مالک کل')));

create or replace function public.current_user_role() returns text language sql stable security definer set search_path=public,pg_temp as $$
 select role from public.user_roles where user_id=auth.uid() limit 1
$$;
grant execute on function public.current_user_role() to anon,authenticated;
create or replace function public.submit_tournament_registration(
 p_tournament_id uuid,p_evidence_path text,p_extracted_data jsonb,p_display_name text,p_plato_id text,
 p_rules_text text,p_registration_type text,p_team_name text,p_members jsonb
) returns uuid language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare u uuid:=auth.uid(); t public.tournaments%rowtype; profile_id text; new_id uuid;
begin
 if u is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select * into t from public.tournaments where id=p_tournament_id;
 if t.id is null or t.status<>'published' or not t.registration_open then raise exception 'Registration is closed'; end if;
 if t.registration_starts_at is not null and now()<t.registration_starts_at then raise exception 'Registration has not opened'; end if;
 if t.registration_ends_at is not null and now()>=t.registration_ends_at then raise exception 'Registration has closed'; end if;
 select plato_id into profile_id from public.profiles where id=u;
 if lower(btrim(profile_id))<>lower(btrim(p_plato_id)) then raise exception 'Plato ID does not match profile'; end if;
 if p_rules_text is distinct from t.rules then raise exception 'Rules version does not match'; end if;
 insert into public.registrations(tournament_id,player_id,status,registration_type,display_name,plato_id,team_name,rules_text,evidence_path,extracted_data)
 values(p_tournament_id,u,'pending',p_registration_type,p_display_name,p_plato_id,p_team_name,p_rules_text,p_evidence_path,p_extracted_data) returning id into new_id;
 return new_id;
exception when unique_violation then raise exception 'قبلاً در این مسابقه ثبت‌نام کرده‌اند';
end $$;
grant execute on function public.submit_tournament_registration(uuid,text,jsonb,text,text,text,text,text,jsonb) to authenticated;
create or replace function public.review_tournament_registration(p_registration_id uuid,p_approved boolean) returns boolean language plpgsql security definer set search_path=public,auth,pg_temp as $$
begin
 if not exists(select 1 from public.user_roles where user_id=auth.uid() and role in('owner','مالک کل')) then raise exception 'Owner access required' using errcode='42501'; end if;
 update public.registrations set status=case when p_approved then 'approved' else 'rejected' end where id=p_registration_id;
 return found;
end $$;
grant execute on function public.review_tournament_registration(uuid,boolean) to authenticated;
create or replace function public.plato_public_prediction_series_status(p_event_key text) returns jsonb language sql stable security definer set search_path=public,pg_temp as $$
 select jsonb_build_object('event_key',p_event_key,'lifecycle_status','active')
$$;
create or replace function public.series4_public_prediction_campaigns() returns setof public.plato_land_prediction_campaigns language sql stable security definer set search_path=public,pg_temp as $$
 select * from public.plato_land_prediction_campaigns where event_key='series4' and status='published'
$$;
grant execute on function public.plato_public_prediction_series_status(text) to anon,authenticated,service_role;
grant execute on function public.series4_public_prediction_campaigns() to anon,authenticated,service_role;
notify pgrst,'reload schema';
