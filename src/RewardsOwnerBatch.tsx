import React,{useEffect,useRef,useState} from 'react';
type Row=Record<string,unknown>;
type Item={plato_id:string;display_name:string;available:number;points:number;note:string};
type Batch={id:string;digest:string;event_date:string;title:string;total_points:number;expires_at:string;items:Item[]};
const fa=new Intl.NumberFormat('fa-IR');
const fmt=(n:number)=>fa.format(n);
const dateText=(s:string)=>{try{return new Intl.DateTimeFormat('fa-IR-u-ca-persian',{dateStyle:'long',timeZone:'Asia/Tehran'}).format(new Date(s+'T12:00:00Z'));}catch{return s;}};
function parseBatchList(raw:unknown):Batch[]{
 if(!Array.isArray(raw)) throw new Error('Invalid batch list');
 return raw.map((entry:unknown)=>{
  const r=entry as Row;
  if(!r||typeof r.id!=='string'||typeof r.digest!=='string'||! /^[0-9a-f]{64}$/.test(r.digest)||typeof r.title!=='string'||typeof r.event_date!=='string'||! /^\d{4}-\d{2}-\d{2}$/.test(r.event_date)||typeof r.expires_at!=='string'||!Array.isArray(r.items))throw new Error('Invalid batch');
  const items=r.items.map((entry:unknown)=>{
    const v=entry as Row,available=Number(v?.available),points=Number(v?.points);
    if(!v||typeof v.plato_id!=='string'||typeof v.display_name!=='string'||typeof v.note!=='string'||!Number.isSafeInteger(available)||available<0||!Number.isSafeInteger(points)||points<1||!Number.isSafeInteger(available+points))throw new Error('Invalid item');
    return {plato_id:v.plato_id,display_name:v.display_name,available,points,note:v.note};
  });
  const total=Number(r.total_points);
  if(!items.length||!Number.isSafeInteger(total)||items.reduce((sum,i)=>sum+i.points,0)!==total)throw new Error('Invalid batch total');
  return {id:r.id,digest:r.digest,event_date:r.event_date,title:r.title,total_points:total,expires_at:r.expires_at,items};
 });
}
export default function RewardsOwnerBatch({rpc}:{rpc:(name:string,args?:Record<string,unknown>)=>Promise<unknown>}){
 const [open,setOpen]=useState(false),[batches,setBatches]=useState<Batch[]>([]),[busy,setBusy]=useState(false),[error,setError]=useState(''),[notice,setNotice]=useState('');
 const locked=useRef(false),mounted=useRef(true);
 useEffect(()=>{mounted.current=true;return()=>{mounted.current=false;};},[]);
 const load=async()=>{if(locked.current)return;locked.current=true;setBusy(true);setError('');try{const next=parseBatchList(await rpc('rewards_club_award_batch_list'));if(mounted.current)setBatches(next);}catch{if(mounted.current){setBatches([]);setError('دریافت بسته‌ها موفق نبود. دسترسی مالک و وضعیت سرویس را بررسی کنید.');}}finally{locked.current=false;if(mounted.current)setBusy(false);}};
 const decide=async(b:Batch,approve:boolean)=>{if(locked.current)return;const prompt=approve?'ثبت نهایی '+fmt(b.total_points)+' امتیاز برای '+fmt(b.items.length)+' بازیکن در '+dateText(b.event_date)+'؟':'این بسته بدون ثبت امتیاز رد شود؟';if(!window.confirm(prompt))return;locked.current=true;setBusy(true);setError('');setNotice('');
 try{
  const result=await rpc('rewards_club_award_batch_decide',{p_batch:b.id,p_digest:b.digest,p_approve:approve}) as Row;
  const allowed=approve?['applied','already_applied']:['rejected','already_rejected'];
  if(!result||!allowed.includes(String(result.status))||Number(result.points)!==(approve?b.total_points:0))throw new Error('Unexpected outcome');
  if(mounted.current){setNotice(approve?'بسته با موفقیت ثبت شد: '+fmt(b.total_points)+' امتیاز.':'بسته رد شد؛ هیچ امتیازی ثبت نشد.');setBatches(prev=>prev.filter(x=>x.id!==b.id));}
 }catch{if(mounted.current){setError('نتیجه قطعی تأیید نشد. ابتدا فهرست را به‌روزرسانی کنید؛ اگر موجودی یا شناسه تغییر کرده باشد، بسته جدید لازم است.');}}
 finally{locked.current=false;if(mounted.current)setBusy(false);}
 };
 return <section className="form-panel" aria-label="ثبت گروهی امتیاز چالش‌ها">
   <button type="button" className="outline-button" disabled={busy} aria-expanded={open} onClick={()=>{setOpen(v=>!v);if(!open)void load();}}>{open?'بستن بسته‌های امتیاز':'مشاهده بسته‌های امتیاز در انتظار تأیید'}</button>
   {open&&<><h3>بسته‌های امتیاز چالش‌ها</h3><button type="button" className="outline-button small" disabled={busy} onClick={()=>void load()}>به‌روزرسانی</button>
    {busy&&<p role="status">در حال بررسی…</p>}{error&&<p role="alert" className="info-note">{error}</p>}{notice&&<p role="status" className="info-note">{notice}</p>}
    {!busy&&!error&&!batches.length&&<p>بسته‌ای در انتظار تأیید نیست.</p>}
    {batches.map(b=><div key={b.id} className="form-panel"><h4>{b.title}</h4><p>{dateText(b.event_date)} · {fmt(b.items.length)} بازیکن · {fmt(b.total_points)} امتیاز</p>
      {b.items.map(i=><div key={i.plato_id} style={{borderBottom:'1px solid rgba(180,150,90,.25)',paddingBlock:8}}><strong>{i.display_name} — <bdi>{i.plato_id}</bdi></strong><p>افزایش {fmt(i.points)} امتیاز · موجودی {fmt(i.available)} ← {fmt(i.available+i.points)}</p><p>{i.note}</p></div>)}
      <button type="button" className="gold-button" disabled={busy} onClick={()=>void decide(b,true)}>تأیید و ثبت همه امتیازها</button><button type="button" className="outline-button" disabled={busy} onClick={()=>void decide(b,false)}>رد بسته</button></div>)}</>}
 </section>;
}
