begin;
insert into public.matches(id,tournament_id) values(fi(21),fi(1));
insert into public.tournament_results(tournament_id,player_id,points) values(fi(1),fi(3),3);
insert into private.p03_group_stage(tournament_id,groups) values(fi(1),'[]');
set local role authenticated;
do $$ begin
  begin
    update public.matches set status='completed' where id=fi(21);
    raise exception 'Direct managed match write accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.tournament_results set points=99 where tournament_id=fi(1);
    raise exception 'Direct managed standing write accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from private.p03_group_audit;
    raise exception 'Direct audit write accepted';
  exception when insufficient_privilege then null;
  end;
end $$;
insert into public.matches(id,tournament_id) values(fi(22),fi(2));
rollback;
