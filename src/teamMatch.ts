import type { TeamRules } from './tournamentRules.ts';

export type TeamLeg = { first: string; second: string } & (
  { scores: readonly [number,number]; forfeitWinner?: never } |
  { forfeitWinner: 0|1; scores?: never }
);

/** Computes each approved member-vs-member pairing once. Team rules define the aggregate. */
export function aggregateTeamMatch(policy: TeamRules, first: readonly string[], second: readonly string[], legs: readonly TeamLeg[]): [number,number] {
  if (policy.mode!=='member_matrix' || !policy.aggregation || first.length!==policy.size || second.length!==policy.size ||
      new Set([...first,...second]).size!==first.length+second.length ||
      !Array.isArray(legs) || legs.length!==first.length*second.length) throw new Error('Incomplete team matrix');
  const required=new Set(first.flatMap(a=>second.map(b=>JSON.stringify([a,b]))));
  const result:[number,number]=[0,0];
  for (const leg of legs) {
    if (!leg || !required.delete(JSON.stringify([leg.first,leg.second]))) throw new Error('Invalid or repeated member pairing');
    let scores = leg.scores;
    if (leg.forfeitWinner !== undefined) {
      const award=policy.member_forfeit_score;
      if (!award || scores !== undefined || ![0,1].includes(leg.forfeitWinner)) throw new Error('Member forfeit is not configured');
      scores=leg.forfeitWinner===0?award:[award[1],award[0]];
    }
    if (!Array.isArray(scores) || scores.length!==2 ||
        scores.some((score:number)=>!Number.isInteger(score)||score<0||score>policy.member_score_max!)) {
      throw new Error('Invalid member score');
    }
    const [a,b]=scores;
    if (policy.aggregation==='total_score') {result[0]+=a;result[1]+=b;}
    else if (a!==b) result[a>b?0:1]++;
  }
  return result;
}
