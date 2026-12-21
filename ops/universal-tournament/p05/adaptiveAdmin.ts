import { aggregateTeamMatch } from '../../../src/teamMatch.ts';
import { resolveKnockoutSlot } from '../../../src/tournamentKnockout.ts';
import type { AdminCommand, AdminEvent, AdminGame, AdminPermission, AdminRosterRow, AdminSeries, AdaptiveSnapshot } from '../../../src/adaptiveTournamentContract.ts';
import { validSeedMetric, validSeedStats, validSeedOrder, type SeedSnapshot } from '../../../src/tournamentSeeding.ts';
import { readTournamentRules } from '../../../src/tournamentRules.ts';
import { readTournamentDraftDetails } from '../../../src/tournamentDraftDetails.ts';
import { readPostgresGroupStage, postgresTournamentGroupStore, writeManagedMatchRows, type GroupPgConnection } from '../../../src/postgresTournamentGroupStore.ts';
import { postgresTournamentKnockout, readVersionedKnockoutDraw } from '../../../src/postgresTournamentKnockout.ts';
import { applyOwnerTieDecision, confirmGroupResults, prepareGroupPlayoff, prepareGroupSchedule, saveGroupResult } from '../../../src/tournamentGroupOperations.ts';

type User = { id: string };
type Session = { auth: { getUser(): Promise<{ data: { user: User | null }; error: unknown }> } };
type Query = GroupPgConnection['query'];
type EventRow = AdminEvent & { registration_open: boolean; roster_locked_at: string | null; rules: unknown; series_id: string | null; external_series_id: string | null; public_bracket: boolean };
const sections: AdminPermission[] = ['registrations','groups','schedule','results'];
const uuid = (value: unknown) => typeof value === 'string' && /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(value);
class AdminError extends Error {
  constructor(public status: number, message: string) { super(message); }
}
const forbidden = () => new AdminError(403, 'برای این عملیات در این مسابقه مجوز ندارید.');
const conflict = (message: string) => new AdminError(409, message);

