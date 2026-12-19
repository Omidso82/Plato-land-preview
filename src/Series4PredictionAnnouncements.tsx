import React,{useEffect,useState} from 'react';
import {supabase} from './supabase';

type Campaign={id:string;title:string;description:string;type:string;prize:string;closes_at:string|null;available:boolean;url:string};
type History={request_id:string;destination:string;status:string;message_id:number|null;created_at:string};
const destinationLabel=(value:string)=>value==='test_group'?'گروه آزمایشی':'کانال اصلی';
const statusLabel=(value:string)=>({sent:'ارسال شد',failed:'ناموفق',sending:'در حال ارسال',uncertain:'نیازمند بررسی'}[value]||value);

export default function Series4PredictionAnnouncements(){
  const [campaigns,setCampaigns]=useState<Campaign[]>([]);
  const [selected,setSelected]=useState<string[]>([]);
  const [preview,setPreview]=useState<{message:string;hash:string;requestId:string}|null>(null);
  const [destination,setDestination]=useState<'test_group'|'main_channel'>('test_group');
  const [history,setHistory]=useState<History[]>([]);
  const [busy,setBusy]=useState(false),[notice,setNotice]=useState('');
  async function call(body:Record<string,unknown>){
    if(!supabase)throw Error('اتصال در دسترس نیست.');
    const {data,error}=await supabase.functions.invoke('plato-land-series4-prediction-announcements',{body});
    if(error){
      const detail=await (error as any).context?.json?.().catch(()=>null);
      throw Error(detail?.error||'درخواست ناموفق بود. وضعیت را بررسی کنید.');
    }
    if(data?.error)throw Error(data.error);
    return data;
  }
  async function refresh(){
    setBusy(true);setNotice('');setPreview(null);setSelected([]);
    try{
      const data=await call({action:'list'});setCampaigns(data.campaigns||[]);
      const h=await call({action:'history'});setHistory(h.history||[]);
    }catch(e){setNotice(e instanceof Error?e.message:'دریافت ناموفق بود.');}
    finally{setBusy(false);}
  }
  useEffect(()=>{void refresh();},[]);
  async function makePreview(){
    setBusy(true);setNotice('');setPreview(null);
    try{
      const data=await call({action:'preview',ids:selected});
      setPreview({message:data.message,hash:data.hash,requestId:crypto.randomUUID()});
    }catch(e){setNotice(e instanceof Error?e.message:'پیش‌نمایش ناموفق بود.');}
    finally{setBusy(false);}
  }
  async function send(){
    if(!preview || !window.confirm('این پیام به '+destinationLabel(destination)+' ارسال شود؟'))return;
    setBusy(true);setNotice('');
    try{
      const data=await call({action:'send',ids:selected,hash:preview.hash,request_id:preview.requestId,destination,confirmed:true});
      setNotice(statusLabel(data.status));
    }catch(e){setNotice((e instanceof Error?e.message:'ارسال ناموفق بود.')+' پیش از ارسال مجدد تاریخچه را بررسی کنید.');}
    finally{
      setPreview(null);
      try{const h=await call({action:'history'});setHistory(h.history||[]);}catch{setNotice(n=>n+' تاریخچه تازه نشد.');}
      setBusy(false);
    }
  }
  return <details>
    <summary>پیش‌بینی‌های منتشرشده سری چهارم</summary>
    <div dir="rtl">
      <button type="button" disabled={busy} onClick={()=>void refresh()}>تازه‌سازی فهرست و تاریخچه</button>
      {campaigns.length===0&&!busy&&<p>پیش‌بینی منتشرشده‌ای یافت نشد.</p>}
      <fieldset disabled={busy}><legend>انتخاب پیش‌بینی‌ها</legend>
        {campaigns.map(c=><label key={c.id} style={{display:'block'}}>
          <input type="checkbox" disabled={!c.available} checked={selected.includes(c.id)} onChange={()=>{
            setSelected(old=>old.includes(c.id)?old.filter(id=>id!==c.id):[...old,c.id]);setPreview(null);setNotice('');
          }}/> {c.title} {!c.available&&'· خارج از مهلت شرکت'}
        </label>)}
      </fieldset>
      <button type="button" disabled={busy||!selected.length} onClick={()=>void makePreview()}>ساخت پیش‌نمایش</button>
      {preview&&<>
        <textarea readOnly aria-label="پیش‌نمایش اطلاعیه پیش‌بینی" rows={12} value={preview.message}/>
        <label>مقصد <select disabled={busy} value={destination} onChange={e=>setDestination(e.target.value as typeof destination)}>
          <option value="test_group">گروه آزمایشی</option><option value="main_channel">کانال اصلی</option>
        </select></label>
        <button type="button" disabled={busy} onClick={()=>void send()}>تأیید و ارسال دستی</button>
      </>}
      {notice&&<p role="status">{notice}</p>}
      <details><summary>تاریخچه مشترک ارسال‌های تلگرام سری چهارم</summary>
        <ul>{history.map(h=><li key={h.request_id+h.destination}>{destinationLabel(h.destination)} · {statusLabel(h.status)} · {new Date(h.created_at).toLocaleString('fa-IR',{timeZone:'Asia/Tehran'})}</li>)}</ul>
      </details>
    </div>
  </details>;
}
