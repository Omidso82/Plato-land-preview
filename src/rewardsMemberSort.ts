type Row=Record<string,unknown>;
export type MemberSort='default'|'name_asc'|'name_desc'|'points_asc'|'points_desc'|'id_asc'|'id_desc';
export const memberSortOptions:ReadonlyArray<{value:MemberSort;label:string}>=[
 {value:'default',label:'ترتیب پیش‌فرض (جدیدترین)'},
 {value:'name_asc',label:'نام (الف تا ی / A تا Z)'},
 {value:'name_desc',label:'نام (ی تا الف / Z تا A)'},
 {value:'points_desc',label:'امتیاز قابل‌استفاده (بیشترین)'},
 {value:'points_asc',label:'امتیاز قابل‌استفاده (کمترین)'},
 {value:'id_asc',label:'Plato ID (صعودی)'},
 {value:'id_desc',label:'Plato ID (نزولی)'},
];
const label=(v:unknown)=>typeof v==='string'?v.trim():'';
const collator=new Intl.Collator('fa',{numeric:true,sensitivity:'base'});
const id=(r:Row)=>label(r.plato_id)||label(r.verified_plato_id);
export function sortClubMembers(rows:Row[],sort:MemberSort):Row[]{
 if(sort==='default')return rows;
 const direction=sort.endsWith('_desc')?-1:1;
 return [...rows].sort((a,b)=>{
  const x=sort.startsWith('points')?Number(a.available??0):sort.startsWith('name')?label(a.display_name):id(a);
  const y=sort.startsWith('points')?Number(b.available??0):sort.startsWith('name')?label(b.display_name):id(b);
  if(typeof x==='string'&&typeof y==='string'){
   if(!x||!y){if(x!==y)return x?-1:1;}
   const order=collator.compare(x,y);if(order)return direction*order;
  }else if(typeof x==='number'&&typeof y==='number'&&x!==y)return direction*(x-y);
  return collator.compare(label(a.player_id),label(b.player_id));
 });
}
// Read all owner-authorized pages, publishing no incomplete list on failure.
export async function loadAllClubMembers(fetchPage:(offset:number)=>Promise<Row[]>,isLive:()=>boolean):Promise<Row[]|null>{
 const byId=new Map<string,Row>();
 for(let offset=0;offset<=100000;offset+=100){
  if(!isLive())return null;
  const batch=await fetchPage(offset);
  if(!isLive())return null;
  for(const record of batch){
   const key=label(record.player_id);
   if(!key)throw new Error('شناسه عضو معتبر نیست.');
   if(byId.has(key))throw new Error('فهرست اعضا در حال تغییر است؛ دوباره به‌روزرسانی کنید.');
   byId.set(key,record);
  }
  if(batch.length<100)return [...byId.values()];
 }
 throw new Error('دریافت کامل فهرست اعضا امکان‌پذیر نبود.');
}
