-- Series 4 group matches play to five points: the winner may finish on 5–7,
-- while the loser must finish on 0–4. This alters only the score-shape guard.
begin;

alter table public.plato_land_series4_group_match_results
  drop constraint if exists series4_group_result_score_shape;

alter table public.plato_land_series4_group_match_results
  add constraint series4_group_result_score_shape check (
    (result_status in ('pending','double_no_show') and score_a is null and score_b is null)
    or (
      result_status = 'completed'
      and score_a is not null and score_b is not null
      and score_a between 0 and 7 and score_b between 0 and 7
      and ((score_a between 5 and 7 and score_b between 0 and 4)
        or (score_b between 5 and 7 and score_a between 0 and 4))
    )
  );

commit;
