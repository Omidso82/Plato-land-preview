import React,{useEffect,useState} from 'react';
import {supabase} from './supabase';
import {buildSeries4SlotBracket,type Series4SlotBracket} from './series4Knockout';

type Saved={bracket:Series4SlotBracket & {thirdPlace?:{id:string;fromA:string;fromB:string};mode?:string};created_at:string};
const box:React.CSSProperties={marginTop:14,padding:14,border:'1px solid #8c6a34',borderRadius:13,background:'#191a1c',color:'#f2ead8'};
const soft:React.CSSProperties={border:'1px solid #59472a',borderRadius:10,padding:10,background:'#101112',minWidth:0};
const primary:React.CSSProperties={background:'linear-gradient(120deg,#a98239,#e4c77e)',border:'1px solid #e3c77d',borderRadius:8,color:'#17130b',padding:'10px 14px',fontWeight:800,cursor:'pointer',minHeight:44,fontFamily:'inherit'};
const secondary:React.CSSProperties={...primary,background:'#211b12',color:'#e4c77e',border:'1px solid #806638'};
const fa=(n:number)=>n.toLocaleString('fa-IR');

export default function Series4KnockoutManager(){
 const [saved,setSaved]=useState<Saved|null>(null);
 const [preview,setPreview]=useState<Series4SlotBracket|null>(null);
 const [loading,setLoading]=useState(true),[busy,setBusy]=useState(false),[error,setError]=useState(''),[notice,setNotice]=useState('');
 async function load(){
  if(!supabase){setError('اتصال امن به پایگاه داده در دسترس نیست.');setLoading(false);return;}
  setLoading(true);setError('');
  try{
   const {data,error:readError}=await supabase.from('plato_land_series4_knockout_draw').select('bracket,created_at').maybeSingle();
   if(readError)throw readError;
   setSaved(data as Saved|null);setPreview(null);
  }catch(e:any){setError(e?.message||'خواندن وضعیت قرعه ممکن نشد.');}
  finally{setLoading(false);}
 }
 useEffect(()=>{void load();},[]);
 function makePreview(){setError('');setNotice('');try{setPreview(buildSeries4SlotBracket());}catch(e:any){setError(e?.message||'ساخت پیش‌نمایش قرعه ناموفق بود.');}}
 async function confirmAndSave(){
  if(!supabase||!preview||saved||busy)return;
  if(!window.confirm('قرعهٔ جایگاهی سری چهارم با همین ترتیب برای همیشه ذخیره شود؟ پس از ثبت، تولید قرعهٔ دیگری ممکن نخواهد بود.'))return;
  setBusy(true);setError('');setNotice('');
  try{
   const payload={...preview,mode:'pre_draw_slots',thirdPlace:{id:'THIRD-1',fromA:'R4-1',fromB:'R4-2'}};
   const {error:saveError}=await supabase.rpc('series4_owner_save_knockout_slots',{p_bracket:payload});
   if(saveError)throw saveError;
   setNotice('مسیر ۱۶ مسابقه حذفی با تأیید مالک ذخیره و قفل شد.');
   await load();
  }catch(e:any){setError(e?.message||'ذخیرهٔ قرعه ناموفق بود.');}
  finally{setBusy(false);}
 }
 const bracket=saved?.bracket||preview;
 const thirdPlace=bracket&&'thirdPlace' in bracket
  ? bracket.thirdPlace as {id:string;fromA:string;fromB:string}|undefined
  : undefined;
 return <section style={box} aria-labelledby="series4-knockout-manager-title" dir="rtl">
  <h3 id="series4-knockout-manager-title" style={{margin:'0 0 8px',color:'#f6e8c5'}}>قرعهٔ جایگاهی مرحلهٔ حذفی</h3>
  <p style={{color:'#c9c0b0',fontSize:12,lineHeight:1.9,margin:'0 0 12px'}}>۸ جفت از رتبهٔ اول و دوم گروه‌های A تا H؛ مسیر ثابت ۸+۴+۲+۱+۱ بازی شامل رده‌بندی. بازیکنان جایگاه‌ها پس از قطعی‌شدن جدول گروهی به‌طور خودکار جایگزین می‌شوند. قرعهٔ ذخیره‌شده قابل جایگزینی نیست.</p>
  {loading?<p role="status">در حال خواندن وضعیت قرعه…</p>:error&&!bracket?<p role="alert" style={{color:'#ffad9d',overflowWrap:'anywhere'}}>{error}</p>:null}
  {saved&&<p role="status" style={{color:'#b8d7a8'}}>قرعهٔ تأییدشدهٔ {new Date(saved.created_at).toLocaleString('fa-IR')} بارگذاری شد. امکان قرعه‌کشی مجدد غیرفعال است.</p>}
  {!loading&&!saved&&!preview&&<button type="button" style={primary} onClick={makePreview}>ساخت پیش‌نمایش تصادفی</button>}
  {bracket&&<div style={{display:'grid',gap:10,marginTop:10}}>
   <div style={{display:'grid',gridTemplateColumns:'repeat(2,minmax(0,1fr))',gap:8}}>{bracket.firstRound.map((m,i)=><div key={m.id} style={soft}><strong style={{color:'#e4c77e'}}>بازی {fa(i+1)}</strong><div style={{fontSize:13,marginTop:7}}>{m.a.label} <span style={{color:'#a98b54'}}>در برابر</span> {m.b.label}</div></div>)}</div>
   {bracket.laterRounds.map((round,i)=><div key={i} style={{...soft,display:'flex',gap:8,flexWrap:'wrap',alignItems:'center'}}><strong style={{color:'#e4c77e'}}>{['یک‌چهارم نهایی','نیمه‌نهایی','فینال'][i]}</strong>{round.map(match=><span key={match.id} style={{fontSize:12,border:'1px solid #514128',borderRadius:7,padding:'4px 8px'}}>{match.fromA} / {match.fromB}</span>)}</div>)}
   {thirdPlace&&<div style={{...soft,display:'flex',gap:8,flexWrap:'wrap',alignItems:'center'}}><strong style={{color:'#e4c77e'}}>رده‌بندی</strong><span style={{fontSize:12,border:'1px solid #514128',borderRadius:7,padding:'4px 8px'}}>بازندهٔ {thirdPlace.fromA} / بازندهٔ {thirdPlace.fromB}</span></div>}
  </div>}
  {preview&&!saved&&<div style={{display:'flex',gap:8,flexWrap:'wrap',marginTop:12}}><button type="button" style={primary} disabled={busy} onClick={()=>void confirmAndSave()}>{busy?'در حال ذخیره…':'تأیید مالک و ذخیرهٔ یک‌باره'}</button><button type="button" style={secondary} disabled={busy} onClick={makePreview}>ساخت پیش‌نمایش تازه، پیش از ذخیره</button></div>}
  {notice&&<p role="status" style={{color:'#b8d7a8'}}>{notice}</p>}{error&&bracket&&<p role="alert" style={{color:'#ffad9d',overflowWrap:'anywhere'}}>{error}</p>}
 </section>;
}
