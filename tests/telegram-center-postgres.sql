-- Disposable CI database only; synthetic records, no production data.
create role anon; create role authenticated; create role service_role;
create role p08_ir_service nologin nobypassrls;
create schema auth; create schema private; create schema rewards;
grant usage on schema auth,private to p08_ir_service,authenticated;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create function private.has_role(text[]) returns boolean language sql stable as $$select auth.uid()='11111111-1111-1111-1111-111111111111'::uuid$$;
create table public.tournaments(id uuid primary key,title text,game_type text,description text,rules text,prize_details jsonb,capacity integer,registration_open boolean,status text,registration_starts_at timestamptz,registration_ends_at timestamptz,starts_at timestamptz);
create function private.is_tournament_public(uuid) returns boolean language sql stable as $$select exists(select from public.tournaments where id=$1 and status<>'draft')$$;
create table private.p07_question(tournament_id uuid,status text);
create table private.p06_delivery(tournament_id uuid,revision int,template text,part int,destination text,state text,created_at timestamptz);
create table public.site_news(id uuid,title text,summary text,body text,image_url text,status text,publish_at timestamptz,expires_at timestamptz,published_at timestamptz);
create table public.plato_land_active_ids_reports(archive_date text,plato_ids text[]);
create table public.plato_land_series3_telegram_delivery_history(destination text,status text,created_at timestamptz);
create table public.plato_land_series4_telegram_delivery_history(destination text,status text,created_at timestamptz);
create table public.plato_id_scanner_telegram_deliveries(destination_key text,delivery_status text,created_at timestamptz);
create table rewards.players(id uuid,status text,created_at timestamptz default now());
create function rewards.cm154_members() returns table(member_id uuid,display_name text,plato_id text) language sql stable as $$select id,'Fixture Player'::text,'Fixture_123'::text from rewards.players where status='active'$$;
create table rewards.activity_events(id uuid,player_id uuid,status text,event_type text,activity_date date);
create table rewards.point_transactions(id uuid,player_id uuid,event_id uuid,delta_earned bigint,created_at timestamptz,reason text);
create table rewards.cm113_event_details(event_id uuid,public_title text);
create table rewards.referrals_cm154(requested_at timestamptz,award_transaction_id uuid);
create table rewards.scanner_activity_receipts(activity_date date,status text,normalized_ids text[],result jsonb);
create table rewards.persian_calendar(archive_date text,gregorian_date date);
create table rewards.reward_requests(delivered_at timestamptz);
create table rewards.reward_catalog(id uuid,name text,description text,points_required bigint,enabled boolean,starts_at timestamptz,ends_at timestamptz,unit_cost numeric);
insert into public.tournaments(id,title,status) values('22222222-2222-2222-2222-222222222222','Public Cup','published'),('33333333-3333-3333-3333-333333333333','PRIVATE DRAFT','draft');
insert into public.site_news values('44444444-4444-4444-4444-444444444444','Public news','Summary','Body',null,'published',null,null,now()),('55555555-5555-5555-5555-555555555555','PRIVATE DRAFT','Summary','Body',null,'draft',null,null,now());
insert into rewards.reward_catalog values('66666666-6666-6666-6666-666666666666','Prize','Description',50,true,null,null,123456);
\ir ../supabase/migrations/20261226125000_telegram_center_reporting.sql
\ir ../supabase/migrations/20261228160000_telegram_center_club_reports.sql
insert into rewards.players(id,status) values('11111111-1111-1111-1111-111111111111','active');
insert into rewards.activity_events values('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111','eligible','daily_activity','2025-01-05');
insert into rewards.point_transactions values('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb','11111111-1111-1111-1111-111111111111','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',10,'2025-01-06 07:00:00+03:30','Daily activity award');
insert into rewards.activity_events values('cccccccc-cccc-cccc-cccc-cccccccccccc','11111111-1111-1111-1111-111111111111','eligible','challenge_award','2025-01-05'),('dddddddd-dddd-dddd-dddd-dddddddddddd','11111111-1111-1111-1111-111111111111','eligible','challenge_award','2025-01-05');
insert into rewards.cm113_event_details values('cccccccc-cccc-cccc-cccc-cccccccccccc','Sample A'),('dddddddd-dddd-dddd-dddd-dddddddddddd','Sample B');
insert into rewards.point_transactions values('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee','11111111-1111-1111-1111-111111111111','cccccccc-cccc-cccc-cccc-cccccccccccc',5,'2025-01-05 13:00:00+03:30','challenge_award'),('ffffffff-ffff-ffff-ffff-ffffffffffff','11111111-1111-1111-1111-111111111111','dddddddd-dddd-dddd-dddd-dddddddddddd',5,'2025-01-05 13:00:00+03:30','challenge_award');
insert into rewards.scanner_activity_receipts values('2025-01-05','processed',array['ABC','abc'],'{"duplicate":1,"review":0}');

