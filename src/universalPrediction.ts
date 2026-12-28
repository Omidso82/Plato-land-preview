import type { PublishedMatch, PublishedTournament } from './publishedTournament';
import type { ScoreRule } from './tournamentRules';

export type PredictionOption = { id: string; label: string; platoId?:string };
export type PredictionValue = string | [number, number];
export type PredictionSpec =
  | { kind: 'champion'; options: PredictionOption[] }
  | { kind: 'custom'; options: PredictionOption[] }
  | { kind: 'winner' | 'score'; matchId: string; phase: 'group' | 'knockout'; options: PredictionOption[]; scoreRule?:ScoreRule };

export function predictionMatch(doc: PublishedTournament, spec: Extract<PredictionSpec, { matchId: string }>): PublishedMatch | undefined {
  return (spec.phase === 'group' ? doc.groupMatches : doc.knockoutMatches)?.find(match =>
    match.matchId === spec.matchId && spec.options.slice(0, 2).every((option, index) => option.id === match.slots[index].entrant?.publicId && option.label===match.slots[index].entrant?.displayName));
}

export function acceptsPrediction(spec: PredictionSpec, value: unknown): value is PredictionValue {
  if (spec.kind !== 'score') return typeof value === 'string' && spec.options.some(option => option.id === value);
  if(!Array.isArray(value)||value.length!==2||!value.every(score=>Number.isSafeInteger(score)&&score>=0))return false;
  const rule=spec.scoreRule;
  if(!rule)return true; // preserve legacy persisted question constraints
  const [a,b]=value;
  if(![a,b].every(score=>score>=rule.min&&score<=rule.max))return false;
  return a===b?rule.allow_draw:Math.max(a,b)>=rule.winner_min&&Math.min(a,b)<=rule.loser_max;
}

export function officialPredictionValue(doc: PublishedTournament, spec: Exclude<PredictionSpec, {kind: 'custom'}>): PredictionValue | undefined {
  if (spec.kind === 'champion') {
    const champions = doc.podium?.find(rank => rank.placement === 1)?.entrants;
    return doc.status === 'completed' && champions?.length === 1 && spec.options.some(o=>o.id===champions[0].publicId&&o.label===champions[0].displayName) ? champions[0].publicId : undefined;
  }
  const result = predictionMatch(doc, spec)?.result;
  if (!result?.decision) return undefined;
  if (spec.kind === 'score') return acceptsPrediction(spec, result.scores) ? [...result.scores] as [number, number] : undefined;
  if (result.winnerPublicId) return result.winnerPublicId;
  if (result.scores?.[0] != null && result.scores[0] === result.scores[1] && result.decision.method === 'score') return 'draw';
}

export function equalPrediction(left: PredictionValue, right: PredictionValue): boolean {
  return Array.isArray(left) && Array.isArray(right) ? left[0] === right[0] && left[1] === right[1] : left === right;
}

export type PredictionRewards = {
  points: Record<PredictionSpec['kind'],number>;
  overrides: {matchKey:string;winner:number;score:number}[];
  prizes: {rank:number;amount:number;unit:string}[];
  minCorrectPercent:number;
  tiePolicy:'hold'|'shared';
  conditions:string;
  showLeaderboard:boolean;
};
export type PredictionStanding = {name:string;platoId:string|null;points:number;correct:number;submitted:number;rank:number|null;eligible:boolean;tied:boolean;mine:boolean};
export type PredictionRewardState = {settings:PredictionRewards|null;revision:number;locked:boolean;standings?:{resolved:number;total:number;rows:PredictionStanding[];final:boolean;finalPublic?:boolean;finalDigest?:string|null}};
export const emptyPredictionRewards=():PredictionRewards=>({points:{winner:0,score:0,champion:0,custom:0},overrides:[],prizes:[],minCorrectPercent:0,tiePolicy:'hold',conditions:'',showLeaderboard:false});
export function parsePredictionRewards(value:unknown, matchKeys:Set<string>):PredictionRewards|null {
  if(!value||typeof value!=='object')return null;
  const r=value as PredictionRewards;
  const int=(n:unknown,min:number,max:number)=>typeof n==='number'&&Number.isSafeInteger(n)&&n>=min&&n<=max;
  if(!r.points||typeof r.points!=='object'||!(['winner','score','champion','custom'] as const).every(k=>int(r.points[k],0,10000)))return null;
  if(!Array.isArray(r.overrides)||r.overrides.length>512||r.overrides.some(o=>!o||!matchKeys.has(o.matchKey)||!int(o.winner,0,10000)||!int(o.score,0,10000))||new Set(r.overrides.map(o=>o.matchKey)).size!==r.overrides.length)return null;
  if(!Array.isArray(r.prizes)||r.prizes.length>100||r.prizes.some(p=>!p||!int(p.rank,1,100)||!int(p.amount,1,1000000000)||typeof p.unit!=='string'||!p.unit.trim()||p.unit.length>80)||new Set(r.prizes.map(p=>p.rank)).size!==r.prizes.length)return null;
  if(!int(r.minCorrectPercent,0,100)||!['hold','shared'].includes(r.tiePolicy)||typeof r.conditions!=='string'||r.conditions.length>1000||typeof r.showLeaderboard!=='boolean')return null;
  if(r.prizes.length&&!Object.values(r.points).some(p=>typeof p==='number'&&p>0)&&!r.overrides.some(o=>o.winner>0||o.score>0))return null;
  return {points:{winner:r.points.winner,score:r.points.score,champion:r.points.champion,custom:r.points.custom},overrides:r.overrides.map(o=>({matchKey:o.matchKey,winner:o.winner,score:o.score})),prizes:r.prizes.map(p=>({rank:p.rank,amount:p.amount,unit:p.unit.trim()})).sort((a,b)=>a.rank-b.rank),minCorrectPercent:r.minCorrectPercent,tiePolicy:r.tiePolicy,conditions:r.conditions.trim(),showLeaderboard:r.showLeaderboard};
}
export function predictionRewardPoints(r:PredictionRewards,spec:PredictionSpec):number{
  if('matchId' in spec){const override=r.overrides.find(o=>o.matchKey===spec.phase+'|'+spec.matchId);if(override)return override[spec.kind];}
  return r.points[spec.kind];
}
