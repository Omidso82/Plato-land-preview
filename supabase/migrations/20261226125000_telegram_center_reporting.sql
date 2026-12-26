-- New isolated delivery ledger; do not modify any tournament, prediction,
-- club transaction, scanner intake, legacy Telegram history, or public policy.
begin;
create table private.telegram_center_delivery (
  template text not null check(template in ('registration','predictions','prediction_results','active_ids','club_activity','club_rewards','news')),
  selector text not null check(length(selector)<=36),
  digest text not null check(digest ~ '^[a-f0-9]{64}$'),
  part integer not null check(part>=0),
  destination text not null check(destination in ('main_channel','test_group')),
  actor_id uuid not null,
  state text not null check(state in ('reserved','sent','unconfirmed')),
  created_at timestamptz not null default clock_timestamp(),
  primary key(template,selector,digest,part,destination)
);
alter table private.telegram_center_delivery enable row level security;
revoke all on private.telegram_center_delivery from public,anon,authenticated,service_role;
grant select(template,selector,digest,part,destination,state,created_at),
      insert(template,selector,digest,part,destination,actor_id,state),
      update(state) on private.telegram_center_delivery to p08_ir_service;
create policy telegram_center_read on private.telegram_center_delivery for select to p08_ir_service
 using(private.has_role(array['owner']));
create policy telegram_center_reserve on private.telegram_center_delivery for insert to p08_ir_service
 with check(private.has_role(array['owner']) and actor_id=auth.uid() and state='reserved');
create policy telegram_center_finish on private.telegram_center_delivery for update to p08_ir_service
 using(private.has_role(array['owner']) and actor_id=auth.uid() and state='reserved')
 with check(private.has_role(array['owner']) and actor_id=auth.uid() and state in ('sent','unconfirmed'));

-- Deliberately constrained projection: fixed queries, no dynamic SQL, no secrets,
-- raw club balances, emails, identity UUIDs, internal costs or individual predictions.
-- Only the existing owner-checked engine login may execute this function.
create function private.telegram_center_source(kind text, selector text)
returns jsonb language plpgsql stable security definer set search_path='' as $report$
declare result jsonb;
begin
 if not coalesce(private.has_role(array['owner']),false) then
   raise exception 'owner required' using errcode='42501';
 end if;
 if kind='catalog' and selector='' then
   return jsonb_build_object(
    'events',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'title',t.title) order by t.starts_at desc nulls last,t.id)
       from public.tournaments t where private.is_tournament_public(t.id)), '[]'::jsonb),
    'predictionEvents',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'title',t.title) order by t.starts_at desc nulls last,t.id)
       from public.tournaments t where private.is_tournament_public(t.id) and exists(select 1 from private.p07_question q where q.tournament_id=t.id and q.status<>'draft')), '[]'::jsonb),
    'news',coalesce((select jsonb_agg(jsonb_build_object('id',n.id,'title',n.title) order by n.published_at desc nulls last,n.id)
       from public.site_news n where n.status='published' and (n.publish_at is null or n.publish_at<=now()) and (n.expires_at is null or n.expires_at>now())), '[]'::jsonb),
    'dates',coalesce((select jsonb_agg(jsonb_build_object('id',d.archive_date,'title',d.archive_date) order by d.archive_date desc)
       from (select distinct archive_date from public.plato_land_active_ids_reports where archive_date ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$') d), '[]'::jsonb));
 elsif kind in ('registration','predictions','prediction_results') and selector ~* '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$' then
   select jsonb_build_object('title',t.title,'game',t.game_type,'description',t.description,'rules',t.rules,
     'prize',case when jsonb_typeof(t.prize_details)='string' then t.prize_details#>>'{}' else coalesce(t.prize_details->>'text',t.prize_details->>'display') end,
     'capacity',t.capacity,'registrationOpen',t.registration_open and t.status='published' and (t.registration_starts_at is null or t.registration_starts_at<=now()) and (t.registration_ends_at is null or t.registration_ends_at>now()) and (t.starts_at is null or t.starts_at>now()),
     'registrationStart',t.registration_starts_at,'registrationEnd',t.registration_ends_at,'startsAt',t.starts_at,'status',t.status)
   into result from public.tournaments t where t.id=selector::uuid and private.is_tournament_public(t.id);
 elsif kind='history' and selector='' then
   return coalesce((select jsonb_agg(to_jsonb(h) order by h.created_at desc) from (
     select 'tournament' as source,t.title as label,d.destination,d.state,d.part,d.created_at
       from private.p06_delivery d join public.tournaments t on t.id=d.tournament_id
     union all select 'series3','تخته‌نرد سری سوم',destination,status,0,created_at from public.plato_land_series3_telegram_delivery_history
     union all select 'series4','تخته‌نرد سری چهارم',destination,status,0,created_at from public.plato_land_series4_telegram_delivery_history
     union all select 'scanner','گزارش اسکنر',destination_key,delivery_status,0,created_at from public.plato_id_scanner_telegram_deliveries
     order by created_at desc limit 100
   ) h), '[]'::jsonb);
 elsif kind='news' and selector ~* '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$' then
   select jsonb_build_object('title',n.title,'summary',n.summary,'body',n.body,'image',n.image_url) into result from public.site_news n
   where n.id=selector::uuid and n.status='published' and (n.publish_at is null or n.publish_at<=now()) and (n.expires_at is null or n.expires_at>now());
 elsif kind='active_ids' and selector ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
   return jsonb_build_object('date',selector,'reportCount',(select count(*) from public.plato_land_active_ids_reports r where r.archive_date=selector),
    'ids',coalesce((select jsonb_agg(i.plato_id order by lower(i.plato_id),i.plato_id)
       from (select distinct unnest(r.plato_ids) plato_id from public.plato_land_active_ids_reports r where r.archive_date=selector) i
       where i.plato_id ~ '^[A-Za-z0-9_.-]{1,80}$'), '[]'::jsonb));
 elsif kind='club_activity' and selector='' then
   return jsonb_build_object('date',to_char(now() at time zone 'Asia/Tehran','YYYY-MM-DD'),
      'members',(select count(*) from rewards.players where status='active'),
      'dailyPlayers',(select count(distinct player_id) from rewards.activity_events where status='eligible' and event_type='daily_activity' and activity_date=(now() at time zone 'Asia/Tehran')::date),
      'dailyEvents',(select count(*) from rewards.activity_events where status='eligible' and event_type='daily_activity' and activity_date=(now() at time zone 'Asia/Tehran')::date),
      'netPoints',(select coalesce(sum(delta_earned),0) from rewards.point_transactions where (created_at at time zone 'Asia/Tehran')::date=(now() at time zone 'Asia/Tehran')::date));
 elsif kind='club_rewards' and selector='' then
   return jsonb_build_object('rewards',coalesce((select jsonb_agg(jsonb_build_object('name',r.name,'description',r.description,'points',r.points_required) order by r.points_required,r.id)
      from rewards.reward_catalog r where r.enabled and (r.starts_at is null or r.starts_at<=now()) and (r.ends_at is null or r.ends_at>now())), '[]'::jsonb));
 else
   raise exception 'unsupported report' using errcode='22023';
 end if;
 return result;
end
$report$;
revoke all on function private.telegram_center_source(text,text) from public,anon,authenticated,service_role;
grant execute on function private.telegram_center_source(text,text) to p08_ir_service;
commit;
