import {useState} from 'react';
import {supabase} from './supabase';
type Report={id:string;archive_date:string;declared_count:number;plato_ids:string[];received_at:string};
export default function ActiveIdsManager({reportOnly=false}:{reportOnly?:boolean}={}){
 const [reports,setReports]=useState<Report[]>([]),[busy,setBusy]=useState(false),[loaded,setLoaded]=useState(false),[error,setError]=useState(''),[query,setQuery]=useState(''),[date,setDate]=useState('');
 async function load(){if(!supabase||busy)return;setBusy(true);setError('');try{const all=new Map<string,Report>();let offset=0;for(;;){const {data,error}=await supabase.functions.invoke('plato-land-active-ids-diagnostic',{body:{action:'list_reports',offset}});if(error||!Array.isArray(data?.reports))throw Error();for(const r of data.reports as Report[])all.set(r.id,r);if(data.next_offset===null){if(all.size!==data.total)throw Error('Archive changed during loading');break;}if(!Number.isSafeInteger(data.next_offset)||data.next_offset<=offset)throw Error();offset=data.next_offset;}setReports([...all.values()]);setLoaded(true);}catch{setReports([]);setLoaded(false);setError('دریافت گزارش‌ها ناموفق بود.');}finally{setBusy(false);}}
 const [webhookStatus,setWebhookStatus]=useState('');
 async function activate(){if(reportOnly||!supabase||busy)return;setBusy(true);setError('');setWebhookStatus('');try{const {data,error}=await supabase.functions.invoke('plato-land-active-ids-diagnostic',{body:{action:'activate_webhook'}});if(error||data?.webhook_active!==true)throw Error();setWebhookStatus('دریافت خودکار فعال است؛ پیام‌های منتظر: '+String(data.pending_updates??'نامشخص'));}catch{setError('فعال‌سازی تأیید نشد؛ وضعیت اتصال را بررسی کنید.');}finally{setBusy(false);}}
 async function status(){if(!supabase||busy)return;setBusy(true);setError('');try{const {data,error}=await supabase.functions.invoke('plato-land-active-ids-diagnostic',{body:{action:'status'}});if(error||!data?.connected)throw Error();setWebhookStatus((data.webhook_active?'دریافت خودکار فعال است':'دریافت خودکار غیرفعال است')+'؛ پیام‌های منتظر: '+String(data.pending_updates??'نامشخص'));}catch{setError('بررسی وضعیت ناموفق بود.');}finally{setBusy(false);}}
 const q=query.trim().toLowerCase();
 const filtered=reports.filter(r=>(!date||r.archive_date===date)&&(!q||r.plato_ids.some(id=>id.toLowerCase().includes(q))));
 const dates=[...new Set(reports.map(r=>r.archive_date))];
 const unique=new Set(reports.flatMap(r=>r.plato_ids.map(id=>id.toLowerCase()))).size;
 return <section dir="rtl" style={{display:'grid',gap:12,minWidth:0}}>
 <p>گزارش‌های دریافت‌شده از تلگرام؛ مستقل از مسابقات و بانک بازیکنان.</p>
 <button type="button" disabled={busy} onClick={()=>void load()}>{busy?'در حال دریافت…':'دریافت گزارش‌های ذخیره‌شده'}</button>
 {!reportOnly&&<><button type="button" disabled={busy} onClick={()=>{if(window.confirm('دریافت خودکار فعال شود؟ پیام‌های نامرتبط از صف دریافت خارج می‌شوند.'))void activate();}}>فعال‌سازی دریافت خودکار تلگرام</button>
 <button type="button" disabled={busy} onClick={()=>void status()}>بررسی وضعیت دریافت خودکار</button></>}
 {webhookStatus&&<p role="status">{webhookStatus}</p>}
 {error&&<p role="alert">{error}</p>}
 {loaded&&<><p>گزارش‌ها: {reports.length} | آیدی‌های منحصربه‌فرد: {unique}</p><small>تمام گزارش‌های ذخیره‌شده؛ سوابق فقط بر اساس گزارش‌های دریافت‌شده است.</small>
 <label>تاریخ <select value={date} onChange={e=>setDate(e.target.value)}><option value="">همه تاریخ‌ها</option>{dates.map(d=><option key={d}>{d}</option>)}</select></label>
 <label>جستجوی Plato ID <input dir="ltr" value={query} onChange={e=>setQuery(e.target.value)} placeholder="Plato ID"/></label>
 {q&&<p>روزهای دارای نتیجه جستجو: {new Set(filtered.map(r=>r.archive_date)).size}</p>}
 {!filtered.length&&<p>گزارشی یافت نشد.</p>}
 {filtered.map(r=><details key={r.id} open={q?true:undefined} style={{border:'1px solid #80632e',borderRadius:10,padding:12}}><summary>{r.archive_date} — {r.declared_count} نفر</summary><small>زمان دریافت: {new Date(r.received_at).toLocaleString('fa-IR')}</small><div dir="ltr" style={{display:'grid',gap:5,overflowWrap:'anywhere'}}>{r.plato_ids.filter(id=>!q||id.toLowerCase().includes(q)).map((id,i)=><span key={i}>{id}</span>)}</div></details>)}</>}
 </section>;
}