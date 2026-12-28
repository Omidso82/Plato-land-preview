-- P07: owner-authorized named CLOSED ballots and event-bound test exclusion.
-- No data is deleted; no existing settings, responses, result or prize is altered.
create table private.p07_test_exclusion(
 tournament_id uuid not null,
 user_id uuid not null,
 reason text not null check(length(btrim(reason)) between 1 and 500),
 actor_id uuid not null,
 created_at timestamptz not null default clock_timestamp(),
 primary key(tournament_id,user_id)
);
alter table private.p07_test_exclusion enable row level security;
revoke all on private.p07_test_exclusion from public,anon,authenticated,service_role;
grant select(tournament_id,user_id) on private.p07_test_exclusion to p08_ir_service;
create policy p07_test_owner_read on private.p07_test_exclusion for select to p08_ir_service using(private.has_role(array['owner']));
create function private.p07_exclude_test(event_id uuid, player_id text, why text) returns boolean
language plpgsql security definer set search_path='' as $$
declare matched uuid; matches integer;
begin
 if not coalesce(private.has_role(array['owner']),false) or auth.uid() is null then raise insufficient_privilege; end if;
 if not private.p08_prediction_visible(event_id) or length(btrim(coalesce(why,''))) not between 1 and 500 or length(btrim(coalesce(player_id,''))) not between 1 and 80 then raise invalid_parameter_value; end if;
 if exists(select from private.p07_evaluation e join private.p07_question q on q.id=e.question_id where q.tournament_id=event_id) then raise invalid_parameter_value; end if;
 select count(*), (array_agg(f.id))[1] into matches,matched
 from public.profiles f where lower(btrim(f.plato_id))=lower(btrim(player_id)) and exists(
 select from private.p07_answer a join private.p07_question q on q.id=a.question_id where q.tournament_id=event_id and a.user_id=f.id and (q.status='closed' or (q.status='published' and q.closes_at<=clock_timestamp())));
 if matches<>1 then raise invalid_parameter_value; end if;
 insert into private.p07_test_exclusion(tournament_id,user_id,reason,actor_id) values(event_id,matched,btrim(why),auth.uid()) on conflict do nothing;
 return true;
