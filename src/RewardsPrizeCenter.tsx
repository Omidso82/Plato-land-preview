import React,{useEffect,useRef,useState} from 'react';
import {PipWallet} from './PipWallet';
import {Gift,RefreshCw} from 'lucide-react';
import {useOptionalAuthProfile} from './AuthProfileContext';
import {supabase} from './supabase';
import {isReadRpc,readWithDeadline} from './readPerformance';
import {collectPrizeRequests,groupPrizeRequests,pendingPrizeCount,previousPrizeMonth} from './rewardsPrizeCenterModel';
import type {PrizeRequest,WheelSnapshot} from './rewardsPrizeCenterModel';
import './rewardsAdmin.css';

const fa=(n:number)=>n.toLocaleString('fa-IR');
const date=(v:string)=>{const d=new Date(v.length===10?v+'T12:00:00Z':v);return Number.isFinite(d.getTime())?d.toLocaleDateString('fa-IR',{timeZone:'Asia/Tehran'}):v;};
const kindLabels:Record<string,string>={bronze:'برنز',silver:'نقره',gold:'طلا',monthly:'جایزه ماهانه',monthly_admin:'جایزه ماهانه ادمین'};
const roleLabels:Record<string,string>={admin:'ادمین',member:'عضو'};
async function prizeRpc<T>(name:string,args:Record<string,unknown>={}):Promise<T>{
 if(!supabase)throw new Error('اتصال سایت برقرار نیست.');
 const query=supabase.rpc(name,args as never);
 const {data,error}=await (isReadRpc(name)?readWithDeadline(signal=>query.abortSignal(signal)):query);
 if(error)throw new Error(error.message);return data as T;
}
function usePrizeSnapshot(owner:boolean,anchor:string|null,reload:number){
 const [pipCount,setPipCount]=useState<number|null>(null);
 const [requests,setRequests]=useState<{rows:PrizeRequest[];complete:boolean}|null>(null);
 const [wheel,setWheel]=useState<WheelSnapshot|null>(null);
 const [requestError,setRequestError]=useState(false),[wheelError,setWheelError]=useState(false);
 const [loading,setLoading]=useState(true);
 useEffect(()=>{
  let stale=false;setRequests(null);setWheel(null);setPipCount(null);setRequestError(false);setWheelError(false);setLoading(true);
  if(!owner){setLoading(false);return;}
  const req=collectPrizeRequests((p_limit,p_offset)=>prizeRpc<PrizeRequest[]>('rewards_manage_requests',{p_limit,p_offset}),()=>stale)
   .then(value=>{if(!stale)setRequests(value);}).catch(()=>{if(!stale)setRequestError(true);});
  const wh=prizeRpc<WheelSnapshot>('rewards_challenge_owner_state',{p_day:anchor,p_offset:0})
   .then(value=>{if(!value||!Array.isArray(value.prizes)||!value.month_start)throw new Error('Invalid wheel response');if(!stale)setWheel(value);}).catch(()=>{if(!stale)setWheelError(true);});
  const pr=prizeRpc<{pending_count:number}>('rewards_pip_owner_state').then(x=>{if(!stale)setPipCount(x.pending_count);}).catch(()=>{});
  void Promise.allSettled([req,wh,pr]).then(()=>{if(!stale)setLoading(false);});
  return()=>{stale=true;};
 },[owner,anchor,reload]);
 const count=requests&&wheel&&pipCount!==null?pendingPrizeCount(requests.rows,wheel.prizes)+pipCount:null;
 const complete=!!requests?.complete&&!!wheel&&wheel.prizes.length<300;
 return {requests,wheel,requestError,wheelError,loading,count,complete};
}
export function PrizeCenterCounter(){
 const auth=useOptionalAuthProfile();const owner=!!auth?.authenticated&&!auth.roleLoading&&auth.role==='مالک کل';
 const {count,complete,loading}=usePrizeSnapshot(owner,null,0);
 return <small aria-live="polite">{!owner?'':loading?'در حال بررسی جوایز…':count===null?'تعداد نیازمند بررسی':(complete?'':'حداقل ')+fa(count)+' در انتظار رسیدگی'}</small>;
}
function PrizeGroup({title,count,children,defaultOpen=false}:{title:string;count:number;children:React.ReactNode;defaultOpen?:boolean}){
 const [open,setOpen]=useState(defaultOpen);const [page,setPage]=useState(0);const all=React.Children.toArray(children);const last=Math.max(0,Math.ceil(all.length/8)-1);const at=Math.min(page,last);
 return <section className="ra-data-card"><button type="button" className="outline-button" style={{width:'100%',display:'flex',justifyContent:'space-between',gap:8}} aria-expanded={open} onClick={()=>setOpen(x=>!x)}><span>{title}</span><strong>{fa(count)} {open?'▾':'◂'}</strong></button>{open&&<div className="ra-records">{all.length?all.slice(at*8,at*8+8):<p className="ra-empty">موردی در این بخش وجود ندارد.</p>}{last>0&&<nav className="ra-pagination" aria-label="صفحه‌بندی جوایز"><button type="button" className="outline-button" disabled={!at} onClick={()=>setPage(at-1)}>قبلی</button><span>{fa(at+1)} از {fa(last+1)}</span><button type="button" className="outline-button" disabled={at===last} onClick={()=>setPage(at+1)}>بعدی</button></nav>}</div>}</section>;
}
export default function RewardsPrizeCenter(){
 const auth=useOptionalAuthProfile();const owner=!!auth?.authenticated&&!auth.roleLoading&&auth.role==='مالک کل';
 const [anchor,setAnchor]=useState<string|null>(null),[reload,setReload]=useState(0);
 const snapshot=usePrizeSnapshot(owner,anchor,reload);
 const {requests,wheel,requestError,wheelError,loading,count,complete}=snapshot;
 const [caps,setCaps]=useState<string[]>([]),[busy,setBusy]=useState(false),[notice,setNotice]=useState(''),[error,setError]=useState('');
 const lock=useRef(false);
 useEffect(()=>{let stale=false;setCaps([]);if(owner)void prizeRpc<{permission_key:string}[]>('rewards_manager_capabilities').then(x=>{if(!stale)setCaps(x.map(c=>c.permission_key));}).catch(()=>{if(!stale)setError('مجوزهای مدیریت دریافت نشد؛ عملیات ثبت غیرفعال است.');});return()=>{stale=true;};},[owner,reload]);
 async function mutate(name:string,args:Record<string,unknown>){
  if(!owner||lock.current||loading)return;
  lock.current=true;setBusy(true);setError('');setNotice('');
  try{await prizeRpc(name,args);setNotice('تصمیم در سرور ثبت شد.');setReload(x=>x+1);}
  catch{setError('ثبت تصمیم ناموفق بود. وضعیت و مجوز را بررسی و تازه‌سازی کنید.');}
  finally{lock.current=false;setBusy(false);}
 }
 function decide(row:PrizeRequest,target:string){
  const review=target!=='delivered';if(!caps.includes(review?'requests.review':'requests.deliver'))return;
  const reason=window.prompt(target==='delivered'?'رسید یا توضیح تحویل واقعی جایزه را وارد کنید:':'دلیل تصمیم را وارد کنید:');
  if(reason?.trim())void mutate('rewards_manage_request',{p_request:row.request_id,p_target:target,p_reason:reason.trim()});
 }
 if(!owner)return null;
 const groups=groupPrizeRequests(requests?.rows||[]);
 const requestRow=(r:PrizeRequest)=><article className="ra-data-card" key={r.request_id}><div className="ra-data-head"><strong>{r.reward_name}</strong><span>{fa(Number(r.points))} امتیاز</span></div><dl className="ra-data-grid"><div><dt>Plato ID</dt><dd><bdi>{r.plato_id||'—'}</bdi></dd></div><div><dt>تاریخ درخواست</dt><dd>{date(r.created_at)}</dd></div></dl><div className="ra-card-actions">{r.status==='pending'&&caps.includes('requests.review')&&<>{[['approved','تأیید'],['rejected','رد'],['cancelled','لغو']].map(([target,label])=><button type="button" className="outline-button" disabled={busy||loading} key={target} onClick={()=>decide(r,target)}>{label}</button>)}</>}{r.status==='approved'&&caps.includes('requests.deliver')&&<button type="button" className="gold-button" disabled={busy||loading} onClick={()=>decide(r,'delivered')}>ثبت تحویل واقعی</button>}</div></article>;
 const wheelPending=wheel?.prizes.filter(p=>!p.delivered&&!p.credited)||[],wheelDelivered=wheel?.prizes.filter(p=>p.delivered)||[],wheelCredited=wheel?.prizes.filter(p=>p.credited)||[];
 return <section className="ra-page" dir="rtl" aria-label="مرکز مدیریت جوایز">
  <header className="ra-hero"><div className="ra-hero-main"><span className="ra-hero-icon"><Gift size={26}/></span><div><h2>مرکز مدیریت جوایز</h2><p>{loading?'در حال دریافت اطلاعات…':count===null?'تعداد کامل در دسترس نیست':(complete?'':'حداقل ')+fa(count)+' مورد در انتظار رسیدگی'}</p></div></div><button type="button" className="outline-button" disabled={busy||loading} onClick={()=>{setError('');setNotice('');setReload(x=>x+1);}}><RefreshCw size={17}/> به‌روزرسانی</button></header>
  {notice&&<p role="status" className="ra-message ra-success">{notice}</p>}{error&&<p role="alert" className="auth-inline-error ra-message">{error}</p>}
  {requestError&&<p role="alert">دریافت درخواست‌های امتیازی ناموفق بود. به‌روزرسانی کنید.</p>}
  {requests&&!requests.complete&&<p role="alert">سقف فهرست درخواست‌ها رسیده است؛ شمارش حداقلی است.</p>}
  {requests&&<><h3>جوایز امتیازی باشگاه</h3><PrizeGroup title="درخواست‌های جدید و در انتظار تأیید" count={groups.pending.length} defaultOpen>{groups.pending.map(requestRow)}</PrizeGroup><PrizeGroup title="تأییدشده در انتظار تحویل" count={groups.approved.length} defaultOpen>{groups.approved.map(requestRow)}</PrizeGroup><PrizeGroup title="تحویل‌شده" count={groups.delivered.length}>{groups.delivered.map(requestRow)}</PrizeGroup><PrizeGroup title="ردشده" count={groups.rejected.length}>{groups.rejected.map(requestRow)}</PrizeGroup><PrizeGroup title="لغوشده" count={groups.cancelled.length}>{groups.cancelled.map(requestRow)}</PrizeGroup>{groups.other.length>0&&<PrizeGroup title="وضعیت‌های نیازمند بررسی" count={groups.other.length}>{groups.other.map(requestRow)}</PrizeGroup>}</>}
  {wheelError&&<p role="alert">دریافت جوایز گردونه ناموفق بود. به‌روزرسانی کنید.</p>}
  {wheel&&<><h3>جوایز گردونه</h3>{wheel.prizes.length>=300&&<p role="alert">سقف دریافت جوایز گردونه رسیده است؛ تعداد نمایش‌داده‌شده حداقلی است.</p>}<PrizeGroup title="در انتظار واریز به کیف پیپ (همه دوره‌ها)" count={wheelPending.length} defaultOpen>{wheelPending.map(p=><article key={p.id} className="ra-data-card"><div className="ra-data-head"><strong>{p.name||'عضو غیرفعال'} · <bdi>{p.plato_id||'—'}</bdi></strong><span>{fa(p.pip)} پیپ</span></div><p>{kindLabels[p.kind]||p.kind} · {roleLabels[p.role]||p.role} · {date(p.earned_day)}</p><button type="button" className="gold-button" disabled={busy||loading} onClick={()=>{if(window.confirm('واریز این جایزه به کیف پیپ بازیکن؟'))void mutate('rewards_pip_owner_credit',{p_prize:p.id});}}>واریز به کیف پیپ</button></article>)}</PrizeGroup>
  <PrizeGroup title="پیپ‌های واریزشده در دوره انتخابی" count={wheelCredited.length}>{wheelCredited.map(p=><article key={p.id} className="ra-data-card"><strong>{p.name||'عضو'} · <bdi>{p.plato_id||'—'}</bdi> · {fa(p.pip)} پیپ</strong><p>{date(p.earned_day)}</p></article>)}</PrizeGroup>
  <div className="ra-data-card"><strong>سوابق تحویل گردونه: {date(wheel.month_start)} تا {date(wheel.month_end)}</strong><div className="ra-card-actions"><button type="button" className="outline-button" disabled={busy||loading} onClick={()=>setAnchor(previousPrizeMonth(wheel.month_start))}>ماه قبل</button><button type="button" className="outline-button" disabled={busy||loading||anchor===null} onClick={()=>setAnchor(null)}>ماه جاری</button></div></div>
  <PrizeGroup title="جوایز تحویل‌شده گردونه در دوره انتخابی" count={wheelDelivered.length}>{wheelDelivered.map(p=><article key={p.id} className="ra-data-card"><div className="ra-data-head"><strong>{p.name||'عضو غیرفعال'} · <bdi>{p.plato_id||'—'}</bdi></strong><span>{fa(p.pip)} پیپ</span></div><p>{kindLabels[p.kind]||p.kind} · {roleLabels[p.role]||p.role} · {date(p.earned_day)}</p></article>)}</PrizeGroup></>}
 <PipWallet owner onChanged={()=>setReload(x=>x+1)}/>
 </section>;
}
