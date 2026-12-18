import type { SeedCandidate, SeedSnapshot, SeedStats, SeedMetric } from './tournamentSeeding';
import type { TeamLeg } from './teamMatch';
import type { TournamentRulesV1 } from './tournamentRules';
import type { GroupResultInput, GroupStage } from './tournamentGroupStage';
import type { KnockoutDecision, KnockoutPlan } from './tournamentKnockout';

export type AdminPermission = 'registrations' | 'groups' | 'schedule' | 'results';
export type AdminSeries = { id:string; series_number:number; league_code:string; game_code:string; game_label:string; policyPending?:boolean };
export type AdminGame = { game_code:string; game_label:string; league_code:string };
export type AdminEvent = { id: string; title: string; status: string; seriesNumber?: number | null };
export type AdminRosterRow = {
  id: string; player_id: string; display_name: string; plato_id: string; status: string;
  is_reserve: boolean; reserve_position: number | null; eligible: boolean;
};
export type AdaptiveSnapshot = {
  event: AdminEvent;
  details?: TournamentDraftDetails;
  publicRulesEdit?: { text:string; revision:number; canEdit:boolean; history:{revision:number;before:string;after:string;reason:string;changedAt:string;notified:number}[] };
  capacityManagement?: { capacity:number; occupied:number; reserves:number; canEdit:boolean; canWithdraw:boolean };
  rules: TournamentRulesV1;
  owner: boolean;
  permissions: AdminPermission[];
  registrationOpen: boolean;
  registrationPolicyPending?: boolean;
  officialStartRequired?: boolean;
  rosterLocked: boolean;
  pendingMain?: boolean;
  publicBracket: boolean;
  roster?: AdminRosterRow[];
  teams?: { registrationId:string; playerId:string; name:string; members:{platoId:string;name:string;captain:boolean}[] }[];
  seedCandidates?: SeedCandidate[];
  groupSeeding?: SeedSnapshot;
  schedule?: {
    id: string;
    label: string;
    scheduledAt?: string | null;
    editable: boolean;
    knockoutRevision?: number;
  }[];
  group?: GroupStage;
  knockout?: { plan: KnockoutPlan; revision: number };
};
type MatchCommand = { matchId: string; expectedRevision: number; reason?: string };
export type TournamentDraftDetails = {
  description?: string; publicRules?: string; prize?: string;
  registrationStartsAt?: string | null; registrationEndsAt?: string | null; startsAt?: string | null;
  requireProfileScreenshot?: boolean;
};
export type AdminCommand =
  | { kind: 'define'; title: string; capacity: number; seriesId?: string; gameCode?: string; rules: TournamentRulesV1; details?: TournamentDraftDetails }
  | { kind: 'edit-details'; title: string; details: TournamentDraftDetails }
  | { kind: 'edit-public-rules'; expectedRevision:number; text:string; reason:string }
  | { kind: 'resize-capacity'; expectedCapacity:number; capacity:number }
  | { kind: 'record-withdrawal'; registrationId:string }
  | { kind: 'publish' | 'close' | 'lock' | 'start' | 'finish' | 'archive' }
  | { kind: 'visibility'; visible: boolean }
  | { kind: 'review'; registrationId: string; approved: boolean }
  | { kind:'replace-member'; registrationId:string; previousId:string; nextId:string; name:string; reason:string }
  | ({ kind:'team-result'; phase:'group'|'knockout'; legs:TeamLeg[]; expectedStageRevision?:number;
       tiebreak?:readonly [number,number] } & MatchCommand)
  | {kind:'draw'; orderedPlayerIds?:string[]}
  | { kind: 'groups'; orderedPlayerIds?: string[]; seedRevision?: number }
  | { kind: 'save-group-seeding'; expectedRevision: number; metric: SeedMetric; stats: SeedStats[]; orderedPlayerIds: string[] }
  | {kind:'knockout-schedule'; matchId:string; scheduledAt:string; revision:number}
  | { kind: 'schedule'; matchId: string; scheduledAt: string }
  | { kind: 'confirm-groups'; expectedRevision: number }
  | { kind: 'playoff'; groupId: string; participants: readonly [string,string]; expectedRevision: number }
  | { kind: 'tie'; groupId: string; order: string[]; expectedRevision: number; reason: string; evidenceRef: string }
  | ({ kind: 'group-result'; result: GroupResultInput; expectedStageRevision?: number } & MatchCommand)
  | ({ kind: 'knockout-result'; decision: KnockoutDecision } & MatchCommand);
