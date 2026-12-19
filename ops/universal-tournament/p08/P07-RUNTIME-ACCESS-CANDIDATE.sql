-- P08/P07 prediction access only. No registry writes or Telegram grants.
-- Review candidate, disposable database first. Keep P08 Edge locked.
begin;
do $guard$
begin
 if not exists(select from pg_roles where rolname='p08_ir_service' and not rolcanlogin and not rolbypassrls and not rolsuper)
   or to_regprocedure('private.p08_read_publication(uuid)') is null then raise exception 'P08/P06 prerequisite missing'; end if;
end
$guard$;

-- Legacy Mench: same explicit allowlist, official public bracket, schedule and
-- share locks as P07. No private draw or registration row ever returned.
create function private.p08_prediction_legacy(event_id uuid)
returns table(title text,status text,revision integer,bracket jsonb,schedule jsonb)
language sql volatile security definer set search_path='' as $legacy$
 select t.title,t.status::text,d.revision,public.tournament_knockout_public_bracket(t.id),
  coalesce((select jsonb_object_agg(m->>'key',m->>'scheduled_at')
    from jsonb_array_elements(d.draw->'matches') m where m->>'scheduled_at' is not null),'{}')
 from private.p07_legacy_mench_event enabled
 join private.p02_legacy_tournament_link l using (tournament_id)
 join private.p02_external_series s on s.id=l.external_series_id and s.lifecycle_status<>'cancelled'
 join private.p02_league_game g on g.league_code=s.league_code and g.game_code='mench'
 join public.tournaments t on t.id=l.tournament_id
 join public.tournament_knockout_draws d on d.tournament_id=t.id
 where t.id=event_id and not t.registration_open and d.locked_at is not null
   and t.platform_settings->>'publicBracket'='true' and private.is_tournament_public(t.id)
   and not exists(select from private.p02_registration_config c where c.tournament_id=t.id)
 for share of t,d
$legacy$;

create function private.p08_prediction_visible(event_id uuid)
returns boolean language sql stable security definer set search_path='' as $visible$
 select exists(select from private.p02_registration_config c join private.p06_publication p using(tournament_id)
   where c.tournament_id=event_id and c.roster_locked_at is not null and p.active and private.is_tournament_public(event_id))
 or exists(select from private.p07_legacy_mench_event e
   join private.p02_legacy_tournament_link l using(tournament_id)
   join private.p02_external_series s on s.id=l.external_series_id and s.lifecycle_status<>'cancelled'
   join private.p02_league_game g on g.league_code=s.league_code and g.game_code='mench'
   join public.tournaments t on t.id=l.tournament_id
   join public.tournament_knockout_draws d on d.tournament_id=t.id
   where t.id=event_id and not t.registration_open and d.locked_at is not null
   and t.platform_settings->>'publicBracket'='true' and private.is_tournament_public(t.id)
   and not exists(select from private.p02_registration_config c where c.tournament_id=t.id))
$visible$;

-- Public modern route only: lock the very same event used by managed result
-- writes and expose just the status. Never return private rules/settings.
create function private.p08_prediction_event(event_id uuid)
returns table(id uuid,status text)
language sql volatile security definer set search_path='' as $event$
 select t.id,t.status::text from public.tournaments t
 join private.p02_registration_config c on c.tournament_id=t.id
 join private.p06_publication p on p.tournament_id=t.id
 where t.id=event_id and c.roster_locked_at is not null and p.active and private.is_tournament_public(t.id)
 for update of t
$event$;

-- Authoritative live guard for an existing published question. Uses only
-- stored question and locked event, maps the two current entrants to the same
-- E1/E2... ordering as projectPublication, and returns a boolean only.
create function private.p08_prediction_open(question_id uuid)
returns boolean language plpgsql volatile security definer set search_path='' as $open$
declare q private.p07_question%rowtype; ev record; legacy record; m jsonb;
  a text; b text; a_id text; b_id text; scheduled timestamptz;
  match_key text; kind text; phase text; match_count int; is_modern boolean;
