alter table public.tournaments add title text not null default 'مسابقهٔ نمونه',
  add created_by uuid, add completed_at timestamptz,
  add description text, add rules text, add prize_details jsonb not null default '{}'::jsonb;
alter table public.registrations add team_name text;
alter table public.registration_members add display_name text;
create or replace function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
create or replace function private.has_role(text[]) returns boolean language sql stable as $$
 select coalesce(auth.uid()=public.fi(90) and 'owner'=any($1),false)
$$;
create or replace function private.can_manage_tournament_section(uuid,text) returns boolean language sql stable as $$
 select private.has_role(array['owner']) or coalesce(
   (auth.uid()=public.fi(91) and $1=public.fi(1) and $2 in ('results','schedule'))
   or (auth.uid()=public.fi(94) and $1=public.fi(1) and $2='schedule')
   or (auth.uid()=public.fi(92) and $1=public.fi(3) and $2 in ('results')),false)
$$;
insert into auth.users values(fi(91)),(fi(92)),(fi(93)),(fi(94));
update public.tournaments set title=case when id=fi(1) then 'گروهی نمونه' when id=fi(3) then 'حذفی نمونه' else 'قدیمی' end;
insert into public.plato_land_league_series values (fi(12),'official_backgammon',9,'planned',null,null),
  (fi(13),'official_backgammon',10,'planned',null,null), (fi(14),'official_backgammon',11,'planned',null,null);