end $$;
revoke all on function private.p07_exclude_test(uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function private.p07_exclude_test(uuid,text,text) to p08_ir_service;

create function private.p07_closed_ballot_report(event_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
 if not coalesce(private.has_role(array['owner']),false) or auth.uid() is null then raise insufficient_privilege; end if;
 if not private.p08_prediction_visible(event_id) then return '[]'::jsonb; end if;
 -- Fail rather than silently truncate a report.
 if (select count(*) from private.p07_answer a join private.p07_question q on q.id=a.question_id
 where q.tournament_id=event_id and (q.status='closed' or (q.status='published' and q.closes_at<=clock_timestamp())))>5000 then raise program_limit_exceeded; end if;
 select coalesce(jsonb_agg(jsonb_build_object('questionId',q.id,'name',btrim(f.display_name),'platoId',btrim(f.plato_id),'answer',a.answer,'officialAnswer',case when q.spec->>'kind'='custom' then (select to_jsonb(c.answer) from private.p07_custom_key c where c.question_id=q.id order by c.revision desc limit 1) else null end) order by q.closes_at,q.id,lower(f.plato_id)),'[]'::jsonb)
 into result from private.p07_answer a join private.p07_question q on q.id=a.question_id join public.profiles f on f.id=a.user_id
 where q.tournament_id=event_id and (q.status='closed' or (q.status='published' and q.closes_at<=clock_timestamp()))
 and nullif(btrim(f.display_name),'') is not null and btrim(f.plato_id) ~ '^[a-zA-Z0-9_.-]{1,80}$'
 and not exists(select from private.p07_test_exclusion x where x.tournament_id=event_id and x.user_id=a.user_id);
 return result;
end $$;
revoke all on function private.p07_closed_ballot_report(uuid) from public,anon,authenticated,service_role;
grant execute on function private.p07_closed_ballot_report(uuid) to p08_ir_service;

alter table private.telegram_center_delivery drop constraint telegram_center_delivery_template_check;
alter table private.telegram_center_delivery add constraint telegram_center_delivery_template_check check(template in ('registration','predictions','prediction_results','prediction_ballots','active_ids','club_activity','club_rewards','club_report','news'));

-- Separate final publication approval; never changes locked reward visibility or votes.
create table private.p07_final_publication(
 tournament_id uuid not null, revision integer not null check(revision>0),
 digest text check(digest is null or digest ~ '^[0-9a-f]{64}(event_id uuid,official jsonb) returns jsonb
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
  select a.user_id,count(*) submitted from private.p07_answer a join questions q on q.id=a.question_id where not exists(select from private.p07_test_exclusion x where x.tournament_id=event_id and x.user_id=a.user_id) group by a.user_id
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
 ), fingerprint as (
  select case when c.total>0 and c.total=c.resolved and exists(select from public.tournaments t where t.id=event_id and t.status='completed') then
    encode(sha256(convert_to(jsonb_build_object('rules',r,'keys',(select jsonb_agg(to_jsonb(k) order by k.id) from keys k),
      'rows',(select jsonb_agg(to_jsonb(s) order by s.user_id) from ranked s))::text,'UTF8')),'hex') end digest
  from counts c
 ), publication as (
  select f.digest,coalesce(f.digest=(select p.digest from private.p07_final_publication p where p.tournament_id=event_id order by p.revision desc limit 1),false) published from fingerprint f
 )
 select jsonb_build_object('total',c.total,'resolved',c.resolved,'finalPublic',p.published,
 'finalDigest',case when private.has_role(array['owner']) then p.digest else null end,'rows',coalesce(
  (select jsonb_agg(jsonb_build_object('name',s.name,'platoId',s.plato_id,'points',s.points,'correct',s.correct,'submitted',s.submitted,'rank',s.placement,'eligible',s.eligible,'tied',s.tied,'mine',coalesce(s.user_id=auth.uid(),false)) order by s.placement nulls last,s.points desc,s.name,s.plato_id)
   from ranked s where private.has_role(array['owner']) or (r->>'showLeaderboard')::boolean or p.published or s.user_id=auth.uid()),'[]'::jsonb))
 into result from counts c cross join publication p;
 return result;
end $$;
revoke all on function private.p07_prediction_standings(uuid,jsonb) from public,anon,authenticated;
grant execute on function private.p07_prediction_standings(uuid,jsonb) to p08_ir_service;

), actor_id uuid not null,
 created_at timestamptz not null default clock_timestamp(), primary key(tournament_id,revision)
);
alter table private.p07_final_publication enable row level security;
revoke all on private.p07_final_publication from public,anon,authenticated,service_role,p08_ir_service;

create or replace function private.p07_prediction_standings(event_id uuid,official jsonb) returns jsonb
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
  select a.user_id,count(*) submitted from private.p07_answer a join questions q on q.id=a.question_id where not exists(select from private.p07_test_exclusion x where x.tournament_id=event_id and x.user_id=a.user_id) group by a.user_id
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


create function private.p07_set_final_publication(event_id uuid,official jsonb,expected text,enabled boolean) returns boolean
language plpgsql security definer set search_path='' as $$
declare current_digest text; last_digest text; prev integer;
begin
 if not coalesce(private.has_role(array['owner']),false) or auth.uid() is null then raise insufficient_privilege; end if;
 if not private.p08_prediction_visible(event_id) then return false; end if;
 perform 1 from public.tournaments t where t.id=event_id for update;
 if not found then return false; end if;
 select p.revision,p.digest into prev,last_digest from private.p07_final_publication p where p.tournament_id=event_id order by p.revision desc limit 1;
 if enabled then
   current_digest:=private.p07_prediction_standings(event_id,official)->>'finalDigest';
   if current_digest is null or expected is distinct from current_digest then return false; end if;
   if current_digest=last_digest then return true; end if;
 else
   if last_digest is null then return true; end if;
 end if;
 insert into private.p07_final_publication(tournament_id,revision,digest,actor_id) values(event_id,coalesce(prev,0)+1,case when enabled then current_digest else null end,auth.uid());
 return true;
end $$;
revoke all on function private.p07_set_final_publication(uuid,jsonb,text,boolean) from public,anon,authenticated,service_role;
grant execute on function private.p07_set_final_publication(uuid,jsonb,text,boolean) to p08_ir_service;
