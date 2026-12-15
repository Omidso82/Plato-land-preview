import type { GroupPgConnection } from '../../../src/postgresTournamentGroupStore.ts';
import { readVersionedKnockoutDraw } from '../../../src/postgresTournamentKnockout.ts';
import { knockoutRankings } from '../../../src/tournamentKnockout.ts';
import { readTournamentRules } from '../../../src/tournamentRules.ts';

type Query = GroupPgConnection['query'];

export async function recordRegistry(query: Query, tournamentId: string, actor: string, rulesInput: unknown) {
  const rules = readTournamentRules(rulesInput);
  const source = (await query<{draw:unknown;revision:number}>(
    'select draw,revision from public.tournament_knockout_draws where tournament_id=$1', [tournamentId])).rows[0];
  const plan = readVersionedKnockoutDraw(source?.draw);
  if (!rules || !plan) return false;
  const rankings = knockoutRankings(plan);
  if (!rankings.some(rank => rank.placement === 1)) return false;

  await query(`with roster as (
      select r.id registration_id, c.roster_locked_at, case when $2 then r.team_name end team_name,
        case when $2 then m.plato_id else r.plato_id end plato_id, coalesce(m.is_captain,false) captain
      from private.p02_registration_config c join public.registrations r on r.tournament_id=c.tournament_id
      left join public.registration_members m on $2 and m.tournament_id=r.tournament_id and m.registration_id=r.id
      where c.tournament_id=$1 and c.roster_locked_at is not null and r.status in ('approved','registered') and not r.is_reserve
    ), identities as (
      select plato_id, public.plato_land_temp_upsert_player(plato_id) player_id
      from (select distinct plato_id from roster where plato_id is not null) names
    )
    insert into private.p07_registry_roster(tournament_id,registration_id,player_id,team_name,captain,locked_at)
      select $1,r.registration_id,i.player_id,r.team_name,r.captain,r.roster_locked_at from roster r
      join identities i on i.plato_id=r.plato_id
      on conflict (tournament_id,player_id) do nothing`, [tournamentId, Boolean(rules.team)]);

  const placements = Object.fromEntries(rankings.flatMap(rank =>
    rank.entrants.map(entrant => [entrant.registrationId, rank.placement])));
  const rows = (await query<{registration_id:string;n:number}>(`select registration_id,count(*)::int n
    from private.p07_registry_roster where tournament_id=$1 group by registration_id`, [tournamentId])).rows;
  if (Object.keys(placements).some(id => !rows.some(row => row.registration_id === id && row.n === (rules.team?.size ?? 1)))) {
    throw Error('Locked roster incomplete');
  }
  await query(`insert into private.p07_registry_revision(tournament_id,source_revision,placements,actor)
    values($1,$2,$3,$4) on conflict do nothing`, [tournamentId, source.revision, JSON.stringify(placements), actor]);
  return true;
}

export async function registryProfile(query: Query, playerId: string) {
  const rows = (await query(`select t.id tournament_id,t.title,r.team_name,r.captain,r.locked_at,
    g.points group_points,g.wins group_wins,g.losses group_losses,
    coalesce(jsonb_agg(jsonb_build_object('revision',v.source_revision,'placement',v.placements->>r.registration_id::text)
      order by v.source_revision desc) filter(where v.source_revision is not null),'[]') results
    from private.p07_registry_roster r join public.tournaments t on t.id=r.tournament_id
    join public.registrations entry on entry.id=r.registration_id and entry.tournament_id=t.id
    left join public.tournament_results g on g.tournament_id=t.id and g.player_id=entry.player_id
    left join private.p07_registry_revision v on v.tournament_id=t.id
    where r.player_id=$1 group by t.id,r.team_name,r.captain,r.locked_at,r.registration_id,g.points,g.wins,g.losses
    order by r.locked_at desc`,[playerId])).rows;
  const suspensions = (await query('select public.plato_land_temp_player_suspension_history($1) history',[playerId])).rows[0];
  const membershipHistory = (await query(`select t.id tournament_id,t.title,r.team_name,h.reason,
    h.created_at, exists(select 1 from public.plato_land_temp_player_id_history i
      where i.player_id=$1 and i.plato_id_normalized=lower(btrim(h.after_member->>'plato_id'))) joined
    from private.p05_member_history h join public.registrations r on r.id=h.registration_id
    join public.tournaments t on t.id=r.tournament_id
    where exists(select 1 from public.plato_land_temp_player_id_history i where i.player_id=$1
      and i.plato_id_normalized in (lower(btrim(h.before_member->>'plato_id')),lower(btrim(h.after_member->>'plato_id'))))
    order by h.created_at desc`,[playerId])).rows;
  const legacyEntries = (await query(`select event_key,registration_status,registered_at
    from public.plato_land_temp_player_entries where player_id=$1 order by registered_at desc`,[playerId])).rows;
  return { entries:rows, membershipHistory, legacyEntries, suspensions:suspensions?.history };
}
