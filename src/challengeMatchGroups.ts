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

export type OwnerMatchGroup='review'|'coordination'|'active'|'settled'|'expired'|'closed';
export type OwnerGroupable=Groupable&{admin_plato:string;admin_name:string;member_plato:string;member_name:string;game:string};
export type OwnerMatchFilter={admin:string;day:string;game:string;status:OwnerMatchGroup|'all';query:string;sort:'newest'|'oldest'};
export const ownerMatchGroups:OwnerMatchGroup[]=['review','coordination','active','settled','expired','closed'];
export const initialOwnerFilter:OwnerMatchFilter={admin:'',day:'',game:'',status:'all',query:'',sort:'newest'};
export const matchSearchKey=(s:string)=>s.normalize('NFKC').trim().toLowerCase().replace(/ي/g,'ی').replace(/ك/g,'ک');
export function ownerMatchGroup(state:string):OwnerMatchGroup{
 return state==='submitted'||state==='disputed'?'review':matchGroup(state);
}
export function ownerMatchRows<T extends OwnerGroupable>(matches:readonly T[],unresolved:readonly T[],start:string,end:string){
 const rows=new Map(matches.map(m=>[m.id,m]));
 for(const m of unresolved)if(m.day>=start&&m.day<=end)rows.set(m.id,m);
 return [...rows.values()].filter(m=>m.day>=start&&m.day<=end);
}
export function ownerFilteredGroups<T extends OwnerGroupable>(rows:readonly T[],filter:OwnerMatchFilter){
 const q=matchSearchKey(filter.query).replace(/^@/,'');
 const selected=rows.filter(m=>(!filter.admin||matchSearchKey(m.admin_plato)===filter.admin)&&(!filter.day||m.day===filter.day)&&(!filter.game||matchSearchKey(m.game)===filter.game)&&(filter.status==='all'||ownerMatchGroup(m.state)===filter.status)&&(!q||[m.member_name,m.member_plato,m.admin_name,m.admin_plato,m.game].some(s=>matchSearchKey(s).includes(q))));
 selected.sort((a,b)=>(filter.sort==='oldest'?1:-1)*(a.day.localeCompare(b.day)||(a.attempt??0)-(b.attempt??0))||a.id.localeCompare(b.id));
 const groups:Record<OwnerMatchGroup,T[]>={review:[],coordination:[],active:[],settled:[],expired:[],closed:[]};
 for(const m of selected)groups[ownerMatchGroup(m.state)].push(m);
 return groups;
}
export function ownerPeriodDays(start:string,end:string){
 const days:string[]=[];const d=new Date(start+'T12:00:00Z');
 for(let i=0;i<31&&Number.isFinite(d.getTime());i++){const iso=d.toISOString().slice(0,10);if(iso>end)break;days.push(iso);d.setUTCDate(d.getUTCDate()+1)}
 return days;
}
