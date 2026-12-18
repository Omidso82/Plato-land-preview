import { applyKnockoutDecision, planKnockout, type KnockoutDecision, type KnockoutEntrant, type KnockoutPlan, type KnockoutSlot } from './tournamentKnockout.ts';
import { readTournamentRules, type TournamentRulesV1 } from './tournamentRules.ts';
import { readGroupStage } from './tournamentGroupStage.ts';
import { readPostgresGroupStage, type GroupPgConnection } from './postgresTournamentGroupStore.ts';

type StoredEntrant = { registration_id: string; display_name: string; plato_id: string };
type StoredSlot = StoredEntrant | { source_match: string; source_outcome?: 'winner' | 'loser' };
type StoredMatch = {
  key: string; round: number; stage: string; slot_one: StoredSlot; slot_two: StoredSlot;
  score_one: number | null; score_two: number | null; winner_registration_id: string | null;
  p04_decision?: KnockoutDecision;
  scheduled_at?: string;
};
type Draw = {
  entrant_count: number; main_round_size: number; preliminary_count: number; bye_count: number;
  bye_entrants: StoredEntrant[]; matches: StoredMatch[];
  p04_revision: number; p04_rules_revision: number; p04_group_revision?: number; p04_group_slots?: string[];
};

const storeEntrant = (entrant: KnockoutEntrant): StoredEntrant => ({
  registration_id: entrant.registrationId, display_name: entrant.displayName, plato_id: entrant.platoId,
});
const readEntrant = (entrant: StoredEntrant): KnockoutEntrant => ({
  registrationId: entrant.registration_id, displayName: entrant.display_name, platoId: entrant.plato_id,
});
const storeSlot = (slot: KnockoutSlot): StoredSlot => slot.kind === 'entrant' ? storeEntrant(slot.entrant)
  : { source_match: slot.matchId, source_outcome: slot.kind };
const readSlot = (slot: StoredSlot): KnockoutSlot => 'registration_id' in slot
  ? { kind: 'entrant', entrant: readEntrant(slot) } : { kind: slot.source_outcome ?? 'winner', matchId: slot.source_match };

function storeDraw(plan: KnockoutPlan, revision: number, rulesRevision: number, groupRevision?: number, groupSlots?: string[]): Draw {
  return {
    entrant_count: plan.entrantCount, main_round_size: plan.mainRoundSize, preliminary_count: plan.preliminaryCount,
    bye_count: plan.byeCount, bye_entrants: plan.byeEntrants.map(storeEntrant),
    p04_revision: revision, p04_rules_revision: rulesRevision, p04_group_revision: groupRevision, p04_group_slots: groupSlots,
    matches: plan.matches.map(match => ({
      key: match.id, round: match.round, stage: match.stage,
      slot_one: storeSlot(match.slotOne), slot_two: storeSlot(match.slotTwo), score_one: match.scoreOne, score_two: match.scoreTwo,
      winner_registration_id: match.winnerRegistrationId, p04_decision: match.recordedDecision, scheduled_at: match.scheduledAt,
    })),
  };
}

function readDraw(draw: Draw): KnockoutPlan {
  return {
    entrantCount: draw.entrant_count, mainRoundSize: draw.main_round_size, preliminaryCount: draw.preliminary_count,
    byeCount: draw.bye_count, byeEntrants: draw.bye_entrants.map(readEntrant),
    matches: draw.matches.map(match => ({
      id: match.key, round: match.round, stage: match.stage, slotOne: readSlot(match.slot_one), slotTwo: readSlot(match.slot_two),
      scoreOne: match.score_one, scoreTwo: match.score_two, winnerRegistrationId: match.winner_registration_id,
      recordedDecision: match.p04_decision, scheduledAt: match.scheduled_at,
    })),
  };
}

export function readVersionedKnockoutDraw(value: unknown): KnockoutPlan | undefined {
  const draw = value as Draw | undefined;
  return draw?.p04_revision && Array.isArray(draw.matches) ? readDraw(draw) : undefined;
}

async function readRoster(query: GroupPgConnection['query'], tournamentId: string) {
  return (await query<StoredEntrant & { player_id: string }>(`
    select id as registration_id,player_id,plato_id,coalesce(nullif(btrim(to_jsonb(r)->>'team_name'),''),nullif(btrim(display_name),''),plato_id) display_name
    from public.registrations r where tournament_id=$1 and status in ('approved','registered') and not is_reserve
    order by id`, [tournamentId])).rows;
}

