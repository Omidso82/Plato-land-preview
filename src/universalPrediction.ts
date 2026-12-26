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
