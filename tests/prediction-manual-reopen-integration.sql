\set ON_ERROR_STOP on
begin;
create role anon;
create role authenticated;
create schema auth;
create schema private;
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('fixture.uid', true), '')::uuid
$$;
create function public.current_user_role() returns text language sql stable as $$
  select current_setting('fixture.role', true)
$$;
create function public.series4_public_features_status() returns boolean language sql stable as $$
  select current_setting('fixture.series4', true) = 'on'
$$;
create table public.plato_land_league_series (
  league_code text not null, series_number integer not null, lifecycle_status text not null,
  primary key (league_code, series_number)
);
create table public.plato_land_prediction_campaigns (
  id uuid primary key, event_key text not null, status text not null, is_open boolean not null,
  opens_at timestamptz, closes_at timestamptz, updated_at timestamptz not null default now(),
  questions jsonb not null default '[{"id":"q"}]', public_config jsonb not null default '{}'
);
create table public.plato_land_prediction_entries (
  campaign_id uuid references public.plato_land_prediction_campaigns(id),
  voter text, answer text, primary key (campaign_id, voter)
);
insert into public.plato_land_league_series values
  ('official_backgammon', 4, 'started'), ('official_backgammon', 5, 'started'),
  ('official_backgammon', 6, 'archived'), ('official_backgammon', 7, 'started');
insert into public.plato_land_prediction_campaigns (id,event_key,status,is_open,opens_at,closes_at,public_config) values
  ('00000000-0000-0000-0000-000000000001','series5','published',true,now()-interval '2 hours',now()-interval '1 hour','{}'),
  ('00000000-0000-0000-0000-000000000002','series5','closed',false,now()-interval '2 hours',now()+interval '1 hour','{}'),
  ('00000000-0000-0000-0000-000000000003','series5','closed',false,null,null,'{"result":{"status":"published"}}'),
  ('00000000-0000-0000-0000-000000000004','series6','closed',false,null,null,'{}'),
  ('00000000-0000-0000-0000-000000000005','series4','closed',false,null,null,'{}'),
  ('00000000-0000-0000-0000-000000000006','series5','archived',false,null,null,'{}'),
  ('00000000-0000-0000-0000-000000000007','series5','published',true,now()+interval '1 hour',now()+interval '2 hours','{}'),
  ('00000000-0000-0000-0000-000000000008','series5','draft',false,null,null,'{}'),
  ('00000000-0000-0000-0000-000000000009','series7','closed',false,null,null,'{}');
insert into public.plato_land_prediction_entries values ('00000000-0000-0000-0000-000000000001','old','original');
\ir ../supabase/migrations/20261204182959_plato_prediction_series_guards.sql
\ir ../supabase/migrations/20261204182949_plato_prediction_series4_gate_scope.sql
create trigger campaign_guard before insert or update on public.plato_land_prediction_campaigns
  for each row execute function private.plato_prediction_archive_guard();
create trigger entry_guard before insert on public.plato_land_prediction_entries
  for each row execute function private.plato_prediction_archive_guard();
create trigger series4_guard before insert or update on public.plato_land_prediction_campaigns
  for each row execute function private.series4_gate_prediction_campaign();
\ir ../supabase/migrations/20261215010000_prediction_manual_reopen.sql
create function public.expect_reopen_failure(n integer, series text, deadline timestamptz, code text,
  expected timestamptz default now()) returns void language plpgsql as $$
begin
  perform public.plato_owner_reopen_prediction(
    ('00000000-0000-0000-0000-' || lpad(n::text,12,'0'))::uuid, series, expected, deadline);
  raise exception 'Unexpected success';
exception when others then
  if sqlstate <> code then raise; end if;
end;
$$;
set local role anon;
select public.expect_reopen_failure(1,'series5',now()+interval '1 hour','42501');
reset role;
set local role authenticated;
select public.expect_reopen_failure(1,'series5',now()+interval '1 hour','42501');
select set_config('fixture.uid','10000000-0000-0000-0000-000000000001',true);
select set_config('fixture.role','manager',true);
select public.expect_reopen_failure(1,'series5',now()+interval '1 hour','42501');
select set_config('fixture.role','owner',true);
select public.expect_reopen_failure(1,'series7',now()+interval '1 hour','55000');
select public.expect_reopen_failure(1,'series5',now()+interval '1 hour','55000',now()-interval '1 second');
select public.expect_reopen_failure(1,'series5',now()-interval '1 hour','22023');
select public.expect_reopen_failure(1,'series5','infinity','22023');
select public.expect_reopen_failure(3,'series5',now()+interval '1 hour','55000');
select public.expect_reopen_failure(4,'series6',now()+interval '1 hour','55000');
select public.expect_reopen_failure(5,'series4',now()+interval '1 hour','55000');
select public.expect_reopen_failure(6,'series5',now()+interval '1 hour','55000');
select public.expect_reopen_failure(7,'series5',now()+interval '1 hour','55000');
select public.expect_reopen_failure(8,'series5',now()+interval '1 hour','55000');
select public.plato_owner_reopen_prediction('00000000-0000-0000-0000-000000000001','series5',now(),now()+interval '1 hour');
select public.plato_owner_reopen_prediction('00000000-0000-0000-0000-000000000002','series5',now(),now()+interval '1 hour');
select set_config('fixture.series4','on',true);
select public.plato_owner_reopen_prediction('00000000-0000-0000-0000-000000000005','series4',now(),now()+interval '1 hour');
reset role;
insert into public.plato_land_prediction_entries values ('00000000-0000-0000-0000-000000000001','new','synthetic');
do $$
begin
  begin
    insert into public.plato_land_prediction_entries values ('00000000-0000-0000-0000-000000000001','old','overwrite');
    raise exception 'Duplicate prediction accepted';
  exception when unique_violation then null;
  end;
  if (select answer from public.plato_land_prediction_entries where voter='old') <> 'original'
     or not exists (select from public.plato_land_prediction_campaigns where id='00000000-0000-0000-0000-000000000001'
       and status='published' and is_open and questions='[{"id":"q"}]' and public_config='{}'
       and opens_at=now()-interval '2 hours' and closes_at=now()+interval '1 hour')
     or not exists (select from public.plato_land_prediction_campaigns where id='00000000-0000-0000-0000-000000000009'
       and status='closed' and not is_open and closes_at is null and updated_at=now()) then
    raise exception 'Prediction data or unrelated campaign changed';
  end if;
end;
$$;
rollback;
