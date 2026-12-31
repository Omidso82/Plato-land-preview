export type MatchGroup='coordination'|'active'|'settled'|'expired'|'closed';
export type MatchFilter='all'|'today'|'yesterday';
export type Groupable={id:string;day:string;state:string;winner:'member'|'admin'|null;points:number;attempt?:number};
export const matchGroups:MatchGroup[]=['coordination','active','settled','expired','closed'];
export function matchGroup(state:string):MatchGroup {
 switch(state){
 case 'reserved':return 'coordination';
 case 'settled':return 'settled';
 case 'expired':return 'expired';
 case 'void':case 'rerolled':return 'closed';
 default:return 'active'; // Preserve started/submitted/disputed and any future status for review.
 }
}
export function yesterday(today:string):string {
 const d=new Date(today+'T00:00:00Z');
 if(!Number.isFinite(d.getTime()))return '';
 d.setUTCDate(d.getUTCDate()-1);
 return d.toISOString().slice(0,10);
}
export function groupMatches<T extends Groupable>(matches:readonly T[],today:string,filter:MatchFilter,current?:T|null){
 const unique=new Map(matches.map(m=>[m.id,m]));
 if(current)unique.set(current.id,current);
 const selected=filter==='today'?today:filter==='yesterday'?yesterday(today):null;
 const rows=[...unique.values()].filter(m=>selected===null||m.day===selected).sort((a,b)=>b.day.localeCompare(a.day)||(b.attempt??0)-(a.attempt??0));
 const groups:Record<MatchGroup,T[]>={coordination:[],active:[],settled:[],expired:[],closed:[]};
 for(const m of rows)groups[matchGroup(m.state)].push(m);
 return groups;
}
export function memberTotals(rows:readonly Groupable[]){
 return {wins:rows.filter(m=>m.state==='settled'&&m.winner==='member').length,losses:rows.filter(m=>m.state==='settled'&&m.winner==='admin').length,points:rows.filter(m=>m.state==='settled'&&m.winner==='member').reduce((n,m)=>n+m.points,0)};
}
