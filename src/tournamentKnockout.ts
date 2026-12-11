// Pure planner; persist only after registration closes and owner confirms.
export type KnockoutSlot = {playerId:string} | {winnerOf:string};
export type KnockoutMatch = {id:string;round:number;slots:[KnockoutSlot,KnockoutSlot]};
export function planKnockout(ids:readonly string[], random:()=>number=Math.random) {
 if(ids.length<2 || ids.some(id=>!id.trim()) || new Set(ids).size!==ids.length) throw new Error('Invalid entrant roster');
 const shuffled=[...ids];
 for(let i=shuffled.length-1;i>0;i--){const u=random();if(!Number.isFinite(u)||u<0||u>=1)throw new Error('Invalid random source');const j=Math.floor(u*(i+1));[shuffled[i],shuffled[j]]=[shuffled[j],shuffled[i]];}
 const p=2**Math.floor(Math.log2(ids.length)), extra=ids.length-p;
 const matches:KnockoutMatch[]=[];
 let slots:KnockoutSlot[]=[];
 for(let i=0;i<extra;i++){const id='PRE-'+(i+1);matches.push({id,round:0,slots:[{playerId:shuffled[2*i]},{playerId:shuffled[2*i+1]}]});slots.push({winnerOf:id});}
 slots.push(...shuffled.slice(2*extra).map(playerId=>({playerId})));
 for(let i=slots.length-1;i>0;i--){const u=random();if(!Number.isFinite(u)||u<0||u>=1)throw new Error('Invalid random source');const j=Math.floor(u*(i+1));[slots[i],slots[j]]=[slots[j],slots[i]];}
 for(let round=1;slots.length>1;round++){const next:KnockoutSlot[]=[];for(let i=0;i<slots.length;i+=2){const id='R'+slots.length+'-'+(i/2+1);matches.push({id,round,slots:[slots[i],slots[i+1]]});next.push({winnerOf:id});}slots=next;}
 return {entrantCount:ids.length,mainRoundSize:p,preliminaryCount:extra,directEntrants:shuffled.slice(2*extra),matches};
}
