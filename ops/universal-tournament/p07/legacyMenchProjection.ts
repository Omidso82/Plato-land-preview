import type { GroupPgConnection } from '../../../src/postgresTournamentGroupStore.ts';
import { adaptPublicKnockout, type PublicBracket } from '../../../src/publicTournamentReadAdapter.ts';
import type { PublishedTournament } from '../../../src/publishedTournament.ts';

type LegacyProjection = {
  title: string; status: string; revision: number; bracket: PublicBracket | null;
  schedule: Record<string, string>;
};

export async function readLegacyMenchPrediction(
  query: GroupPgConnection['query'], id: string, restricted=false,
): Promise<PublishedTournament | undefined> {
  const { rows:[row] } = await query<LegacyProjection>(restricted?'select title,status,revision,bracket,schedule from private.p08_prediction_legacy($1::uuid)':`select t.title,t.status,d.revision,
    public.tournament_knockout_public_bracket(t.id) as bracket,
    coalesce((select jsonb_object_agg(m->>'key',m->>'scheduled_at')
      from jsonb_array_elements(d.draw->'matches') m where m->>'scheduled_at' is not null),'{}') as schedule
    from private.p07_legacy_mench_event enabled
    join private.p02_legacy_tournament_link l using (tournament_id)
    join private.p02_external_series s on s.id=l.external_series_id and s.lifecycle_status<>'cancelled'
    join private.p02_league_game g on g.league_code=s.league_code and g.game_code='mench'
    join public.tournaments t on t.id=l.tournament_id
    join public.tournament_knockout_draws d on d.tournament_id=t.id
    where t.id=$1 and not t.registration_open and d.locked_at is not null
      and t.platform_settings->>'publicBracket'='true'
      and not exists(select 1 from private.p02_registration_config c where c.tournament_id=t.id)
    for share of t,d`,[id]);
  if(!row?.bracket)return undefined;
  const bracket=adaptPublicKnockout(id,row.bracket);
  return {id,title:row.title,status:row.status,revision:row.revision,format:'knockout_only',team:false,archived:false,
    knockoutMatches:bracket.matches.map(match=>({
      ...match,scheduledAt:/^\d{4}-\d{2}-\d{2}T.*(?:Z|[+-]\d{2}:\d{2})$/i.test(row.schedule[match.matchId]??'')
        && Number.isFinite(Date.parse(row.schedule[match.matchId])) ? row.schedule[match.matchId] : undefined,
    })),
  };
}
