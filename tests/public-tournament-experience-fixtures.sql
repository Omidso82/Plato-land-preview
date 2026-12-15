-- Run only against the isolated database prepared by general-knockout-db-bootstrap.sql
-- and the general, Mench, safe-reset and public experience migrations.
\set ON_ERROR_STOP on
begin;
create temporary table browser_fixtures (scenario text, experience jsonb);
do $$
declare
  owner_id constant uuid := '91000000-0000-4000-8000-000000000022';
  v_tournament_id uuid;
  match_key text;
  entrant_count integer;
  payload jsonb;
begin
  insert into auth.users values (owner_id);
  insert into public.user_roles values (owner_id, 'owner');
  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  foreach entrant_count in array array[15,16] loop
    v_tournament_id := ('91000000-0000-4000-8000-0000000000'||entrant_count)::uuid;
    insert into public.tournaments(id,title,description,rules,capacity,status,registration_open,starts_at,series_name,game_type,platform_settings)
    values (v_tournament_id,'Synthetic Mench '||entrant_count,'Synthetic event','Synthetic rules',32,
      'published',true,now()+interval '1 day','QA','منچ','{"publicBracket":true}');
    insert into public.registrations(tournament_id,status,display_name,plato_id)
      select v_tournament_id,'approved','بازیکن آزمایشی '||n,'QA'||n from generate_series(1,entrant_count) n;
    insert into browser_fixtures values (entrant_count||'-open',public.tournament_public_experience(v_tournament_id));
    update public.tournaments set registration_open=false where tournaments.id=v_tournament_id;
    insert into browser_fixtures values (entrant_count||'-closed',public.tournament_public_experience(v_tournament_id));
    perform public.tournament_knockout_create_draw(v_tournament_id);
    payload := public.tournament_public_experience(v_tournament_id);
    if (payload->'bracket'->>'entrant_count')::integer is distinct from entrant_count
       or (payload->>'registration_available')::boolean then
      raise exception 'Incorrect public draw state';
    end if;
    insert into browser_fixtures values (entrant_count||'-draw',payload);
    update public.tournaments set platform_settings='{"publicBracket":false}', registration_open=true where tournaments.id=v_tournament_id;
    payload := public.tournament_public_experience(v_tournament_id);
    if payload->'bracket' <> 'null'::jsonb or (payload->>'registration_available')::boolean then
      raise exception 'Hidden locked draw must expose neither bracket nor registration';
    end if;
    insert into browser_fixtures values (entrant_count||'-hidden',payload);
    update public.tournaments set platform_settings='{"publicBracket":true}', registration_open=false where tournaments.id=v_tournament_id;
    perform public.tournament_knockout_reset_draw(v_tournament_id,'RESET_DRAW_AND_REOPEN_REGISTRATION');
    insert into browser_fixtures values (entrant_count||'-reset',public.tournament_public_experience(v_tournament_id));
    update public.tournaments set registration_open=false where tournaments.id=v_tournament_id;
    perform public.tournament_knockout_create_draw(v_tournament_id);
    update public.tournaments set status='ongoing' where tournaments.id=v_tournament_id;
    for match_key in
      select value->>'key' from jsonb_array_elements(public.tournament_knockout_public_bracket(v_tournament_id)->'matches')
      order by (value->>'round')::integer
    loop
      perform public.tournament_knockout_save_result(v_tournament_id,match_key,
        case when match_key in ('FINAL-1','THIRD-PLACE') then 4 else 2 end,0,'');
    end loop;
    insert into browser_fixtures values (entrant_count||'-live',public.tournament_public_experience(v_tournament_id));
    update public.tournaments set status='completed' where tournaments.id=v_tournament_id;
    insert into browser_fixtures values (entrant_count||'-finished',public.tournament_public_experience(v_tournament_id));
    update public.tournaments set series_name='سری اول', game_type='تخته نرد' where tournaments.id=v_tournament_id;
    if public.tournament_public_experience(v_tournament_id) is not null then
      raise exception 'Private series was exposed';
    end if;
  end loop;
end
$$;
select jsonb_object_agg(scenario,experience) from browser_fixtures;
rollback;
