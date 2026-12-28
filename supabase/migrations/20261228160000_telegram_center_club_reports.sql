-- Issue 42: only Telegram report projection and existing delivery ledger allowlist.
begin;
alter table private.telegram_center_delivery drop constraint telegram_center_delivery_template_check;
alter table private.telegram_center_delivery add constraint telegram_center_delivery_template_check
 check(template in ('registration','predictions','prediction_results','active_ids','club_activity','club_rewards','club_report','news'));
create function private.telegram_center_club_source(selector text)
returns jsonb language plpgsql stable security definer set search_path='' as $club$
declare start_day date; end_day date; m integer; detailed boolean; result jsonb;
 today date := (now() at time zone 'Asia/Tehran')::date;
begin
 if not coalesce(private.has_role(array['owner']),false) then raise exception 'owner required' using errcode='42501';end if;
 if selector is null or selector !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}:[0-9]{4}-[0-9]{2}-[0-9]{2}:[1-9][0-9]{0,3}:[01]$' then raise exception 'invalid selector' using errcode='22023';end if;
 start_day:=split_part(selector,':',1)::date;end_day:=split_part(selector,':',2)::date;
 m:=split_part(selector,':',3)::integer;detailed:=split_part(selector,':',4)='1';
 if start_day < date '2025-01-01' or end_day>today or end_day<start_day or end_day-start_day>92 or m not between 1 and 2047 then raise exception 'invalid range' using errcode='22023';end if;
 with ledger as (
   select t.id,t.player_id,t.delta_earned,t.created_at,
      coalesce(e.activity_date,(t.created_at at time zone 'Asia/Tehran')::date) effective_date,
      (t.created_at at time zone 'Asia/Tehran')::date posted_date,
      coalesce(e.event_type, case when t.reason in ('profile_completion','tournament_registration','correction','manual_credit','manual_debit') then t.reason else 'other' end) kind,
      d.public_title
   from rewards.point_transactions t left join rewards.activity_events e on e.id=t.event_id
   left join rewards.cm113_event_details d on d.event_id=t.event_id
 ), period as (
   select * from ledger where effective_date between start_day and end_day
 ), posted as (
   select * from ledger where posted_date between start_day and end_day
 ), positive as (
   select player_id,sum(delta_earned) points from period where delta_earned>0 group by player_id
 ), scan as (
   select * from rewards.scanner_activity_receipts where activity_date between start_day and end_day
 ), reportgroups as (
   select kind,count(*) count,count(distinct player_id) players,sum(delta_earned) points from period group by kind
 ), postinggroups as (
   select kind,count(*) count,count(distinct player_id) players,sum(delta_earned) points from posted group by kind
 ), challengegroups as (
   select coalesce(public_title,'چالش ثبت‌شده') title,effective_date date,kind,count(*) count,count(distinct player_id) players,sum(delta_earned) points
   from period where kind='challenge_award' and delta_earned>0 group by 1,2,3
 ), competitiongroups as (
   select coalesce(public_title,'عنوان مستقل ثبت نشده') title,effective_date date,kind,count(*) count,count(distinct player_id) players,sum(delta_earned) points
   from period where kind in ('tournament_first_place','tournament_second_place','tournament_third_place') and delta_earned>0 group by 1,2,3
 )
 select jsonb_build_object('club',jsonb_build_object(
   'start',start_day,'end',end_day,'mask',m,'detail',detailed,'asOfToday',end_day=today,
   'activity',(select jsonb_build_object(
     'players',count(distinct player_id) filter(where kind='daily_activity' and delta_earned>0),
     'events',count(distinct (player_id,effective_date)) filter(where kind='daily_activity' and delta_earned>0),
     'points',coalesce(sum(delta_earned) filter(where kind='daily_activity'),0),
     'positive',coalesce(sum(delta_earned) filter(where delta_earned>0),0),
     'negative',coalesce(-sum(delta_earned) filter(where delta_earned<0),0),
     'net',coalesce(sum(delta_earned),0)) from period),
   'comparison',(select jsonb_build_object('players',count(distinct player_id) filter(where kind='daily_activity' and delta_earned>0),'points',coalesce(sum(delta_earned) filter(where kind='daily_activity'),0)) from ledger where effective_date between start_day-(end_day-start_day+1) and start_day-1),
   'points',coalesce((select jsonb_agg(to_jsonb(g) order by g.kind) from reportgroups g),'[]'::jsonb),
   'posting',coalesce((select jsonb_agg(to_jsonb(g) order by g.kind) from postinggroups g),'[]'::jsonb),
   'challenges',coalesce((select jsonb_agg(to_jsonb(g) order by g.date,g.title,g.kind) from (select * from challengegroups order by date,title,kind limit 300) g),'[]'::jsonb),
   'competitions',coalesce((select jsonb_agg(to_jsonb(g) order by g.date,g.title,g.kind) from (select * from competitiongroups order by date,title,kind limit 300) g),'[]'::jsonb),
   'members',jsonb_build_object(
     'joined',(select count(*) from rewards.players where (created_at at time zone 'Asia/Tehran')::date between start_day and end_day),
     'active',(select count(*) from rewards.players where status='active'),
     'profiles',(select count(distinct player_id) from period where kind='profile_completion' and delta_earned>0),
     'photos',(select count(distinct player_id) from period where kind='profile_photo' and delta_earned>0)),
   'referrals',jsonb_build_object(
     'requested',(select count(*) from rewards.referrals_cm154 where (requested_at at time zone 'Asia/Tehran')::date between start_day and end_day),
     'credited',(select count(*) from rewards.referrals_cm154 r join period p on p.id=r.award_transaction_id where p.delta_earned>0),
     'points',(select coalesce(sum(p.delta_earned),0) from rewards.referrals_cm154 r join period p on p.id=r.award_transaction_id where p.delta_earned>0)),
   'scan',(select jsonb_build_object('scans',count(*),'processed',count(*) filter(where status='processed'),
      'pending',count(*) filter(where status<>'processed'),
      'telegram',(select count(*) from public.plato_land_active_ids_reports r join rewards.persian_calendar c on c.archive_date=r.archive_date where c.gregorian_date between start_day and end_day),
      'unique',(select count(distinct lower(btrim(i))) from scan s cross join lateral unnest(s.normalized_ids) i),
      'duplicates',coalesce(sum((s.result->>'duplicate')::integer),0),'review',coalesce(sum((s.result->>'review')::integer),0)) from scan s),
   'ranking',coalesce((select jsonb_agg(points order by points desc) from (select points from positive order by points desc limit 10) p),'[]'::jsonb),
   'bingo',jsonb_build_object('count',(select count(*) from positive where points>=50)),
   'rewards',coalesce((select jsonb_agg(jsonb_build_object('name',name,'description',description,'points',points_required) order by points_required,id)
      from rewards.reward_catalog where enabled and (starts_at is null or starts_at<=now()) and (ends_at is null or ends_at>now())), '[]'::jsonb),
   'fulfillment',jsonb_build_object('delivered',(select count(*) from rewards.reward_requests where (delivered_at at time zone 'Asia/Tehran')::date between start_day and end_day))
 )) into result;
 return result;
end
$club$;
revoke all on function private.telegram_center_club_source(text) from public,anon,authenticated,service_role;
grant execute on function private.telegram_center_club_source(text) to p08_ir_service;
commit;
