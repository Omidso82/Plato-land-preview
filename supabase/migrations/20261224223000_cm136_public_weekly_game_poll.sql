-- CM136: isolated anonymous weekly poll. No changes to tournament, rewards or auth records.
create schema weekly_game_poll_private;
revoke all on schema weekly_game_poll_private from public, anon, authenticated;

create table weekly_game_poll_private.polls (
  id text primary key,
  title text not null,
  event_label text not null,
  prize_label text not null,
  opens_at timestamptz not null,
  closes_at timestamptz not null,
  visible_until timestamptz not null,
  published boolean not null default false,
  check (opens_at < closes_at and closes_at < visible_until)
);
create table weekly_game_poll_private.options (
  poll_id text not null references weekly_game_poll_private.polls(id),
  id text not null,
  label text not null,
  display_order integer not null,
  primary key (poll_id, id),
  unique (poll_id, display_order)
);
create table weekly_game_poll_private.votes (
  poll_id text not null,
  token_hash bytea not null check (octet_length(token_hash) = 32),
  option_id text not null,
  voted_at timestamptz not null default clock_timestamp(),
  primary key (poll_id, token_hash),
  foreign key (poll_id, option_id)
    references weekly_game_poll_private.options(poll_id, id)
);
create index weekly_game_poll_votes_option_idx on weekly_game_poll_private.votes(poll_id, option_id);
alter table weekly_game_poll_private.polls enable row level security;
alter table weekly_game_poll_private.options enable row level security;
alter table weekly_game_poll_private.votes enable row level security;
revoke all on all tables in schema weekly_game_poll_private from public, anon, authenticated;

-- Only aggregate results and this browser's selection are exposed; never expose tokens or votes.
create function public.weekly_game_poll_get(p_browser_token uuid default null)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with current_poll as (
    select * from weekly_game_poll_private.polls
    where published and opens_at <= statement_timestamp() and visible_until > statement_timestamp()
    order by opens_at desc, id desc limit 1
  ),
  counts as (
    select o.id, o.label, o.display_order, count(v.option_id) as votes
    from current_poll p
    join weekly_game_poll_private.options o on o.poll_id = p.id
    left join weekly_game_poll_private.votes v on v.poll_id = o.poll_id and v.option_id = o.id
    group by o.id, o.label, o.display_order
  ),
  totals as (
    select coalesce(sum(votes),0) as total, coalesce(max(votes),0) as max_votes from counts
  )
  select jsonb_build_object(
    'id', p.id, 'title', p.title, 'event_label', p.event_label, 'prize_label', p.prize_label,
    'closes_at', p.closes_at, 'is_open', statement_timestamp() < p.closes_at,
    'total_votes', t.total,
    'options', (select jsonb_agg(jsonb_build_object('id', c.id, 'label', c.label, 'votes', c.votes) order by c.display_order) from counts c),
    'own_option', (select v.option_id from weekly_game_poll_private.votes v
      where v.poll_id = p.id
      and v.token_hash = pg_catalog.sha256(pg_catalog.convert_to(p_browser_token::text, 'UTF8'))),
    'winner_id', case when statement_timestamp() >= p.closes_at and t.max_votes > 0
      and (select count(*) from counts where votes = t.max_votes) = 1
      then (select id from counts where votes = t.max_votes limit 1) else null end
  )
  from current_poll p cross join totals t;
$$;

create function public.weekly_game_poll_vote(p_poll_id text, p_option_id text, p_browser_token uuid)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  poll_row weekly_game_poll_private.polls%rowtype;
begin
  if p_browser_token is null or p_browser_token::text !~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
    raise exception 'invalid_browser_token' using errcode = '22023';
  end if;
  select * into poll_row from weekly_game_poll_private.polls
    where id = p_poll_id and published for share;
  if not found or clock_timestamp() < poll_row.opens_at or clock_timestamp() >= poll_row.closes_at then
    raise exception 'poll_not_open' using errcode = '22023';
  end if;
  if not exists (select 1 from weekly_game_poll_private.options
      where poll_id = p_poll_id and id = p_option_id) then
    raise exception 'invalid_poll_option' using errcode = '22023';
  end if;
  insert into weekly_game_poll_private.votes(poll_id, token_hash, option_id)
    values (p_poll_id, pg_catalog.sha256(pg_catalog.convert_to(p_browser_token::text, 'UTF8')), p_option_id)
    on conflict (poll_id, token_hash) do nothing;
  return public.weekly_game_poll_get(p_browser_token);
end;
$$;
revoke all on function public.weekly_game_poll_get(uuid) from public, anon, authenticated;
revoke all on function public.weekly_game_poll_vote(text,text,uuid) from public, anon, authenticated;
grant execute on function public.weekly_game_poll_get(uuid) to anon, authenticated;
grant execute on function public.weekly_game_poll_vote(text,text,uuid) to anon, authenticated;

insert into weekly_game_poll_private.polls(id,title,event_label,prize_label,opens_at,closes_at,visible_until,published)
values ('week-1405-10-10','مسابقهٔ بعدی را شما انتخاب کنید','پنجشنبه و جمعهٔ هفتهٔ آینده، از ۱۰ دی','۱۰ هزار آیتم پلاتو برای نفر اول',
  '2026-12-24 00:00:00+00','2026-12-26 08:30:00+00','2027-01-02 00:00:00+03:30',true);
insert into weekly_game_poll_private.options(poll_id,id,label,display_order) values
  ('week-1405-10-10','carrom','کاروم',1),
  ('week-1405-10-10','mine','مین',2),
  ('week-1405-10-10','basketball','بسکتبال',3),
  ('week-1405-10-10','gin','جین',4);
