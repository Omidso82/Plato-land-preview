import {useEffect,useState} from 'react';
import {supabase} from './supabase';
import PredictionCampaignManager from './PredictionCampaignManager';

type Series={series_number:number;series_name:string;event_key:string;lifecycle_status:string;registration_status:string;campaign_count:number};

export default function PredictionCampaignSeriesList(){
  const [rows,setRows]=useState<Series[]>([]);
  const [loading,setLoading]=useState(true);
  const [error,setError]=useState('');
  const [reload,setReload]=useState(0);
  const [selected,setSelected]=useState('');
  useEffect(()=>{
    let live=true;
    void (async()=>{
      const result=await supabase?.rpc('plato_owner_prediction_series');
      if(!live)return;
      if(!result||result.error||!Array.isArray(result.data)){
        setError('فهرست رسمی سری‌ها دریافت نشد.');
        setRows([]);
      }else{
        setError('');
        setRows(result.data as Series[]);
      }
      setLoading(false);
    })();
    return()=>{live=false;};
  },[reload]);
  return <section dir="rtl" aria-label="مدیریت پیش‌بینی سری‌های رسمی" style={{display:'grid',gap:14}}>
    <header style={{display:'flex',justifyContent:'space-between',alignItems:'center',gap:12,flexWrap:'wrap'}}>
      <div><h2 style={{margin:'0 0 5px'}}>مدیریت پیش‌بینی‌های سری‌های رسمی</h2><p style={{margin:0,color:'#c9c0ad',fontSize:13}}>این فهرست از رجیستری مرکزی مسابقات تخته‌نرد می‌آید؛ سری جدید پس از ثبت رسمی در همین بخش آماده می‌شود.</p></div>
      <button type="button" onClick={()=>{setLoading(true);setReload(value=>value+1);}}>به‌روزرسانی فهرست</button>
    </header>
    {loading&&<p role="status">در حال دریافت فهرست سری‌ها…</p>}
    {error&&<p role="alert">{error}</p>}
    {!loading&&!error&&rows.length===0&&<p>هنوز سری رسمی در رجیستری ثبت نشده است.</p>}
    {rows.map(series=><article key={series.event_key} style={{border:'1px solid #5b4b2e',borderRadius:12,padding:12,background:'#131415'}}>
      <div style={{display:'flex',justifyContent:'space-between',gap:10,alignItems:'center',flexWrap:'wrap',marginBottom:8}}>
        <strong>{series.series_name}</strong>
        <small style={{color:series.lifecycle_status==='archived'?'#d8bd7e':'#a8d49a'}}>{series.lifecycle_status==='archived'?'بایگانی‌شده':series.lifecycle_status==='active'?'فعال':'برنامه‌ریزی‌شده'} · {series.campaign_count} پیش‌بینی</small>
      </div>
      <button type="button" aria-expanded={selected===series.event_key} onClick={()=>setSelected(current=>current===series.event_key?'':series.event_key)}>{selected===series.event_key?'بستن مدیریت پیش‌بینی':'مدیریت پیش‌بینی این سری'}</button>
      {selected===series.event_key&&<PredictionCampaignManager seriesNumber={series.series_number} seriesName={series.series_name} lifecycleStatus={series.lifecycle_status} series4={series.series_number===4}/>}
    </article>)}
  </section>;
}
