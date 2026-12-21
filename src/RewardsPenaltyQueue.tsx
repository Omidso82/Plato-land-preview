import React,{useEffect,useState} from 'react';
type Row={state:string;total:number|string};
const label:Record<string,string>={pending:'در انتظار',credited:'جریمه ثبت‌شده',reversed:'جریمه بازگردانده‌شده',retry:'نیاز به تلاش مجدد',review:'هویت نیازمند بررسی',source_review:'منبع رسمی نیازمند بررسی'};
export default function RewardsPenaltyQueue({rpc}:{rpc:(name:string,args?:Record<string,unknown>)=>Promise<unknown>}){
 const [rows,setRows]=useState<Row[]>([]),[busy,setBusy]=useState(false),[error,setError]=useState('');
 async function load(retry:boolean){setBusy(true);setError('');try{const data=await rpc('rewards_cm113_penalty_queue',{p_retry:retry});if(!Array.isArray(data))throw new Error('Unavailable');setRows(data as Row[]);}catch{setError('وضعیت پردازش جرایم قابل دریافت نیست.');}finally{setBusy(false);}}
 useEffect(()=>{void load(false);},[rpc]);
 return <section className="form-panel"><h3>پردازش جرایم رسمی</h3>{rows.length?rows.map(r=><p key={r.state}>{label[r.state]||'وضعیت ثبت‌شده'}: {Number(r.total).toLocaleString('fa-IR')}</p>):<p>هنوز رویدادی ثبت نشده است.</p>}{error&&<p role="alert">{error}</p>}<button type="button" className="outline-button" disabled={busy} onClick={()=>{if(window.confirm('تلاش مجدد برای جرایم ثبت‌شده و اصلاحات معوق؟'))void load(true);}}>تلاش مجدد</button></section>;
}
