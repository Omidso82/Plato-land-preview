import type { SeedSnapshot } from './tournamentSeeding.ts';
import type { TournamentRulesV1 } from './tournamentRules.ts';
import type { GroupStageStore, GroupStageTransaction } from './tournamentGroupOperations.ts';
import { readTournamentRules } from './tournamentRules.ts';
import type { GroupFixture, GroupStage } from './tournamentGroupStage.ts';

export interface GroupPgConnection {
  query<Row = Record<string, unknown>>(sql: string, values?: unknown[]): Promise<{ rows: Row[]; rowCount: number | null }>;
  release(): void;
}

// The surrounding transaction must roll back if a scoped statement fails.
export async function writeManagedMatchRows<Row = Record<string, unknown>>(
  query: GroupPgConnection['query'], tournamentId: string, sql: string, values: unknown[],
) {
  await query("select set_config('plato.p08_write_tournament',$1,true)", [tournamentId]);
  await query('set local role p08_match_writer');
  const result = await query<Row>(sql, values);
  await query('set local role none');
  return result;
}

function canonical(value: unknown): string {
  if (Array.isArray(value)) return '[' + value.map(canonical).join(',') + ']';
  if (value && typeof value === 'object') return '{' + Object.entries(value).sort(([a],[b]) => a.localeCompare(b))
    .map(([key, item]) => JSON.stringify(key) + ':' + canonical(item)).join(',') + '}';
  return JSON.stringify(value);
}

export async function readPostgresGroupStage(query: GroupPgConnection['query'], tournamentId: string, rules: TournamentRulesV1): Promise<GroupStage | undefined> {
  if (!rules.group) return undefined;
  const meta = await query<Pick<GroupStage,'groups'|'revision'|'finalized'>>(
    'select groups,revision,finalized from private.p03_group_stage where tournament_id=$1', [tournamentId]);
  if (!meta.rows[0]) return undefined;
  const matches = await query<GroupFixture>(`select id,tournament_id,player_one_id,player_two_id,
    player_one_score,player_two_score,winner_id,status,scheduled_at,p03_group_id as "groupId",
    p03_round as round,p03_revision as revision,p03_playoff as playoff,p03_outcome as outcome,to_jsonb(m)->'p05_team_legs' as "teamLegs"
    from public.matches m where tournament_id=$1 and p03_group_id is not null order by p03_round,id`, [tournamentId]);
  const decisions = await query<{decision: NonNullable<GroupStage['tieDecisions']>[number]}>(
    "select change->'decision' as decision from private.p03_group_audit where tournament_id=$1 and change ? 'decision' order by stage_revision",
    [tournamentId]);
  return { ...meta.rows[0], matches: matches.rows, tournamentId, rules: rules.group!,
    rulesRevision: rules.rules_revision, tieDecisions: decisions.rows.map(row => row.decision) };
}

