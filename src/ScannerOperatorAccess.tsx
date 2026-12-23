import React,{useEffect,useState,useRef,useCallback} from 'react';
import {supabase} from './supabase';
import './plato-id-scanner.css';

type Account={user_id:string;email:string|null;display_name:string|null;plato_id:string|null};
type Status='pending'|'approved'|'rejected'|'disabled';
type Access={user_id:string;email:string;status:Status;requested_at:string};
const labels:Record<Status,string>={pending:'در انتظار',approved:'فعال',rejected:'ردشده',disabled:'غیرفعال'};
const scannerUrl='https://platoland.ir/?page=id-scanner';
const normalized=(value:string|null|undefined)=>(value||'').trim().toLowerCase();
export default function ScannerOperatorAccess({onChanged}:{onChanged?:()=>void|Promise<void>}={}){
 const [accounts,setAccounts]=useState<Account[]>([]),[rows,setRows]=useState<Access[]>([]);
 const [search,setSearch]=useState(''),[selected,setSelected]=useState('');
 const [loading,setLoading]=useState(true),[busy,setBusy]=useState(false),[message,setMessage]=useState('');
 const [ready,setReady]=useState(false);
 const generation=useRef(0),mutation=useRef(false);
 const reload=useCallback(async()=>{
  const token=++generation.current;setLoading(true);setReady(false);
  try{
   if(!supabase)throw new Error('اتصال به سرویس برقرار نیست.');
   const {data:auth,error:authError}=await supabase.auth.getUser();
   if(authError||!auth.user?.email_confirmed_at)throw new Error('نشست مالک معتبر نیست.');
   const role=await supabase.rpc('current_user_role');
   if(role.error||!['owner','مالک کل'].includes(role.data))throw new Error('فقط مالک مجاز است.');
   const [users,access]=await Promise.all([supabase.rpc('admin_list_site_users'),supabase.from('plato_id_scanner_access').select('user_id,email,status,requested_at').order('requested_at',{ascending:false})]);
   if(users.error||access.error)throw new Error('دریافت فهرست حساب‌ها یا دسترسی‌ها ناموفق بود.');
   if(token!==generation.current)return;
   setAccounts((users.data||[]).filter((a:Account)=>a.user_id!==auth.user?.id&&!!a.email));
   setRows((access.data||[]) as Access[]);setReady(true);
  }catch(e){if(token===generation.current){setAccounts([]);setRows([]);setMessage(e instanceof Error?e.message:'دریافت فهرست ناموفق بود.');}}
  finally{if(token===generation.current)setLoading(false);}
 },[]);
 useEffect(()=>{void reload();return()=>{generation.current++;};},[reload]);
 const matches=accounts.filter(a=>[a.display_name,a.plato_id,a.email].some(v=>normalized(v).includes(normalized(search))));
 const account=accounts.find(a=>a.user_id===selected);
 function accountName(a:Account|undefined,fallback:string){return a?.display_name||a?.plato_id||fallback;}
 async function change(userId:string,status:Exclude<Status,'pending'>,name:string){
  if(!supabase||!ready||mutation.current)return;
  if(!window.confirm('دسترسی اسکنر «'+name+'» به «'+labels[status]+'» تغییر کند؟'))return;
  mutation.current=true;setBusy(true);setMessage('');
  try{
   const {data,error}=await supabase.rpc('scanner_owner_set_operator_access',{p_user_id:userId,p_status:status});
   if(error)throw new Error(error.code==='42501'?'این حساب واجد شرایط فعال‌سازی نیست یا نشست مالک معتبر نیست.':error.message);
   if(data!==status)throw new Error('ذخیره وضعیت تأیید نشد.');
   setMessage('وضعیت دسترسی اسکنر ذخیره شد.');setSelected('');await reload();await onChanged?.();
  }catch(e){setMessage('تغییر دسترسی ناموفق بود: '+(e instanceof Error?e.message:'خطای ناشناخته'))}
  finally{mutation.current=false;setBusy(false);}
 }
 return <section className="scanner-panel scanner-access-panel scanner-operator-manager" dir="rtl">
  <h2>مدیریت دسترسی اپراتورها</h2>
  <p>یک حساب موجود را انتخاب کن. دسترسی فقط به اسکنر تعلق می‌گیرد و برای فعال‌سازی، ایمیل حساب باید تأیید شده باشد.</p>
  <label>جستجوی حساب‌ها<input value={search} onChange={e=>{setSearch(e.target.value);setSelected('')}} placeholder="نام، Plato ID یا ایمیل" disabled={!ready||busy}/></label>
  <label>انتخاب حساب<select value={selected} onChange={e=>setSelected(e.target.value)} disabled={!ready||busy}><option value="">انتخاب کنید</option>{matches.map(a=><option key={a.user_id} value={a.user_id}>{[a.display_name,a.plato_id,a.email].filter(Boolean).join(' · ')}</option>)}</select></label>
  {account&&<p>{accountName(account,'')} {account.plato_id&&<span dir="ltr">({account.plato_id})</span>} — {rows.some(r=>r.user_id===account.user_id)?labels[rows.find(r=>r.user_id===account.user_id)!.status]:'فاقد دسترسی'}</p>}
  {ready&&!matches.length&&<p>حسابی با این مشخصات یافت نشد.</p>}
  <div className="scanner-actions"><button type="button" disabled={!ready||busy||!account||rows.some(r=>r.user_id===selected&&r.status==='approved')} onClick={()=>account&&void change(account.user_id,'approved',accountName(account,account.email||''))}>فعال‌سازی دسترسی اسکنر</button><button type="button" disabled={loading||busy} onClick={()=>void reload()}>به‌روزرسانی فهرست</button></div>
  <p>لینک ورود اپراتور: <a href={scannerUrl} target="_blank" rel="noopener noreferrer" dir="ltr">{scannerUrl}</a></p>
  <h3>اپراتورها و درخواست‌ها</h3>
  {loading?<p role="status">در حال بارگذاری…</p>:ready&&rows.length===0?<p>هنوز اپراتوری تعیین نشده است.</p>:ready&&rows.map(row=>{
   const a=accounts.find(x=>x.user_id===row.user_id),name=accountName(a,row.email);
   return <article className="scanner-row" key={row.user_id}><div><strong>{name}</strong>{a?.plato_id&&<small dir="ltr">{a.plato_id}</small>}<small dir="ltr">{row.email}</small><span className={'scanner-status '+row.status}>{labels[row.status]||row.status}</span></div><div className="scanner-actions">
    {row.status!=='approved'&&<button type="button" disabled={busy} onClick={()=>void change(row.user_id,'approved',name)}>فعال‌سازی</button>}
    {row.status!=='disabled'&&<button type="button" disabled={busy} onClick={()=>void change(row.user_id,'disabled',name)}>غیرفعال‌سازی</button>}
    {row.status==='pending'&&<button type="button" disabled={busy} onClick={()=>void change(row.user_id,'rejected',name)}>رد درخواست</button>}
   </div></article>;
  })}
  {message&&<p role="status" aria-live="polite">{message}</p>}
 </section>;
}
