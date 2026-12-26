\set ON_ERROR_STOP on
create role anon;
create role authenticated;
create role service_role;
create role p08_ir_service;
create schema auth;
create schema private;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('fixture.uid',true),'')::uuid $$;
create function private.has_role(text[]) returns boolean language sql stable as $$ select current_setting('fixture.role',true)=any($1) $$;
create table public.site_games(id uuid primary key default gen_random_uuid(),slug text unique not null,name text not null,is_mixed boolean not null default false,sort_order integer not null default 0,enabled boolean not null default true);
create table private.p02_league_game(league_code text primary key, game_code text unique not null check(game_code ~ '^[a-z][a-z0-9_]{0,31}$'),game_label text not null, game_aliases text[] not null default '{}',suspension_source_min integer generated always as (case when game_code='backgammon' then 3 else 1 end) stored,suspension_next_series integer generated always as (2) stored,check(league_code='official_'||game_code));
create table public.plato_land_temp_game_types(game_key text primary key,label text not null,icon text,sort_order integer,is_active boolean,updated_at timestamptz default now());
insert into private.p02_league_game(league_code,game_code,game_label,game_aliases) values('official_backgammon','backgammon','تخته‌نرد','{}');
insert into public.site_games(slug,name) values ('carrom','کاروم');
insert into public.site_games(slug,name,is_mixed) values ('mixed-games','ترکیبی',true);
\ir ../ops/universal-tournament/p08/CM-CATALOG-SYNC-CANDIDATE.sql
do $$ begin
 if not exists(select from private.p02_league_game where game_code='carrom' and game_label='کاروم' and suspension_source_min=1 and suspension_next_series=2) then raise exception 'carrom backfill missing'; end if;
 if exists(select from private.p02_league_game where game_code='mixed_games') then raise exception 'mixed game registered as single game'; end if;
 if not exists(select from private.p02_league_game where game_code='backgammon' and suspension_source_min=3) then raise exception 'legacy policy changed'; end if;
 if has_function_privilege('authenticated','private.p02_sync_site_game(uuid)','execute')
    or has_table_privilege('authenticated','private.p02_site_game_link','select') then raise exception 'private permissions leaked'; end if;
end $$;
grant usage on schema auth,private to authenticated;
grant insert,update,select on public.site_games to authenticated;
set role authenticated;
select set_config('fixture.uid','00000000-0000-0000-0000-000000000001',false),set_config('fixture.role','owner',false);
insert into public.site_games(slug,name) values('future-game','بازی جدید');
update public.site_games set slug='renamed-game',name='نام تازه' where slug='future-game';
select set_config('fixture.role','player',false);
do $$ begin
 begin
 insert into public.site_games(slug,name) values('forbidden-game','غیرمجاز');
 raise exception 'unauthorized catalog sync succeeded';
 exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if (select count(*) from private.p02_league_game where game_code='future_game' and game_label='نام تازه' and 'بازی جدید'=any(game_aliases))<>1 then raise exception 'stable identity or alias missing'; end if;
 if exists(select from private.p02_league_game where game_code in ('renamed_game','forbidden_game')) then raise exception 'unexpected mapping'; end if;
 if not exists(select from public.plato_land_temp_game_types where game_key='future_game' and label='نام تازه') then raise exception 'player catalog missing'; end if;
end $$;
select 'CATALOG_SYNC_PASS' as result;
