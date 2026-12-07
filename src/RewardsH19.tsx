import React,{useEffect,useState} from 'react';
import {supabase} from './supabase';

// H19: no independent login, no activation or mutation before release gates.
const sections=[['rewards_manager_capabilities','دسترسی‌ها'],['rewards_manager_rules','قوانین امتیاز'],['rewards_manager_budgets','بودجه'],['rewards_manager_catalog','جوایز'],['rewards_manage_requests','درخواست‌ها'],['rewards_manager_reviews','بررسی فعالیت'],['rewards_manager_jobs','پردازش گزارش‌ها']] as const;
export default function RewardsH19({userId}:{userId:string}){
 const [selected,setSelected]=useState(0);
 const [rows,setRows]=useState<Record<string,unknown>[]>([]);
 const [status,setStatus]=useState('');
 const [refresh,setRefresh]=useState(0);
 useEffect(()=>{let alive=true;setRows([]);setStatus('در حال دریافت اطلاعات…');
 const run=async()=>{if(!supabase||!userId){if(alive)setStatus('نشست معتبر نیست');return;}
 const {data:auth,error:authError}=await supabase.auth.getUser();
 if(!alive)return;
 if(authError||auth.user?.id!==userId){setStatus('نشست معتبر نیست');return;}
 const name=sections[selected][0];
 const {data,error}=await supabase.rpc(name,selected===0?{}:{p_limit:50,p_offset:0});
 if(!alive)return;
 if(error){setStatus('دریافت اطلاعات باشگاه ممکن نیست؛ اتصال و مجوز سرور را بررسی کنید.');return;}
 setRows((Array.isArray(data)?data:data==null?[]:[data]).map(x=>typeof x==='object'&&x!==null?x:{value:x}));
 setStatus('');
 };void run().catch(()=>{if(alive)setStatus('دریافت اطلاعات ناموفق بود');});return()=>{alive=false;};},[selected,userId,refresh]);
 return <section className="panel admin-panel" dir="rtl"><h2>باشگاه بازیکنان</h2><p>نسخه کاندیدای H19 — فعال‌سازی و تغییر اطلاعات تا تأیید پذیرش مسدود است.</p><nav aria-label="بخش‌های باشگاه">{sections.map((s,i)=><button type="button" className="outline-button" key={s[0]} aria-pressed={i===selected} onClick={()=>{setRows([]);setSelected(i);}}>{s[1]}</button>)}</nav><button type="button" className="outline-button" onClick={()=>setRefresh(x=>x+1)}>دریافت مجدد</button><p role="status">{status}</p>{!status&&(!rows.length?<p>موردی برای نمایش نیست.</p>:<div style={{overflowX:'auto'}}><table><thead><tr>{Object.keys(rows[0]).map(k=><th key={k}>{k}</th>)}</tr></thead><tbody>{rows.map((r,i)=><tr key={i}>{Object.keys(rows[0]).map(k=><td key={k}>{String(r[k]??'—')}</td>)}</tr>)}</tbody></table></div>)}</section>;
}
