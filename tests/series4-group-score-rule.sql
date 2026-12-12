\set ON_ERROR_STOP on

create table public.plato_land_series4_group_match_results (
  match_id text primary key,
  result_status text not null,
  score_a smallint,
  score_b smallint,
  constraint series4_group_result_score_shape check (
    (result_status in ('pending','double_no_show') and score_a is null and score_b is null)
    or (result_status = 'completed' and score_a is not null and score_b is not null
      and score_a between 0 and 5 and score_b between 0 and 5
      and ((score_a = 5 and score_b < 5) or (score_b = 5 and score_a < 5)))
  )
);
insert into public.plato_land_series4_group_match_results values
  ('legacy-pending','pending',null,null),
  ('legacy-double-no-show','double_no_show',null,null),
  ('legacy-completed','completed',5,0);

\i supabase/migrations/20261212120000_series4_group_score_rule.sql

do $$
declare winner integer; loser integer; n integer := 0; rejected integer := 0;
begin
  for winner in 5..7 loop
    for loser in 0..4 loop
      insert into public.plato_land_series4_group_match_results values ('valid-'||winner||'-'||loser,'completed',winner,loser);
      insert into public.plato_land_series4_group_match_results values ('valid-reversed-'||winner||'-'||loser,'completed',loser,winner);
      n := n + 2;
    end loop;
  end loop;
  if n <> 30 then raise exception 'expected 30 valid score cases, got %', n; end if;

  -- Invalid cases in both score orderings: ties, winner below target, loser above 4, and >7.
  begin insert into public.plato_land_series4_group_match_results values ('bad-tie-5','completed',5,5); raise exception '5-5 unexpectedly accepted'; exception when check_violation then rejected:=rejected+1; end;
  begin insert into public.plato_land_series4_group_match_results values ('bad-tie-7','completed',7,7); raise exception '7-7 unexpectedly accepted'; exception when check_violation then rejected:=rejected+1; end;
  begin insert into public.plato_land_series4_group_match_results values ('bad-under','completed',4,3); raise exception '4-3 unexpectedly accepted'; exception when check_violation then rejected:=rejected+1; end;
  begin insert into public.plato_land_series4_group_match_results values ('bad-under-reversed','completed',3,4); raise exception '3-4 unexpectedly accepted'; exception when check_violation then rejected:=rejected+1; end;
  begin insert into public.plato_land_series4_group_match_results values ('bad-loser','completed',6,5); raise exception '6-5 unexpectedly accepted'; exception when check_violation then rejected:=rejected+1; end;
  begin insert into public.plato_land_series4_group_match_results values ('bad-loser-reversed','completed',5,6); raise exception '5-6 unexpectedly accepted'; exception when check_violation then rejected:=rejected+1; end;
  begin insert into public.plato_land_series4_group_match_results values ('bad-over','completed',8,0); raise exception '8-0 unexpectedly accepted'; exception when check_violation then rejected:=rejected+1; end;
  begin insert into public.plato_land_series4_group_match_results values ('bad-over-reversed','completed',0,8); raise exception '0-8 unexpectedly accepted'; exception when check_violation then rejected:=rejected+1; end;
  if rejected <> 8 then raise exception 'expected 8 invalid cases to be rejected, got %', rejected; end if;
  if (select count(*) from public.plato_land_series4_group_match_results where match_id like 'legacy-%') <> 3 then
    raise exception 'legacy pending/no-show/result rows were not preserved';
  end if;
end $$;

drop table public.plato_land_series4_group_match_results;