export function createAdaptiveAdmin(connect: () => Promise<GroupPgConnection>, authenticate: (request: Request) => Session) {
  async function transaction<T>(actor: User, run: (query: Query, owner: boolean) => Promise<T>): Promise<T> {
    const db = await connect();
    try {
      await db.query('begin');
      await db.query("select set_config('request.jwt.claim.sub',$1,true)", [actor.id]);
      const owner = (await db.query<{ owner: boolean }>("select private.has_role(array['owner']) as owner")).rows[0].owner;
      const result = await run((sql, values) => db.query(sql, values), owner);
      await db.query('commit');
      return result;
    } catch (error) {
      await db.query('rollback');
      throw error;
    } finally { db.release(); }
  }

  async function access(query: Query, id: string, lock = false) {
    const event = (await query<EventRow>(`select t.id,t.title,t.status,t.registration_open,
      private.p10_read_display_series(t.id) as "seriesNumber",
      c.rules,c.series_id,c.external_series_id,c.roster_locked_at,t.platform_settings->>'publicBracket' = 'true' as public_bracket
      from private.p02_registration_config c join public.tournaments t on t.id=c.tournament_id
      where t.id=$1 ${lock ? 'for update of t' : ''}`, [id])).rows[0];
    const permissions = (await query<{ permission: AdminPermission }>(`select permission from unnest($2::text[]) permission
      where private.can_manage_tournament_section($1,permission)`, [id,sections])).rows.map(row=>row.permission);
    if (!event || !permissions.length) throw forbidden();
    return { event, permissions };
  }

  function requirePermission(permissions: AdminPermission[], permission: AdminPermission) {
    if (!permissions.includes(permission)) throw forbidden();
  }

  async function snapshot(query: Query, owner: boolean, id: string): Promise<AdaptiveSnapshot> {
    const { event, permissions } = await access(query,id);
    const rules = readTournamentRules(event.rules);
    if (!rules) throw conflict('نسخهٔ قوانین این مسابقه معتبر نیست.');
    const { id: eventId, title, status } = event;
    const pendingMain = permissions.includes('registrations') ? Boolean((await query(
      "select 1 from public.registrations where tournament_id=$1 and status='pending' and not is_reserve limit 1",[id])).rows.length) : undefined;
    const roster = permissions.includes('registrations') ? (await query<AdminRosterRow>(`select r.id,r.player_id,r.display_name,r.plato_id,
      r.status,r.is_reserve,r.reserve_position, private.p02_is_eligible($2,r.plato_id) and not exists (
        select 1 from public.registration_members m where m.registration_id=r.id
          and not private.p02_is_eligible($2,m.plato_id)) as eligible
      from public.registrations r where r.tournament_id=$1
      order by r.is_reserve,r.reserve_position nulls last,r.created_at,r.id`, [id,event.series_id??event.external_series_id])).rows : undefined;
    const seedCandidates = event.roster_locked_at && rules.seeding==='ranked' && permissions.includes(rules.format==='groups_knockout'?'groups':'results')
      ? (await query<NonNullable<AdaptiveSnapshot['seedCandidates']>[number]>(`select player_id,coalesce(nullif(to_jsonb(r)->>'team_name',''),display_name) as display_name,plato_id
        from public.registrations r where tournament_id=$1 and status in ('approved','registered') and not is_reserve
        order by created_at,id`,[id])).rows : undefined;
    const groupSeeding = seedCandidates && rules.format==='groups_knockout' && permissions.includes('groups')
      ? (await query<{ seed: SeedSnapshot | null }>('select private.p09_read_group_seeding($1) as seed',[id])).rows[0]?.seed ?? undefined : undefined;
    const stageAccess = permissions.includes('groups') || permissions.includes('results');
    const scheduleOnlyView = !stageAccess && permissions.includes('schedule');
    const group = stageAccess || scheduleOnlyView ? await readPostgresGroupStage(query,id,rules) : undefined;
    const draw = stageAccess || scheduleOnlyView ? (await query<{ draw: unknown; revision:number }>(
      'select draw,revision from public.tournament_knockout_draws where tournament_id=$1',[id])).rows[0] : undefined;
    const plan = draw && readVersionedKnockoutDraw(draw.draw);
    const schedule: AdaptiveSnapshot['schedule'] = scheduleOnlyView ? [
      ...(group?.matches ?? []).map((match,index) => ({ id:match.id, label:`گروه ${match.groupId} · دور ${match.round} · بازی ${index+1}`, scheduledAt:match.scheduled_at,
        editable:match.status==='scheduled' })),
      ...(plan?.matches ?? []).map(match => ({ id:match.id, label:match.id, scheduledAt:match.scheduledAt,
        editable:!match.recordedDecision, knockoutRevision:draw!.revision })),
    ] : undefined;
    const teams = rules.team && (stageAccess || permissions.includes('registrations')) ? (await query<NonNullable<AdaptiveSnapshot['teams']>[number]>(`select
      r.id as "registrationId",r.player_id as "playerId",coalesce(to_jsonb(r)->>'team_name',r.display_name) as name,
      coalesce((select jsonb_agg(jsonb_build_object('platoId',m.plato_id,'name',coalesce(to_jsonb(m)->>'display_name',m.plato_id),
        'captain',m.is_captain) order by m.is_captain desc,m.plato_id) from public.registration_members m where m.registration_id=r.id),'[]') as members
      from public.registrations r where r.tournament_id=$1 and (r.status in ('approved','registered') or $2)`,
      [id,permissions.includes('registrations')])).rows : undefined;
    const metadata = owner && status==='draft' ? (await query<{
      description:string|null; rules:string|null; prize_details:{text?:string}|null;
      registration_starts_at:Date|string|null; registration_ends_at:Date|string|null; starts_at:Date|string|null; screenshot:boolean;
    }>(`select description,rules,prize_details,registration_starts_at,registration_ends_at,starts_at,
      platform_settings->>'require_profile_screenshot'='true' as screenshot from public.tournaments where id=$1`,[id])).rows[0] : undefined;
    const iso=(value:Date|string|null)=>value?new Date(value).toISOString():null;
    const details=metadata?{description:metadata.description??'',publicRules:metadata.rules??'',prize:metadata.prize_details?.text??'',
      registrationStartsAt:iso(metadata.registration_starts_at),registrationEndsAt:iso(metadata.registration_ends_at),
      startsAt:iso(metadata.starts_at),requireProfileScreenshot:Boolean(metadata.screenshot)}:undefined;
    const capacityManagement = (await query<NonNullable<AdaptiveSnapshot['capacityManagement']>>(
      `select t.capacity,
       (select coalesce(sum(slot_count),0)::int from public.registrations where tournament_id=t.id and status in ('pending','approved','registered') and not is_reserve) as occupied,
       (select count(*)::int from public.registrations where tournament_id=t.id and status='pending' and is_reserve) as reserves,
       ($2::boolean and c.roster_locked_at is null and (t.status='draft' or (t.status='published' and t.registration_open))
        and (t.registration_ends_at is null or t.registration_ends_at>clock_timestamp())
        and (t.starts_at is null or t.starts_at>clock_timestamp())
        and not exists(select from public.tournament_knockout_draws where tournament_id=t.id)
        and not exists(select from private.p03_group_stage where tournament_id=t.id)) as "canEdit",
       ($2::boolean and c.roster_locked_at is null and t.status='published' and (t.starts_at is null or t.starts_at>clock_timestamp())
        and not exists(select from public.tournament_knockout_draws where tournament_id=t.id)
        and not exists(select from private.p03_group_stage where tournament_id=t.id)) as "canWithdraw"
       from public.tournaments t join private.p02_registration_config c on c.tournament_id=t.id where t.id=$1`,[id,owner])).rows[0];
    const publicRulesEdit = owner && status!=='draft' ? (await query<{state:NonNullable<AdaptiveSnapshot['publicRulesEdit']>}>('select private.p11_read_public_rules($1) as state',[id])).rows[0]?.state : undefined;
    return { teams, details, publicRulesEdit, capacityManagement, event:{id:eventId,title,status,seriesNumber:event.seriesNumber}, rules, owner, permissions, roster,
      pendingMain, seedCandidates, groupSeeding, registrationOpen:event.registration_open, registrationPolicyPending:false, officialStartRequired:Boolean(event.external_series_id), rosterLocked:Boolean(event.roster_locked_at),
      publicBracket:Boolean(event.public_bracket), schedule, group:stageAccess ? group : undefined, knockout:stageAccess && plan && draw ? {plan,revision:draw.revision} : undefined };
  }

  async function define(query: Query, actor: User, command: Extract<AdminCommand,{ kind:'define' }>) {
    const rules = readTournamentRules(command.rules);
    const title = typeof command.title === 'string' ? command.title.trim() : '';
    if (!title || title.length > 120 || !rules || (rules.capacity_unit === 'teams' && !rules.team) ||
        (Boolean(command.seriesId)===Boolean(command.gameCode)) ||
        (command.seriesId!==undefined&&!uuid(command.seriesId)) ||
        (command.gameCode!==undefined&&(!/^[a-z][a-z0-9_]{0,31}$/.test(command.gameCode)||command.gameCode!==rules.game_code)) ||
        !Number.isInteger(command.capacity) || command.capacity < 2 || command.capacity > 128) {
      throw new AdminError(400,'عنوان، سری رسمی، ظرفیت یا قوانین معتبر نیست.');
    }
    const series = command.gameCode ? (await query<AdminGame>(`select league_code,game_code,game_label
      from private.p02_league_game where game_code=$1`,[command.gameCode])).rows[0] :
      (await query<AdminSeries>(`select s.id,s.series_number,s.league_code,m.game_code,m.game_label,false as "policyPending"
      from public.plato_land_league_series s join private.p02_league_game m on m.league_code=s.league_code
      where s.id=$1 and s.series_number>=3 and s.lifecycle_status='planned'
        and s.registration_source_table is null and s.registration_source_key is null
      union all select e.*,false from private.p02_external_draft_series() e where e.id=$1`,[command.seriesId])).rows[0];
    if (!series || rules.game_code!==series.game_code) throw new AdminError(400,'بازی با لیگ رسمی انتخاب‌شده سازگار نیست.');
    let details:ReturnType<typeof readTournamentDraftDetails>;
    try { details=readTournamentDraftDetails(command.details); } catch(error) {
      throw new AdminError(400,error instanceof Error?error.message:'جزئیات مسابقه معتبر نیست.');
    }
    const settings = { p05_managed:true, progression:rules.format, capacity_unit:rules.capacity_unit, reserve_enabled:true,
      participation:rules.team?'team':'individual', teamSize:rules.team?.size, teamEntry:'preformed', require_profile_screenshot:details?.requireProfileScreenshot??false, publicBracket:false };
    const id = crypto.randomUUID();
    const base=[id,title,series.game_label,command.capacity,JSON.stringify(settings),actor.id];
    if(details)await query(`insert into public.tournaments(id,title,game_type,status,registration_open,capacity,platform_settings,created_by,
      description,rules,prize_details,registration_starts_at,registration_ends_at,starts_at)
      values($1,$2,$3,'draft',false,$4,$5,$6,$7,$8,$9::jsonb,$10,$11,$12)`,
      [...base,details.description||null,details.publicRules||null,JSON.stringify({text:details.prize}),details.registrationStartsAt,details.registrationEndsAt,details.startsAt]);
    else await query(`insert into public.tournaments(id,title,game_type,status,registration_open,capacity,platform_settings,created_by)
      values($1,$2,$3,'draft',false,$4,$5,$6)`,base);
    await query('select private.p10_activate_auto_series($1,$2::jsonb,$3::uuid)',[id,JSON.stringify(rules),command.seriesId??null]);
    return id;
  }

  async function applyLifecycle(query: Query, owner: boolean, id: string, command: AdminCommand) {
    const { event, permissions } = await access(query,id,true);
    if (command.kind === 'review') {
      requirePermission(permissions,'registrations');
      if (!uuid(command.registrationId) || typeof command.approved !== 'boolean') throw new AdminError(400,'درخواست ثبت‌نام معتبر نیست.');
      const belongs = await query('select 1 from public.registrations where id=$1 and tournament_id=$2',[command.registrationId,id]);
      if (!belongs.rows.length) throw forbidden();
      await query('select public.review_tournament_registration($1,$2)',[command.registrationId,command.approved]);
      return;
    }
    if (command.kind === 'schedule') {
      requirePermission(permissions,'schedule');
      if (!uuid(command.matchId) || typeof command.scheduledAt !== 'string' || !Number.isFinite(Date.parse(command.scheduledAt))) {
        throw new AdminError(400,'زمان یا شناسهٔ بازی معتبر نیست.');
      }
      const updated = await writeManagedMatchRows(query,id,`update public.matches set scheduled_at=$3 where tournament_id=$1
        and id=$2 and p03_group_id is not null and status='scheduled'`,[id,command.matchId,command.scheduledAt]);
      if (updated.rowCount !== 1) throw conflict('زمان فقط برای بازی گروهیِ بدون نتیجه قابل تغییر است.');
      return;
    }
    if (!owner) throw forbidden();
    switch(command.kind) {
      case 'save-group-seeding': {
        requirePermission(permissions,'groups');
        if (!validSeedMetric(command.metric) || !Number.isSafeInteger(command.expectedRevision) || command.expectedRevision<0 ||
            !Array.isArray(command.stats) || command.stats.length<2 || command.stats.length>128 ||
            command.stats.some(row=>!row || !uuid(row.player_id) || !validSeedStats(row)) ||
            !Array.isArray(command.orderedPlayerIds) || !validSeedOrder(command.orderedPlayerIds,command.stats)) {
          throw new AdminError(400,'آمار یا ترتیب سیدها معتبر نیست.');
        }
        await query('select private.p09_save_group_seeding($1,$2,$3,$4::jsonb,$5::jsonb)',
          [id,command.expectedRevision,command.metric,JSON.stringify(command.stats),JSON.stringify(command.orderedPlayerIds)]);
        return;
      }
      case 'resize-capacity': {
        if(!Number.isInteger(command.capacity)||command.capacity<2||command.capacity>128||
           !Number.isInteger(command.expectedCapacity))throw new AdminError(400,'ظرفیت معتبر نیست.');
        await query('select private.p02_resize_capacity($1,$2,$3)',[id,command.expectedCapacity,command.capacity]);
        return;
      }
      case 'record-withdrawal':
        if(!uuid(command.registrationId))throw new AdminError(400,'شناسه ثبت‌نام معتبر نیست.');
        await query('select private.p02_record_withdrawal($1,$2)',[id,command.registrationId]);
        return;
      case 'edit-public-rules': {
        if(event.status!=='published')throw conflict('اصلاح متن قوانین فقط پیش از شروع رسمی مجاز است.');
        if(!Number.isSafeInteger(command.expectedRevision)||command.expectedRevision<0||typeof command.text!=='string'||!command.text.trim()||command.text.length>8000||typeof command.reason!=='string'||!command.reason.trim()||command.reason.length>500)throw new AdminError(400,'متن و دلیل اصلاح معتبر نیست.');
        await query('select private.p11_edit_public_rules($1,$2,$3,$4)',[id,command.expectedRevision,command.text,command.reason]);
        return;
      }
      case 'edit-details': {
        if(event.status!=='draft'||event.registration_open)throw conflict('فقط اطلاعات پیش‌نویس بسته قابل ویرایش است.');
        const title=typeof command.title==='string'?command.title.trim():'';
        if(!title||title.length>120)throw new AdminError(400,'عنوان معتبر نیست.');
        let details:ReturnType<typeof readTournamentDraftDetails>;
        try { details=readTournamentDraftDetails(command.details); } catch(error) {
          throw new AdminError(400,error instanceof Error?error.message:'جزئیات مسابقه معتبر نیست.');
        }
        if(!details)throw new AdminError(400,'جزئیات مسابقه معتبر نیست.');
        const result=await query(`update public.tournaments set title=$2,description=$3,rules=$4,prize_details=$5::jsonb,
          registration_starts_at=$6,registration_ends_at=$7,starts_at=$8,
          platform_settings=jsonb_set(platform_settings,'{require_profile_screenshot}',to_jsonb($9::boolean))
          where id=$1 and status='draft' and not registration_open`,
          [id,title,details.description||null,details.publicRules||null,JSON.stringify({text:details.prize}),
           details.registrationStartsAt,details.registrationEndsAt,details.startsAt,details.requireProfileScreenshot]);
        if(result.rowCount!==1)throw conflict('پیش‌نویس قابل ویرایش نیست.');
        return;
      }
      case 'replace-member':
        if (!uuid(command.registrationId)) throw new AdminError(400,'شناسهٔ تیم معتبر نیست.');
        await query('select private.p05_replace_member($1,$2,$3,$4,$5,$6)',
          [id,command.registrationId,command.previousId,command.nextId,command.name,command.reason]);
        return;
      case 'publish':
        if (event.status !== 'draft') throw conflict('فقط پیش‌نویس آمادهٔ ثبت‌نام می‌شود.');
        await query("update public.tournaments set status='published',registration_open=true where id=$1",[id]);
        return;
      case 'close':
        if (!event.registration_open || event.status!=='published') throw conflict('ثبت‌نام باز نیست.');
        await query('update public.tournaments set registration_open=false where id=$1',[id]);
        return;
      case 'lock':
        if (event.registration_open) throw conflict('ابتدا ثبت‌نام را ببندید.');
        await query('select public.p02_lock_registration_roster($1)',[id]);
        return;
      case 'start':
        if (!event.external_series_id || event.status!=='published' || event.registration_open || !event.roster_locked_at)
          throw conflict('ابتدا ثبت‌نام را ببندید و فهرست را قفل کنید.');
        // The database guard checks the official first stage and revalidates the roster.
        await query("update public.tournaments set status='ongoing',registration_open=false where id=$1",[id]);
        return;
      case 'visibility': {
        if (typeof command.visible !== 'boolean' || !['published','ongoing','completed'].includes(event.status)) throw conflict('وضعیت نمایش معتبر نیست.');
        if (command.visible && !(await query('select 1 from public.tournament_knockout_draws where tournament_id=$1',[id])).rows.length) {
          throw conflict('ابتدا قرعهٔ حذفی را ثبت کنید.');
        }
        await query("update public.tournaments set platform_settings=jsonb_set(platform_settings,'{publicBracket}',to_jsonb($2::boolean)) where id=$1",[id,command.visible]);
        return;
      }
      case 'finish': {
        const row = (await query<{draw:unknown}>('select draw from public.tournament_knockout_draws where tournament_id=$1',[id])).rows[0];
        const plan = row && readVersionedKnockoutDraw(row.draw);
        if ((event.external_series_id ? event.status!=='ongoing' : !['published','ongoing'].includes(event.status)) || !plan?.matches.length ||
            plan.matches.some(match=>!match.winnerRegistrationId)) throw conflict('همهٔ نتایج حذفی و فینال باید تعیین شوند.');
        await query("update public.tournaments set status='completed',registration_open=false,completed_at=clock_timestamp() where id=$1",[id]);
        return;
      }
      case 'archive':
        if (event.status!=='completed') throw conflict('ابتدا پایان مسابقه را ثبت کنید.');
        await query("update public.tournaments set platform_settings=jsonb_set(platform_settings,'{p05_archived}','true') where id=$1",[id]);
        return;
      default: throw new AdminError(400,'عملیات نامعتبر است.');
    }
  }

  return async (request: Request) => {
    try {
      const session = authenticate(request);
      const { data:{user}, error } = await session.auth.getUser();
      if (error || !user || !uuid(user.id)) throw new AdminError(401,'ابتدا وارد حساب کاربری شوید.');
      const id = new URL(request.url).searchParams.get('id');
      if (id !== null && !uuid(id)) throw new AdminError(400,'شناسهٔ مسابقه معتبر نیست.');
      if (request.method === 'GET') {
        return Response.json(await transaction(user, async (query,owner)=>{
          if (id) return snapshot(query,owner,id);
          const events = (await query<AdminEvent>(`select t.id,t.title,t.status,private.p10_read_display_series(t.id) as "seriesNumber" from public.tournaments t
            join private.p02_registration_config c on c.tournament_id=t.id
            where coalesce(t.platform_settings->>'p05_archived','false')<>'true'
              and exists(select from unnest($1::text[]) p where private.can_manage_tournament_section(t.id,p))
            order by t.title`,[sections])).rows;
          const series = owner ? (await query<AdminSeries>(`select s.id,s.series_number,s.league_code,m.game_code,m.game_label,false as "policyPending"
            from public.plato_land_league_series s join private.p02_league_game m on m.league_code=s.league_code
            where s.lifecycle_status='planned' and s.registration_source_table is null and s.registration_source_key is null
              and s.series_number>=3
              and not exists(select 1 from private.p02_registration_config c where c.series_id=s.id)
              and not exists(select 1 from private.p02_legacy_tournament_link l where l.series_id=s.id)
            union all select e.*,false from private.p02_external_draft_series() e
            order by game_label,league_code,series_number`)).rows : [];
          const games=owner?(await query<AdminGame>('select league_code,game_code,game_label from private.p02_league_game order by game_label')).rows:[];
          return {events, owner, series,games};
        }));
      }
      if (request.method !== 'POST') throw new AdminError(405,'روش درخواست پشتیبانی نمی‌شود.');
      const command = await request.json() as AdminCommand;
      if (!command || typeof command.kind !== 'string') throw new AdminError(400,'عملیات معتبر نیست.');
      if (command.kind==='define') return Response.json({id:await transaction(user,(query,owner)=>{
        if (!owner) throw forbidden();
        return define(query,user,command);
      })}, { status:201 });
      if (!id) throw new AdminError(400,'مسابقه را انتخاب کنید.');
      const groupStore = postgresTournamentGroupStore(connect,user.id,command.kind==='groups' ? {revision:command.seedRevision,order:command.orderedPlayerIds} : undefined);
      const knockout = postgresTournamentKnockout(connect,session);
      switch(command.kind) {
        case 'groups': {
          const input = await transaction(user,async(query)=>{
            const {event,permissions}=await access(query,id);
            requirePermission(permissions,'groups');
            const entrants=(await query<{playerId:string;publicId:string;displayName?:string}>(`select player_id as "playerId",
              plato_id as "publicId",coalesce(nullif(to_jsonb(r)->>'team_name',''),display_name) as "displayName" from public.registrations r
              where tournament_id=$1 and status in ('approved','registered') and not is_reserve
              order by created_at,id`,[id])).rows;
            if (readTournamentRules(event.rules)?.seeding === 'ranked') {
              const seeds=command.orderedPlayerIds;
              if (!Array.isArray(seeds) || seeds.length!==entrants.length || new Set(seeds).size!==entrants.length ||
                  seeds.some(seed=>!entrants.some(entrant=>entrant.playerId===seed))) {
                throw new AdminError(400,'ترتیب سیدها باید همهٔ اعضای فهرست تأییدشده را یک‌بار شامل شود.');
              }
              entrants.sort((a,b)=>seeds.indexOf(a.playerId)-seeds.indexOf(b.playerId));
            }
            return {rules:event.rules,entrants,optedIn:true,rosterLocked:Boolean(event.roster_locked_at),
              tournamentStatus:event.status,hasOfficialKnockout:false,existingMatches:[]};
          });
          await prepareGroupSchedule(groupStore,id,()=>Promise.resolve(input));
          break;
        }
        case 'team-result': {
          const state=await transaction(user,(query,owner)=>snapshot(query,owner,id));
          requirePermission(state.permissions,'results');
          if (state.rules.team?.mode!=='member_matrix') throw conflict('قانون نتیجهٔ ترکیبی برای این مسابقه فعال نیست.');
          const match=state.group?.matches.find(row=>row.id===command.matchId);
          const bracket=state.knockout?.plan;
          const knockoutMatch=bracket?.matches.find(row=>row.id===command.matchId);
          const teamPair=command.phase==='group'
            ? [state.teams?.find(team=>team.playerId===match?.player_one_id),state.teams?.find(team=>team.playerId===match?.player_two_id)]
            : knockoutMatch&&bracket ? [knockoutMatch.slotOne,knockoutMatch.slotTwo].map(slot=>
                state.teams?.find(team=>team.registrationId===resolveKnockoutSlot(slot,bracket.matches)?.registrationId)) : [];
          const [a,b]=teamPair;
          if (!a||!b) throw conflict('ابتدا هر دو تیم بازی باید مشخص شوند.');
          const scores=aggregateTeamMatch(state.rules.team,a.members.map(member=>member.platoId),b.members.map(member=>member.platoId),command.legs);
          if (command.phase==='group') {
            await saveGroupResult(groupStore,{...command,tournamentId:id,actorId:user.id,
              result:{kind:'score',scores,teamLegs:command.legs}});
          } else if (command.phase==='knockout') {
            await knockout.saveResult({...command,tournamentId:id,decision:{kind:'score',scores,tiebreak:command.tiebreak,teamLegs:command.legs}});
          } else throw new AdminError(400,'مرحله معتبر نیست.');
          break;
        }
        case 'knockout-schedule': await knockout.scheduleMatch({...command,tournamentId:id}); break;
        case 'group-result':
          if (command.result.kind==='score') await transaction(user,async(query)=>{
            const {event}=await access(query,id);
            if (readTournamentRules(event.rules)?.team?.mode==='member_matrix') throw conflict('نتایج اعضای دو تیم را ثبت کنید.');
          });
          await saveGroupResult(groupStore,{...command,tournamentId:id,actorId:user.id}); break;
        case 'confirm-groups': await confirmGroupResults(groupStore,id,command.expectedRevision); break;
        case 'playoff': await prepareGroupPlayoff(groupStore,id,command.groupId,command.participants,command.expectedRevision); break;
        case 'tie': await applyOwnerTieDecision(groupStore,id,{...command,actorId:user.id}); break;
        case 'draw': {
          const rules=await transaction(user,async(query)=>{
            const {event,permissions}=await access(query,id);
            requirePermission(permissions,'results');
            return readTournamentRules(event.rules);
          });
          if (rules?.format==='knockout_only' && rules.seeding==='ranked' && !command.orderedPlayerIds?.length) {
            throw conflict('ترتیب سیدها را پیش از قرعه مشخص کنید.');
          }
          await knockout.createDraw(id,command.orderedPlayerIds);
          break;
        }
        case 'knockout-result':
          if (command.decision.kind==='score') await transaction(user,async(query)=>{
            const {event}=await access(query,id);
            if (readTournamentRules(event.rules)?.team?.mode==='member_matrix') throw conflict('نتایج اعضای دو تیم را ثبت کنید.');
          });
          await knockout.saveResult({...command,tournamentId:id}); break;
        default: await transaction(user,(query,owner)=>applyLifecycle(query,owner,id,command));
      }
      return Response.json(await transaction(user,(query,owner)=>snapshot(query,owner,id)));
    } catch (error) {
      if (error instanceof AdminError) return Response.json({error:error.message},{status:error.status});
      const code = error && typeof error === 'object' && 'code' in error ? error.code : null;
      const message = error instanceof Error ? error.message : '';
      if (code==='42501' || /permission required|Owner permission/.test(message)) return Response.json({error:'نشست یا مجوز لازم برای این عملیات معتبر نیست.'},{status:403});
      if (message.includes('P11_RULES_STALE')) return Response.json({error:'متن قوانین قبلاً تغییر کرده؛ اطلاعات را تازه کنید.'},{status:409});
      if (message.includes('P11_RULES_NOT_EDITABLE')) return Response.json({error:'اصلاح متن قوانین پس از شروع رسمی مجاز نیست.'},{status:409});
      if (message.includes('P11_RULES_NO_CHANGE')) return Response.json({error:'متن قوانین تغییری نکرده است.'},{status:400});
      if (message.includes('P11_RULES_INVALID')) return Response.json({error:'متن یا دلیل اصلاح معتبر نیست.'},{status:400});
      if (message.includes('P10_PREVIOUS_NOT_STARTED')) return Response.json({error:'ابتدا مسابقهٔ قبلی همین بازی را به شروع رسمی برسانید؛ شمارهٔ سری قابل رد کردن نیست.'},{status:409});
      if (/P10_(?:HISTORY_RECONCILIATION_REQUIRED|CANCELLED_SERIES_REQUIRES_POLICY|SERIES_GAP|SERIES_SELECTION_CHANGED)/.test(message)) return Response.json({error:'ترتیب سری‌های رسمی نیاز به بررسی دارد؛ هیچ سری یا پیش‌نویسی ثبت نشد.'},{status:409});
      if (error instanceof SyntaxError) return Response.json({error:'محتوای درخواست معتبر نیست.'},{status:400});
      return Response.json({error:'عملیات با وضعیت فعلی مسابقه، قوانین یا نسخهٔ نتیجه سازگار نیست. اطلاعات را تازه کنید.'},{status:409});
    }
  };
}