begin
 if auth.uid() is null then return false; end if;
 select * into q from private.p07_question where id=question_id;
 if not found or q.status<>'published' or q.closes_at<=clock_timestamp() then return false; end if;
 select * into ev from private.p08_prediction_event(q.tournament_id);
 is_modern:=found;
 if not is_modern then
   select * into legacy from private.p08_prediction_legacy(q.tournament_id);
   if not found or legacy.bracket is null then return false; end if;
 end if;
 -- Lock question after event; status may have changed while waiting.
 select * into q from private.p07_question where id=question_id for update;
 if not found or q.status<>'published' or q.closes_at<=clock_timestamp() then return false; end if;
 kind:=q.spec->>'kind'; phase:=q.spec->>'phase'; match_key:=q.spec->>'matchId';
 if not is_modern then
   if legacy.status in ('completed','cancelled') or kind is distinct from 'winner' or phase is distinct from 'knockout' then return false; end if;
   select count(*), jsonb_agg(x)->0 into match_count,m from jsonb_array_elements(legacy.bracket->'matches') x where x->>'key'=match_key;
   if match_count<>1 or m->>'score_one' is not null or m->>'score_two' is not null or m->>'winner_plato_id' is not null
      or coalesce(legacy.schedule->>match_key,'') !~* '^\d{4}-\d{2}-\d{2}T.*(Z|[+-]\d{2}:\d{2})$' then return false; end if;
   return coalesce(m->'player_one'->>'plato_id'=q.spec->'options'->0->>'id'
     and m->'player_two'->>'plato_id'=q.spec->'options'->1->>'id'
     and q.closes_at<=(legacy.schedule->>match_key)::timestamptz,false);
 end if;
 if ev.status in ('completed','cancelled') then return false; end if;
 if kind='custom' then return true; end if;
 if kind in ('champion','winner','score') and (kind='champion' or phase='knockout') and not exists(select from public.tournaments t where t.id=q.tournament_id and t.platform_settings->>'publicBracket'='true') then return false; end if;
 if kind='champion' then
   return not exists(select from public.tournament_knockout_draws d,jsonb_array_elements(d.draw->'matches') x
     where d.tournament_id=q.tournament_id and x->>'stage'='final' and x->>'winner_registration_id' is not null);
 end if;
 if kind is null or kind not in ('winner','score') or match_key is null then return false; end if;
 if phase='group' then
   select g.player_one_id::text,g.player_two_id::text,g.scheduled_at into a_id,b_id,scheduled
   from public.matches g where g.tournament_id=q.tournament_id and g.id::text=match_key and g.p03_group_id is not null and g.status='scheduled';
   if not found then return false; end if;
   with roster as (select r.player_id::text id,'E'||row_number() over(order by r.id) public_id
       from public.registrations r where r.tournament_id=q.tournament_id and r.status in ('approved','registered') and not r.is_reserve)
   select max(public_id) filter(where id=a_id),max(public_id) filter(where id=b_id) into a,b from roster;
 elsif phase='knockout' then
   select count(*),jsonb_agg(x)->0 into match_count,m from public.tournament_knockout_draws d,jsonb_array_elements(d.draw->'matches') x
    where d.tournament_id=q.tournament_id and d.draw->>'p04_revision' is not null and x->>'key'=match_key;
   if match_count<>1 or m->>'winner_registration_id' is not null or m->'p04_decision'->>'kind'='double_no_show' then return false; end if;
   select private.resolve_tournament_knockout_slot(m->'slot_one',d.draw->'matches')->>'registration_id',
          private.resolve_tournament_knockout_slot(m->'slot_two',d.draw->'matches')->>'registration_id'
     into a_id,b_id from public.tournament_knockout_draws d where d.tournament_id=q.tournament_id;
   scheduled:=(m->>'scheduled_at')::timestamptz;
   with roster as (select r.id::text id,'E'||row_number() over(order by r.id) public_id
       from public.registrations r where r.tournament_id=q.tournament_id and r.status in ('approved','registered') and not r.is_reserve)
   select max(public_id) filter(where id=a_id),max(public_id) filter(where id=b_id) into a,b from roster;
 else return false;
 end if;
 return coalesce(a=q.spec->'options'->0->>'id' and b=q.spec->'options'->1->>'id' and (scheduled is null or q.closes_at<=scheduled),false);
