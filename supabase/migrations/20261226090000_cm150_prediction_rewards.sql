-- CM150: per-event prediction rules; independent of club points and tournament prizes.
create table private.p07_prediction_rewards(
 tournament_id uuid primary key,
 settings jsonb not null check(jsonb_typeof(settings)='object' and octet_length(settings::text)<=100000),
 revision integer not null check(revision>0),
 updated_by uuid not null,
 updated_at timestamptz not null default clock_timestamp()
);
alter table private.p07_prediction_rewards enable row level security;
revoke all on private.p07_prediction_rewards from public,anon,authenticated;
grant select(tournament_id,settings,revision),insert(tournament_id,settings,revision,updated_by),update(settings,revision,updated_by) on private.p07_prediction_rewards to p08_ir_service;
create policy p07_rewards_read on private.p07_prediction_rewards for select to p08_ir_service using(
 private.p08_prediction_visible(tournament_id) and (private.has_role(array['owner']) or exists(
 select from private.p07_question q where q.tournament_id=p07_prediction_rewards.tournament_id and q.status<>'draft')));
create policy p07_rewards_insert on private.p07_prediction_rewards for insert to p08_ir_service with check(private.has_role(array['owner']) and private.p08_prediction_visible(tournament_id) and updated_by=auth.uid());
create policy p07_rewards_update on private.p07_prediction_rewards for update to p08_ir_service using(private.has_role(array['owner']) and private.p08_prediction_visible(tournament_id)) with check(private.has_role(array['owner']) and private.p08_prediction_visible(tournament_id) and updated_by=auth.uid());
create function private.p07_guard_rewards() returns trigger language plpgsql set search_path='' as $$
begin
 if exists(select from private.p07_question q where q.tournament_id=new.tournament_id and q.status<>'draft') then raise exception 'prediction reward rules locked after publication'; end if;
 if tg_op='INSERT' and new.revision<>1 then raise exception 'invalid revision'; end if;
 if tg_op='UPDATE' and (new.tournament_id<>old.tournament_id or new.revision<>old.revision+1) then raise exception 'invalid revision'; end if;
 new.updated_at:=clock_timestamp();
 return new;
end $$;
revoke all on function private.p07_guard_rewards() from public,anon,authenticated;
create trigger p07_guard_rewards before insert or update on private.p07_prediction_rewards for each row execute function private.p07_guard_rewards();

-- Trusted server supplies only official result keys from the active publication.
-- No raw responses, internal account IDs, or email addresses are returned.
create function private.p07_prediction_standings(event_id uuid,official jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r jsonb; result jsonb;
begin
 if not private.p08_prediction_visible(event_id) then return null; end if;
 select settings into r from private.p07_prediction_rewards where tournament_id=event_id;
 if r is null or not exists(select from private.p07_question q where q.tournament_id=event_id and q.status<>'draft') then return null; end if;
 with questions as (
  select q.id,q.spec,q.status,q.closes_at from private.p07_question q where q.tournament_id=event_id and q.status<>'draft'
 ), keys as (
  select q.id,k.answer,coalesce(
   (select (o->>(q.spec->>'kind'))::integer from jsonb_array_elements(r->'overrides') o where o->>'matchKey'=(q.spec->>'phase')||'|'||(q.spec->>'matchId') limit 1),
   (r->'points'->>(q.spec->>'kind'))::integer,0) weight
  from questions q
  cross join lateral (select case when q.spec->>'kind'='custom' then
    (select to_jsonb(c.answer) from private.p07_custom_key c where c.question_id=q.id order by c.revision desc limit 1)
    else official->(q.id::text) end answer) k
  where (q.status='closed' or q.closes_at<=clock_timestamp()) and k.answer is not null and k.answer<>'null'::jsonb
 ), counts as (
  select (select count(*) from questions) total,(select count(*) from keys) resolved
 ), participants as (
  select a.user_id,count(*) submitted from private.p07_answer a join questions q on q.id=a.question_id group by a.user_id
 ), scored as (
  select a.user_id,count(*) filter(where a.answer=k.answer) correct,coalesce(sum(k.weight) filter(where a.answer=k.answer),0) points
  from private.p07_answer a join keys k on k.id=a.question_id group by a.user_id
 ), classified as (
  select p.user_id,p.submitted,coalesce(s.correct,0) correct,coalesce(s.points,0) points,
   coalesce(nullif(btrim(f.display_name),''),'پروفایل ناقص') name,nullif(btrim(f.plato_id),'') plato_id,
   (c.resolved>0 and coalesce(s.points,0)>0 and coalesce(s.correct,0)*100 >= c.resolved*(r->>'minCorrectPercent')::integer and nullif(btrim(f.plato_id),'') is not null and nullif(btrim(f.display_name),'') is not null) eligible
  from participants p left join scored s using(user_id) left join public.profiles f on f.id=p.user_id cross join counts c
 ), ranked as (
  select *,case when eligible then rank() over(partition by eligible order by points desc) end as placement,
   eligible and count(*) over(partition by eligible,points)>1 as tied
  from classified
 )
 select jsonb_build_object('total',c.total,'resolved',c.resolved,'rows',coalesce(
  (select jsonb_agg(jsonb_build_object('name',s.name,'platoId',s.plato_id,'points',s.points,'correct',s.correct,'submitted',s.submitted,'rank',s.placement,'eligible',s.eligible,'tied',s.tied,'mine',coalesce(s.user_id=auth.uid(),false)) order by s.placement nulls last,s.points desc,s.name,s.plato_id)
   from ranked s where private.has_role(array['owner']) or (r->>'showLeaderboard')::boolean or s.user_id=auth.uid()),'[]'::jsonb))
 into result from counts c;
 return result;
end $$;
revoke all on function private.p07_prediction_standings(uuid,jsonb) from public,anon,authenticated;
grant execute on function private.p07_prediction_standings(uuid,jsonb) to p08_ir_service;
