export type ExactScore = { players: [string,string]; target: number };
export function validConfig(c: ExactScore): boolean {
 return Number.isSafeInteger(c.target) && c.target >= 1 && c.target <= 99 && Array.isArray(c.players) && c.players.length===2 && c.players.every(p=>typeof p==='string' && !!p.trim()) && c.players[0].trim().toLowerCase()!==c.players[1].trim().toLowerCase();
}
export function scoreOption(c: ExactScore,a:number,b:number): string | null {
 if(!validConfig(c)||!Number.isSafeInteger(a)||!Number.isSafeInteger(b)||a<0||b<0||Math.max(a,b)!==c.target||a===b)return null;
 return `${a>b?c.players[0]:c.players[1]} | ${Math.max(a,b)}-${Math.min(a,b)}`;
}
export function scoreOptions(c: ExactScore): string[] {
 if(!validConfig(c))throw new Error('Invalid exact score configuration');
 return Array.from({length:c.target},(_,i)=>[scoreOption(c,c.target,i)!,scoreOption(c,i,c.target)!]).flat();
}
export function actualOption(c:ExactScore, players:[string,string],a:unknown,b:unknown):string|null {
 if(typeof a!=='number'||typeof b!=='number')return null;
 const norm=(s:string)=>s.trim().toLowerCase();
 if(norm(players[0])===norm(c.players[0])&&norm(players[1])===norm(c.players[1]))return scoreOption(c,a,b);
 if(norm(players[1])===norm(c.players[0])&&norm(players[0])===norm(c.players[1]))return scoreOption(c,b,a);
 return null;
}
export function eligibleExact(entries:{id:string;prediction:string}[],actual:string|null):string[]{
 return actual===null?[]:[...new Set(entries.filter(e=>e.prediction===actual).map(e=>e.id))];
}

export function walkoverResult(participants:number){return {status:'published' as const,method:'exact_score',cancelled_reason:'walkover',winner_plato_ids:[] as string[],prize_winner_plato_id:'',correct_count:0,total_questions:0,wrong_count:0,total_participants:participants,prize_description:''};}
