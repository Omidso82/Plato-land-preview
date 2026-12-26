-- CM149 — additive prediction window; legacy NULL means immediately open once published.
alter table private.p07_question add column opens_at timestamptz;
alter table private.p07_question add constraint p07_question_window_valid check (opens_at is null or (isfinite(opens_at) and opens_at < closes_at));
grant select(opens_at), insert(opens_at), update(opens_at,closes_at) on private.p07_question to p08_ir_service;
create policy p08_p07_question_draft_window on private.p07_question for update to p08_ir_service
using (status='draft' and private.has_role(array['owner']) and private.p08_prediction_visible(tournament_id))
with check (status='draft' and private.has_role(array['owner']) and private.p08_prediction_visible(tournament_id) and closes_at>clock_timestamp());
create function private.p07_guard_window() returns trigger language plpgsql set search_path='' as $$
begin
  if new.status='draft' and old.status<>'draft' then raise exception 'cannot revert published prediction to draft'; end if;
  if new.opens_at is distinct from old.opens_at or new.closes_at is distinct from old.closes_at then
    if old.status<>'draft' or new.status<>'draft' or new.closes_at<=clock_timestamp() then raise exception 'only editable draft can change window'; end if;
  end if;
  return new;
end $$;
revoke all on function private.p07_guard_window() from public, anon, authenticated;
create trigger p07_guard_window before update on private.p07_question for each row execute function private.p07_guard_window();
CREATE OR REPLACE FUNCTION private.p08_prediction_open(question_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare q private.p07_question%rowtype; ev record; legacy record; m jsonb;
  a text; b text; a_id text; b_id text; scheduled timestamptz;
  match_key text; kind text; phase text; match_count int; is_modern boolean;
begin
 if auth.uid() is null then return false; end if;
 select * into q from private.p07_question where id=question_id;
 if not found or q.status<>'published' or (q.opens_at is not null and q.opens_at>clock_timestamp()) or q.closes_at<=clock_timestamp() then return false; end if;
 select * into ev from private.p08_prediction_event(q.tournament_id);
 is_modern:=found;
 if not is_modern then
   select * into legacy from private.p08_prediction_legacy(q.tournament_id);
   if not found or legacy.bracket is null then return false; end if;
 end if;
 -- Lock question after event; status may have changed while waiting.
 select * into q from private.p07_question where id=question_id for update;
 if not found or q.status<>'published' or (q.opens_at is not null and q.opens_at>clock_timestamp()) or q.closes_at<=clock_timestamp() then return false; end if;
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
$function$;