do $$begin
 if has_function_privilege('authenticated','private.telegram_center_club_source(text)','EXECUTE') or has_function_privilege('authenticated','private.telegram_center_source(text,text)','EXECUTE') or has_table_privilege('authenticated','private.telegram_center_delivery','SELECT') then raise exception 'browser role access';end if;
end$$;
set role p08_ir_service;
select set_config('request.jwt.claim.sub','77777777-7777-7777-7777-777777777777',false);
do $$begin
 begin perform private.telegram_center_club_source('2025-01-05:2025-01-05:1:0');raise exception 'non-owner club read accepted';exception when insufficient_privilege then null;end;
 begin perform private.telegram_center_source('catalog','');raise exception 'non-owner read accepted';exception when insufficient_privilege then null;end;
 begin insert into private.telegram_center_delivery(template,selector,digest,part,destination,actor_id,state) values('club_activity','',repeat('a',64),0,'main_channel',auth.uid(),'reserved');raise exception 'non-owner insert accepted';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
do $$begin
 if private.telegram_center_source('catalog','')::text like '%PRIVATE DRAFT%' then raise exception 'draft in catalog';end if;
 if private.telegram_center_source('club_rewards','')::text like '%123456%' then raise exception 'cost leaked';end if;
 if private.telegram_center_source('registration','33333333-3333-3333-3333-333333333333') is not null then raise exception 'draft event exposed';end if;
 if private.telegram_center_source('news','55555555-5555-5555-5555-555555555555') is not null then raise exception 'draft news exposed';end if;
 perform private.telegram_center_source('history','');
 if (private.telegram_center_club_source('2025-01-05:2025-01-05:2047:1')#>>'{club,activity,points}')::int<>10 then raise exception 'event date lost';end if;
 if (private.telegram_center_club_source('2025-01-06:2025-01-06:2047:1')#>>'{club,activity,points}')::int<>0 then raise exception 'late posting double counted';end if;
 if (private.telegram_center_club_source('2025-01-06:2025-01-06:2047:1')#>>'{club,posting,0,points}')::int<>10 then raise exception 'posting date lost';end if;
 if (private.telegram_center_club_source('2025-01-05:2025-01-05:2047:1')#>>'{club,scan,unique}')::int<>1 then raise exception 'scanner dedup failed';end if;
 if jsonb_array_length(private.telegram_center_club_source('2025-01-05:2025-01-05:4:1:c'||md5('Sample A'))#>'{club,challenges}')<>1 then raise exception 'challenge filter failed';end if;
 if private.telegram_center_club_source('2025-01-05:2025-01-05:4:0')::text like '%Fixture_123%' then raise exception 'summary exposed names';end if;
 if private.telegram_center_club_source('2025-01-05:2025-01-05:4:1')::text not like '%Fixture_123%' then raise exception 'detail failed';end if;
 if private.telegram_center_club_source('2025-01-05:2025-01-05:2047:1')::text like '%11111111-1111%' then raise exception 'identity leaked';end if;
 begin perform private.telegram_center_club_source('2025-01-05:2025-12-31:1:0');raise exception 'oversize accepted';exception when invalid_parameter_value then null;end;
end$$;
insert into private.telegram_center_delivery(template,selector,digest,part,destination,actor_id,state) values('club_activity','',repeat('a',64),0,'main_channel',auth.uid(),'reserved');
insert into private.telegram_center_delivery(template,selector,digest,part,destination,actor_id,state) values('club_activity','',repeat('a',64),0,'main_channel',auth.uid(),'reserved') on conflict do nothing;
update private.telegram_center_delivery set state='sent' where template='club_activity' and selector='' and digest=repeat('a',64) and part=0 and destination='main_channel';
do $$declare n int;begin
 select count(*) into n from private.telegram_center_delivery where state='sent';if n<>1 then raise exception 'reservation/update failed';end if;
 update private.telegram_center_delivery set state='unconfirmed' where state='sent';get diagnostics n=row_count;if n<>0 then raise exception 'finished send changed';end if;
end$$;
reset role;


-- P07 candidate: owner-only closed ballot projection and non-destructive exclusion.
alter table private.p07_question add column id uuid primary key, add column closes_at timestamptz, add column spec jsonb;
create table public.profiles(id uuid primary key, display_name text, plato_id text);
create table private.p07_answer(question_id uuid,user_id uuid,answer jsonb);
create table private.p07_evaluation(question_id uuid);
create table private.p07_custom_key(question_id uuid,revision integer,answer text);
create table private.p07_prediction_rewards(tournament_id uuid,settings jsonb);
create function private.p08_prediction_visible(uuid) returns boolean language sql stable security definer set search_path='' as $$select private.is_tournament_public($1)$$;
\ir ../supabase/migrations/20261228210000_p07_closed_ballot_report.sql
insert into public.profiles values
('77777777-7777-7777-7777-777777777777','Real Fixture','real_fixture'),
('88888888-8888-8888-8888-888888888888','Synthetic Test','test_fixture');
insert into private.p07_question(tournament_id,status,id,closes_at,spec) values
('22222222-2222-2222-2222-222222222222','closed','99999999-9999-9999-9999-999999999991',now()-interval '1 hour','{"kind":"champion"}'),
('22222222-2222-2222-2222-222222222222','published','99999999-9999-9999-9999-999999999992',now()+interval '1 hour','{"kind":"champion"}'),
('22222222-2222-2222-2222-222222222222','draft','99999999-9999-9999-9999-999999999993',now()-interval '1 hour','{"kind":"champion"}');
insert into private.p07_answer values
('99999999-9999-9999-9999-999999999991','77777777-7777-7777-7777-777777777777','"A"'),
('99999999-9999-9999-9999-999999999991','88888888-8888-8888-8888-888888888888','"A"'),
('99999999-9999-9999-9999-999999999992','77777777-7777-7777-7777-777777777777','"secret_open"'),
('99999999-9999-9999-9999-999999999993','77777777-7777-7777-7777-777777777777','"secret_draft"');
insert into private.p07_prediction_rewards values('22222222-2222-2222-2222-222222222222','{"points":{"champion":1},"overrides":[],"minCorrectPercent":0,"showLeaderboard":false}');
do $$begin
 if has_function_privilege('authenticated','private.p07_closed_ballot_report(uuid)','EXECUTE') or has_function_privilege('anon','private.p07_closed_ballot_report(uuid)','EXECUTE') or has_function_privilege('authenticated','private.p07_exclude_test(uuid,text,text)','EXECUTE') then raise exception 'raw ballots available to browser role';end if;
end$$;
set role p08_ir_service;
select set_config('request.jwt.claim.sub','77777777-7777-7777-7777-777777777777',false);
do $$begin
 begin perform private.p07_closed_ballot_report('22222222-2222-2222-2222-222222222222');raise exception 'non-owner report accepted';exception when insufficient_privilege then null;end;
 begin perform private.p07_exclude_test('22222222-2222-2222-2222-222222222222','test_fixture','test');raise exception 'non-owner exclusion accepted';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
do $$declare report jsonb; rankings jsonb;begin
 report:=private.p07_closed_ballot_report('22222222-2222-2222-2222-222222222222');
 if jsonb_array_length(report)<>2 or report::text like '%secret_%' then raise exception 'closed-only projection failed';end if;
 perform private.p07_exclude_test('22222222-2222-2222-2222-222222222222','test_fixture','Synthetic account');
 report:=private.p07_closed_ballot_report('22222222-2222-2222-2222-222222222222');
 if jsonb_array_length(report)<>1 or report::text like '%test_fixture%' then raise exception 'test exclusion failed';end if;
 rankings:=private.p07_prediction_standings('22222222-2222-2222-2222-222222222222','{"99999999-9999-9999-9999-999999999991":"A"}');
 if jsonb_array_length(rankings->'rows')<>1 or rankings::text like '%test_fixture%' then raise exception 'standings exclusion failed';end if;
end$$;
reset role;
do $$begin
 if (select count(*) from private.p07_answer)<>4 then raise exception 'answer deleted';end if;
 if (select count(*) from private.p07_test_exclusion)<>1 then raise exception 'audit missing';end if;
end$$;

-- Final results publication is a distinct, revocable, exact-version approval.
do $$begin
 if has_function_privilege('authenticated','private.p07_set_final_publication(uuid,jsonb,text,boolean)','EXECUTE') or has_table_privilege('p08_ir_service','private.p07_final_publication','INSERT') then raise exception 'publication ACL unsafe';end if;
end$$;
set role p08_ir_service;
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
do $$begin
 if private.p07_set_final_publication('22222222-2222-2222-2222-222222222222','{}',repeat('a',64),true) then raise exception 'early publication accepted';end if;
end$$;
reset role;
update public.tournaments set status='completed' where id='22222222-2222-2222-2222-222222222222';
update private.p07_question set status='closed',closes_at=now()-interval '1 minute' where id='99999999-9999-9999-9999-999999999992';
set role p08_ir_service;
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
do $$declare d text; official jsonb:='{"99999999-9999-9999-9999-999999999991":"A","99999999-9999-9999-9999-999999999992":"B"}';begin
 d:=private.p07_prediction_standings('22222222-2222-2222-2222-222222222222',official)->>'finalDigest';
 if d is null then raise exception 'final fingerprint missing';end if;
 if private.p07_set_final_publication('22222222-2222-2222-2222-222222222222',official,repeat('a',64),true) then raise exception 'stale approval accepted';end if;
 if not private.p07_set_final_publication('22222222-2222-2222-2222-222222222222',official,d,true) then raise exception 'valid final publication rejected';end if;
 if not private.p07_set_final_publication('22222222-2222-2222-2222-222222222222',official,d,true) then raise exception 'idempotency failed';end if;
end$$;
select set_config('request.jwt.claim.sub','',false);
do $$declare official jsonb:='{"99999999-9999-9999-9999-999999999991":"A","99999999-9999-9999-9999-999999999992":"B"}'; r jsonb;begin
 r:=private.p07_prediction_standings('22222222-2222-2222-2222-222222222222',official);
 if r->>'finalPublic'<>'true' or jsonb_array_length(r->'rows')<>1 or r->>'finalDigest' is not null or r::text like '%test_fixture%' then raise exception 'public final projection failed';end if;
 r:=private.p07_prediction_standings('22222222-2222-2222-2222-222222222222',official||'{"99999999-9999-9999-9999-999999999991":"C"}');
 if r->>'finalPublic'<>'false' or jsonb_array_length(r->'rows')<>0 then raise exception 'stale final still public';end if;
 begin perform private.p07_set_final_publication('22222222-2222-2222-2222-222222222222',official,null,false);raise exception 'non-owner revoke accepted';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
select private.p07_set_final_publication('22222222-2222-2222-2222-222222222222','{}',null,false);
reset role;
do $$begin
 if (select count(*) from private.p07_final_publication)<>2 then raise exception 'publication audit or idempotency failed';end if;
 if (select settings->>'showLeaderboard' from private.p07_prediction_rewards limit 1)<>'false' then raise exception 'locked rules changed';end if;
end$$;
