create table plato_temp_internal.prediction_answer_keys (
  campaign_id uuid not null references public.plato_land_prediction_campaigns(id),
  question_id text not null check (length(btrim(question_id)) between 1 and 120),
  actual_answer text not null check (length(btrim(actual_answer)) between 1 and 500),
  updated_by uuid not null,
  updated_at timestamptz not null default clock_timestamp(),
  primary key (campaign_id, question_id)
);
alter table plato_temp_internal.prediction_answer_keys enable row level security;
revoke all on plato_temp_internal.prediction_answer_keys from public, anon, authenticated;