exception when invalid_datetime_format or datetime_field_overflow then return false;
end
$open$;

create function private.p08_prediction_accepts(question_id uuid,answer_value jsonb)
returns boolean language plpgsql volatile security definer set search_path='' as $answer$
declare spec jsonb;
begin
 if not private.p08_prediction_open(question_id) then return false; end if;
 select q.spec into spec from private.p07_question q where q.id=question_id;
 if spec->>'kind'='score' then
   if jsonb_typeof(answer_value) is distinct from 'array' then return false; end if;
   if jsonb_array_length(answer_value)<>2 then return false; end if;
   return not exists(select from jsonb_array_elements(answer_value) x where case when jsonb_typeof(x)='number' then x::numeric<0 or x::numeric<>trunc(x::numeric) or x::numeric>9007199254740991 else true end);
 end if;
 return coalesce(jsonb_typeof(answer_value)='string',false) and exists(select from jsonb_array_elements(spec->'options') x where x->>'id'=answer_value#>>'{}');
end
$answer$;

revoke all on function private.p08_prediction_legacy(uuid),private.p08_prediction_visible(uuid),private.p08_prediction_event(uuid),private.p08_prediction_open(uuid),private.p08_prediction_accepts(uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function private.p08_prediction_legacy(uuid),private.p08_prediction_visible(uuid),private.p08_prediction_event(uuid),private.p08_prediction_open(uuid),private.p08_prediction_accepts(uuid,jsonb) to p08_ir_service;

grant select on private.p07_question,private.p07_answer,private.p07_custom_key,private.p07_evaluation to p08_ir_service;
grant insert (tournament_id,title,closes_at,spec),update (status) on private.p07_question to p08_ir_service;
grant insert (question_id,user_id,answer) on private.p07_answer to p08_ir_service;
grant insert (question_id,revision,answer,reason,actor) on private.p07_custom_key to p08_ir_service;
grant insert (question_id,source_key,evaluation,actor) on private.p07_evaluation to p08_ir_service;
create policy p08_p07_question_read on private.p07_question for select to p08_ir_service
 using ((status<>'draft' and private.p08_prediction_visible(tournament_id))
   or (private.has_role(array['owner']) and (private.p08_core_managed(tournament_id,array['results']) or private.p08_prediction_visible(tournament_id))));
create policy p08_p07_question_insert on private.p07_question for insert to p08_ir_service
 with check (private.has_role(array['owner']) and status='draft' and closes_at>clock_timestamp() and private.p08_prediction_visible(tournament_id));
create policy p08_p07_question_update on private.p07_question for update to p08_ir_service
 using (private.has_role(array['owner']) and private.p08_prediction_visible(tournament_id))
 with check (private.has_role(array['owner']) and private.p08_prediction_visible(tournament_id) and status in ('published','closed'));
create policy p08_p07_answer_read on private.p07_answer for select to p08_ir_service
 using (auth.uid() is not null and (user_id=auth.uid() or private.has_role(array['owner']))
  and exists(select from private.p07_question q where q.id=question_id));
create policy p08_p07_answer_insert on private.p07_answer for insert to p08_ir_service
 with check (user_id=auth.uid() and private.p08_prediction_accepts(question_id,answer));
create policy p08_p07_key_read on private.p07_custom_key for select to p08_ir_service
 using (private.has_role(array['owner']) and exists(select from private.p07_question q where q.id=question_id));
create policy p08_p07_key_insert on private.p07_custom_key for insert to p08_ir_service
 with check (actor=auth.uid() and private.has_role(array['owner']) and exists(select from private.p07_question q where q.id=question_id));
create policy p08_p07_evaluation_read on private.p07_evaluation for select to p08_ir_service
 using (private.has_role(array['owner']) and exists(select from private.p07_question q where q.id=question_id));
create policy p08_p07_evaluation_insert on private.p07_evaluation for insert to p08_ir_service
 with check (actor=auth.uid() and private.has_role(array['owner']) and exists(select from private.p07_question q where q.id=question_id));
commit;