async function readOfficialGroupSlots(query: GroupPgConnection['query'], tournamentId: string, rules: TournamentRulesV1) {
  const group = await readPostgresGroupStage(query, tournamentId, rules);
  if (!group?.finalized) throw new Error('Official group qualification required');
  const groups = readGroupStage(group);
  if (!groups.length || groups.some(row => !row.complete || row.unresolvedTie ||
      row.officialQualifiers.length !== group.rules.qualifiers)) throw new Error('Incomplete group qualification');
  const byPlayer = new Map((await readRoster(query, tournamentId)).map(row => [row.player_id, readEntrant(row)]));
  const entrants = groups.flatMap(row => row.officialQualifiers.map(qualifier => {
    const entrant = byPlayer.get(qualifier.playerId);
    if (!entrant) throw new Error('Official qualifier is outside the locked roster');
    return entrant;
  }));
  return { revision: group.revision, entrants };
}

type ServerSession = {
  auth: { getUser(): Promise<{ data: { user: { id: string } | null }; error: unknown }> };
};

type Context = {
  query: GroupPgConnection['query']; actor: string; rules: TournamentRulesV1;
  status: string; registrationOpen: boolean; externalSeries: boolean;
};

/** Server-only. Bind a Supabase client carrying the request's authenticated session. */
export function postgresTournamentKnockout(connect: () => Promise<GroupPgConnection>, session: ServerSession) {
  async function transact<T>(tournamentId: string, operation: (context: Context) => Promise<T>, permission: 'results'|'schedule' = 'results'): Promise<T> {
    const { data: { user }, error } = await session.auth.getUser();
    if (error || !user?.id) throw new Error('Authenticated server session required');
    const connection = await connect();
    const query: GroupPgConnection['query'] = (sql, values) => connection.query(sql, values);
    try {
      await query('begin');
      await query("select set_config('request.jwt.claim.sub',$1,true)", [user.id]);
      const event = (await query<{ rules: unknown; status: string; registration_open: boolean; external_series_id:string|null }>(`
        select c.rules,t.status,t.registration_open,c.external_series_id
        from public.tournaments t join private.p02_registration_config c on c.tournament_id=t.id
        where t.id=$1 and c.roster_locked_at is not null and t.status in ('published','ongoing')
          and private.can_manage_tournament_section(t.id,$2)
        for update of t`, [tournamentId,permission])).rows[0];
      const rules = readTournamentRules(event?.rules);
      if (!rules) throw new Error('Opted-in locked roster and scoped results permission required');
      const result = await operation({ query, actor: user.id, rules, status: event.status, registrationOpen: event.registration_open, externalSeries:Boolean(event.external_series_id) });
      await query('commit');
      return result;
    } catch (error) {
      await query('rollback');
      throw error;
    } finally {
      connection.release();
    }
  }

  return {
    createDraw(tournamentId: string, orderedPlayerIds?: readonly string[]) {
      return transact(tournamentId, async ({ query, actor, rules, status, registrationOpen }) => {
        if (registrationOpen || (rules.format === 'knockout_only' && status !== 'published')) {
          throw new Error('Official knockout drawing window is closed');
        }
        if ((await query('select 1 from public.tournament_knockout_draws where tournament_id=$1',[tournamentId])).rows.length) {
          throw new Error('Official knockout draw already exists');
        }
        const group = rules.format === 'groups_knockout' ? await readOfficialGroupSlots(query, tournamentId, rules) : undefined;
        let entrants = group?.entrants;
        if (!entrants) {
          const roster = await readRoster(query, tournamentId);
          if (rules.seeding==='ranked' && orderedPlayerIds !== undefined) {
            if (!Array.isArray(orderedPlayerIds) || orderedPlayerIds.length!==roster.length ||
                new Set(orderedPlayerIds).size!==roster.length ||
                orderedPlayerIds.some(player=>!roster.some(row=>row.player_id===player))) throw new Error('Invalid seeded roster');
            roster.sort((a,b)=>orderedPlayerIds.indexOf(a.player_id)-orderedPlayerIds.indexOf(b.player_id));
          }
          entrants=roster.map(readEntrant);
        }
        const plan = planKnockout(entrants, undefined, rules.knockout.third_place,
          rules.seeding==='ranked' && (Boolean(group)||Boolean(orderedPlayerIds)));
        if (!rules.knockout.allow_bye && plan.byeCount) throw new Error('The rules disallow BYE for this roster size');
        const draw = storeDraw(plan, 1, rules.rules_revision, group?.revision, group?.entrants.map(entrant => entrant.registrationId));
        await query('insert into public.tournament_knockout_draws(tournament_id,draw,locked_by) values ($1,$2,$3)',
          [tournamentId, JSON.stringify(draw), actor]);
        return { plan, revision: 1 };
      });
    },
    scheduleMatch(command: { tournamentId:string; matchId:string; revision:number; scheduledAt:string }) {
      return transact(command.tournamentId,async({query})=>{
        if (!Number.isFinite(Date.parse(command.scheduledAt))) throw new Error('Invalid knockout schedule');
        const row=(await query<{draw:Draw;revision:number}>(
          'select draw,revision from public.tournament_knockout_draws where tournament_id=$1 for update',[command.tournamentId])).rows[0];
        if (!row || row.draw.p04_revision!==row.revision || row.revision!==command.revision) throw new Error('Stale knockout schedule');
        const match=row.draw.matches.find(item=>item.key===command.matchId);
        if (!match || match.p04_decision) throw new Error('Knockout match schedule locked');
        const revision=row.revision+1;
        const draw={...row.draw,p04_revision:revision,matches:row.draw.matches.map(item=>item===match
          ? {...item,scheduled_at:new Date(command.scheduledAt).toISOString()}:item)};
        await query('update public.tournament_knockout_draws set draw=$2,revision=$3,updated_at=clock_timestamp() where tournament_id=$1',
          [command.tournamentId,JSON.stringify(draw),revision]);
      },'schedule');
    },
    saveResult(command: { tournamentId: string; matchId: string; expectedRevision: number; decision: KnockoutDecision; reason?: string }) {
      return transact(command.tournamentId, async ({ query, actor, rules, status, externalSeries }) => {
        if (externalSeries && status!=='ongoing') throw new Error('Official start required');
        const { tournamentId, matchId, expectedRevision, decision } = command;
        const row = (await query<{ revision: number; draw: Draw }>(
          'select revision,draw from public.tournament_knockout_draws where tournament_id=$1 for update', [tournamentId])).rows[0];
        if (!row || row.revision !== expectedRevision || row.draw.p04_revision !== row.revision ||
            row.draw.p04_rules_revision !== rules.rules_revision) throw new Error('Stale or non-versioned knockout draw');
        if (rules.format === 'groups_knockout') {
          const group = await readOfficialGroupSlots(query, tournamentId, rules);
          if (JSON.stringify(group.entrants.map(entrant => entrant.registrationId)) !== JSON.stringify(row.draw.p04_group_slots)) {
            throw new Error('Official group qualification changed after the draw');
          }
        }
        const plan = applyKnockoutDecision(readDraw(row.draw), matchId, rules, decision, command.reason);
        const revision = row.revision + 1;
        const draw = storeDraw(plan, revision, rules.rules_revision, row.draw.p04_group_revision, row.draw.p04_group_slots);
        const resultFields = (match: StoredMatch | undefined, rev: number) => match?.p04_decision ? {
          score_one: match.score_one, score_two: match.score_two, winner_registration_id: match.winner_registration_id,
          decision: match.p04_decision, revision: rev,
        } : null;
        const previous = resultFields(row.draw.matches.find(match => match.key === matchId), row.revision);
        const next = resultFields(draw.matches.find(match => match.key === matchId), revision);
        await query(`insert into public.tournament_knockout_result_history
          (tournament_id,match_key,previous_result,new_result,reason,recorded_by) values($1,$2,$3,$4,$5,$6)`,
        [tournamentId, matchId, previous && JSON.stringify(previous), JSON.stringify(next), command.reason?.trim() || 'Initial result', actor]);
        const updated = await query(`update public.tournament_knockout_draws set draw=$2,revision=$3,updated_at=clock_timestamp()
          where tournament_id=$1 and revision=$4`, [tournamentId, JSON.stringify(draw), revision, expectedRevision]);
        if (updated.rowCount !== 1) throw new Error('Stale knockout draw');
        return { plan, revision };
      });
    },
  };
}
