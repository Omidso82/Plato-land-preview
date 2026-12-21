import React,{useEffect,useState} from 'react';
import {formatIranDate,formatIranDateTime} from './iranDate';
type Row=Record<string,unknown>;
type Props={playerId:string;rpc:(name:string,args:Record<string,unknown>)=>Promise<unknown>};
const fa=new Intl.NumberFormat('fa-IR');
const pageSize=5;
const reasons:Record<string,string>={daily_activity:'فعالیت روزانه',profile_photo:'اولین عکس پروفایل',tournament_registration:'ثبت‌نام قطعی مسابقه',tournament_no_show:'عدم حضور در بازی',tournament_withdrawal:'انصراف غیرمجاز',challenge_award:'برنده چالش',manual_credit:'امتیاز دستی',manual_debit:'کسر دستی',correction:'اصلاح امتیاز',reward_reservation:'رزرو جایزه',reward_release:'بازگشت رزرو',reward_delivery:'دریافت جایزه'};
const sources:Record<string,string>={scanner:'اسکنر',telegram:'تلگرام',owner:'مالک',tournament:'مسابقات',profile:'پروفایل'};
const text=(v:unknown)=>typeof v==='string'?v.trim():'';
const prose=(v:unknown)=>text(v).replace(/\d/g,d=>'۰۱۲۳۴۵۶۷۸۹'[Number(d)]);
function signed(v:unknown){if(typeof v==='number'&&!Number.isSafeInteger(v)||typeof v!=='number'&&typeof v!=='string'||! /^-?\d+$/.test(String(v)))return '—';const n=BigInt(v as number|string);return (n>0n?'+':'')+fa.format(n)}
function fmtDate(v:unknown){return typeof v==='string'&&Number.isFinite(Date.parse(v))?formatIranDateTime(v):'—'}
function eventDate(v:unknown){return typeof v==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v+'T12:00:00Z'))?formatIranDate(v+'T12:00:00Z'):''}
export default function RewardsMemberLedger({playerId,rpc}:Props){
 const [page,setPage]=useState(0),[retry,setRetry]=useState(0),[data,setData]=useState<Row[]>([]),[busy,setBusy]=useState(true),[error,setError]=useState(false);
 useEffect(()=>{let active=true;setBusy(true);setError(false);setData([]);
  void rpc('rewards_cm115_owner_member_history',{p_player:playerId,p_limit:pageSize+1,p_offset:page*pageSize}).then(result=>{
   if(active)setData(Array.isArray(result)?result.filter((r):r is Row=>Boolean(r&&typeof r==='object')):[]);
  }).catch(()=>{if(active)setError(true)}).finally(()=>{if(active)setBusy(false)});return()=>{active=false};
 },[playerId,page,retry,rpc]);
 return <section className="ra-member-ledger" aria-label="گردش امتیازات عضو" aria-busy={busy}>
  {busy?<p role="status">در حال دریافت گردش امتیاز…</p>:error?<div role="alert"><p>دریافت گردش امتیاز انجام نشد.</p><button type="button" className="outline-button" onClick={()=>setRetry(x=>x+1)}>تلاش مجدد</button></div>:<>
   {!data.length&&<p>تراکنشی در این صفحه ثبت نشده است.</p>}
   {data.slice(0,pageSize).map((r,i)=><details className="ra-member-event" key={text(r.transaction_id)||String(i)}>
    <summary><span><strong>{reasons[String(r.reason_key)]||'تراکنش امتیاز'}</strong><small>{eventDate(r.event_date)||fmtDate(r.created_at)}{sources[String(r.source_key)]&&' · '+sources[String(r.source_key)]}{prose(r.event_title)&&' · '+prose(r.event_title)}</small></span><bdi className={Number(r.available_change)<0?'ra-ledger-negative':Number(r.available_change)>0?'ra-ledger-positive':''}>{signed(r.available_change)}</bdi></summary>
    <div><p>زمان ثبت: {fmtDate(r.created_at)}</p>{eventDate(r.event_date)&&<p>تاریخ رویداد: {eventDate(r.event_date)}</p>}{prose(r.event_title)&&<p>{prose(r.event_title)}</p>}{prose(r.event_note)&&<p>{prose(r.event_note)}</p>}<dl className="ra-data-grid">{([['earned','تغییر کل خالص'],['available_change','تغییر قابل‌استفاده'],['reserved_change','تغییر رزرو'],['spent_change','تغییر مصرف‌شده']] as const).map(([k,label])=><div key={k}><dt>{label}</dt><dd><bdi>{signed(r[k])}</bdi></dd></div>)}</dl></div>
   </details>)}
  </>}
  {(page>0||data.length>pageSize)&&<nav className="ra-pagination" aria-label="صفحه‌بندی گردش امتیاز"><button type="button" className="outline-button" disabled={busy||page===0} onClick={()=>setPage(x=>x-1)}>قبلی</button><span>صفحه {fa.format(page+1)}</span><button type="button" className="outline-button" disabled={busy||error||data.length<=pageSize||(page+1)*pageSize>10000} onClick={()=>setPage(x=>x+1)}>بعدی</button></nav>}
 </section>
}