/** Server-only. The caller must pass the verified authenticated actor, never a request-body UUID. */
export function postgresTournamentGroupStore(connect: () => Promise<GroupPgConnection>, actorId: string,
  seeding?: { revision?: number; order?: string[] }): GroupStageStore {
  return {
    async withTournamentLock(tournamentId, operation) {
      const connection = await connect();
      const query = <Row = Record<string, unknown>>(sql: string, values?: unknown[]) => connection.query<Row>(sql, values);
      try {
        await query('begin');
        await query("select set_config('request.jwt.claim.sub', $1, true)", [actorId]);
        const lock = await query<{ rules: unknown; status:string; external_series_id:string|null }>(`
          select c.rules,t.status,c.external_series_id from public.tournaments t join private.p02_registration_config c on c.tournament_id=t.id
          where t.id=$1 and c.roster_locked_at is not null and (t.status='published' or (c.external_series_id is not null and t.status='ongoing'))
            and (private.can_manage_tournament_section(t.id,'results') or private.can_manage_tournament_section(t.id,'groups'))
          for update of t
        `, [tournamentId]);
        const rules = readTournamentRules(lock.rows[0]?.rules);
        if (!rules?.group) throw new Error('Locked opted-in group event and scoped permission required');
        const requireOfficialStart = () => {
          if (lock.rows[0].external_series_id && lock.rows[0].status!=='ongoing') throw new Error('Official start required');
        };
        const requireSection = async (section: 'groups' | 'results') => {
          const result = await query<{ allowed: boolean }>(
            'select private.can_manage_tournament_section($1,$2) as allowed', [tournamentId, section]);
          if (!result.rows[0]?.allowed) throw new Error('Tournament section permission required');
        };
        const insertMatch = async (match: GroupFixture) => {
          if (match.tournament_id !== tournamentId) throw new Error('Invalid tournament match');
          await writeManagedMatchRows(query, tournamentId, `insert into public.matches
            (id,tournament_id,player_one_id,player_two_id,status,reported_by,p03_group_id,p03_round,p03_revision,p03_playoff)
            values ($1,$2,$3,$4,'scheduled',$5,$6,$7,0,$8)`,
          [match.id,tournamentId,match.player_one_id,match.player_two_id,actorId,match.groupId,match.round,match.playoff ?? false]);
        };
        const audit = async (change: object) => {
          await query(`insert into private.p03_group_audit(tournament_id,stage_revision,actor_id,change)
            select tournament_id,revision+1,$2,$3 from private.p03_group_stage where tournament_id=$1`,
          [tournamentId, actorId, JSON.stringify(change)]);
        };
        const transaction: GroupStageTransaction = {
          async readStage() {
            return readPostgresGroupStage(query, tournamentId, rules);
          },
          async insertSchedule(stage) {
            await requireSection('groups');
            if (rules.seeding==='ranked' && seeding) {
              // This check is under the SAME tournament row lock as insertion and the save RPC.
              const saved = (await query<{seed:SeedSnapshot|null}>('select private.p09_read_group_seeding($1) as seed',[tournamentId])).rows[0]?.seed;
              if (saved ? saved.revision!==seeding.revision || canonical(saved.orderedPlayerIds)!==canonical(seeding.order)
                        : seeding.revision!==undefined) throw new Error('Stale seeding snapshot');
            }
            const existing = await query(`select 1 from public.matches where tournament_id=$1
              union all select 1 from public.tournament_knockout_draws where tournament_id=$1`, [tournamentId]);
            if (existing.rows.length || stage.tournamentId !== tournamentId || stage.rulesRevision !== rules.rules_revision ||
                canonical(stage.rules) !== canonical(rules.group)) throw new Error('Official stage already exists or rule mismatch');
            const roster = await query<{player_id:string}>(`select player_id from public.registrations
              where tournament_id=$1 and status in ('approved','registered') and not is_reserve`, [tournamentId]);
            const ids = stage.groups.flatMap(group => group.entrants.map(entrant => entrant.playerId));
            if (ids.length !== roster.rows.length || new Set(ids).size !== ids.length ||
                roster.rows.some(row => !ids.includes(row.player_id))) throw new Error('Official roster mismatch');
            await query('insert into private.p03_group_stage(tournament_id,groups) values($1,$2)', [tournamentId, JSON.stringify(stage.groups)]);
            for (const match of stage.matches) await insertMatch(match);
          },
          async saveMatch(match, previousRevision) {
            requireOfficialStart();
            await requireSection('results');
            const result = await writeManagedMatchRows(query, tournamentId, `update public.matches set player_one_score=$3,player_two_score=$4,winner_id=$5,
              status=$6,p03_outcome=$7,p03_revision=$8,reported_by=$9,updated_at=clock_timestamp()
              where tournament_id=$1 and id=$2 and p03_group_id is not null and p03_revision=$10`,
            [tournamentId,match.id,match.player_one_score,match.player_two_score,match.winner_id,
              match.status,match.outcome,match.revision,actorId,previousRevision]);
            if (result.rowCount !== 1) throw new Error('Stale match revision');
            if (rules.team?.mode === 'member_matrix') await writeManagedMatchRows(query, tournamentId,
              'update public.matches set p05_team_legs=$3 where tournament_id=$1 and id=$2',
              [tournamentId,match.id,match.teamLegs?JSON.stringify(match.teamLegs):null]);
          },
          async appendResultChange(change) {
            if (change.actorId !== actorId || change.tournamentId !== tournamentId) throw new Error('Invalid audit actor');
            await audit(change);
          },
          async replaceGroupStandings(rows) {
            for (const row of rows) {
              if (row.tournament_id !== tournamentId) throw new Error('Invalid standing tournament');
              await writeManagedMatchRows(query, tournamentId, `insert into public.tournament_results(tournament_id,player_id,points,wins,losses,score_for,score_against)
                values($1,$2,$3,$4,$5,$6,$7) on conflict(tournament_id,player_id) do update set
                points=excluded.points,wins=excluded.wins,losses=excluded.losses,
                score_for=excluded.score_for,score_against=excluded.score_against`,
              [tournamentId,row.player_id,row.points,row.wins,row.losses,row.score_for,row.score_against]);
            }
          },
          async setStageRevision(revision, finalized) {
            if (finalized) { requireOfficialStart(); await requireSection('results'); }
            const result = await query('update private.p03_group_stage set revision=$2,finalized=$3 where tournament_id=$1 and revision=$2-1',
              [tournamentId, revision, finalized]);
            if (result.rowCount !== 1) throw new Error('Stale stage revision');
          },
          async requireOwner() {
            const result = await query<{allowed:boolean}>("select private.has_role(array['owner']) as allowed");
            if (!result.rows[0]?.allowed) throw new Error('Owner permission required');
          },
          async appendTieDecision(decision) {
            requireOfficialStart();
            if (decision.actorId !== actorId) throw new Error('Invalid decision actor');
            await audit({decision});
          },
          async insertPlayoff(match) {
            requireOfficialStart();
            await requireSection('groups');
            await insertMatch(match);
          },
          async hasKnockoutDependency() {
            const result = await query('select 1 from public.tournament_knockout_draws where tournament_id=$1', [tournamentId]);
            return Boolean(result.rows.length);
          },
        };
        const result = await operation(transaction);
        await query('commit');
        return result;
      } catch (error) {
        await query('rollback');
        throw error;
      } finally {
        connection.release();
      }
    },
  };
}
