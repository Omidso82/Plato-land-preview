export type PrizeRequest={request_id:string;reward_name:string;plato_id:string|null;status:string;points:number;created_at:string};
export type WheelPrize={id:string;name:string|null;plato_id:string|null;role:string;kind:string;pip:number;earned_day:string;delivered:boolean;credited?:boolean};
export type WheelSnapshot={month_start:string;month_end:string;prizes:WheelPrize[]};
export function groupPrizeRequests(rows:PrizeRequest[]){
 const groups={pending:[] as PrizeRequest[],approved:[] as PrizeRequest[],delivered:[] as PrizeRequest[],rejected:[] as PrizeRequest[],cancelled:[] as PrizeRequest[],other:[] as PrizeRequest[]};
 for(const row of rows){switch(row.status){case 'pending':case 'approved':case 'delivered':case 'rejected':case 'cancelled':groups[row.status].push(row);break;default:groups.other.push(row);}}
 return groups;
}
export function pendingPrizeCount(requests:PrizeRequest[],wheel:WheelPrize[]){
 return requests.filter(r=>r.status==='pending'||r.status==='approved').length+wheel.filter(p=>!p.delivered&&!p.credited).length;
}
export async function collectPrizeRequests(load:(limit:number,offset:number)=>Promise<PrizeRequest[]>,cancelled:()=>boolean=()=>false){
 const unique=new Map<string,PrizeRequest>(); 
 for(let offset=0;offset<=10000;offset+=100){
  if(cancelled())throw new Error('cancelled');
  const batch=await load(100,offset);
  if(!Array.isArray(batch))throw new Error('Invalid request response');
  for(const row of batch){if(!row.request_id)throw new Error('Invalid request identity');unique.set(row.request_id,row);}
  if(batch.length<100)return {rows:[...unique.values()],complete:true};
 }
 return {rows:[...unique.values()],complete:false};
}
export function previousPrizeMonth(start:string){const date=new Date(start+'T12:00:00Z');date.setUTCDate(date.getUTCDate()-1);return date.toISOString().slice(0,10);}
