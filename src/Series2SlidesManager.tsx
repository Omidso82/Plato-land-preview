Warning: truncated output (original token count: 9281)
Total output lines: 458

import {GroupInviteManager} from './GroupInvite';
import React, { Component, useEffect, useState } from 'react';
import './temporaryAdminStandard.css';
import { supabase } from './supabase';
import { deleteR2Media } from './r2MediaDeleteClient';

const SERIES2_POSTER_API = 'https://plato-land-media-pages.pages.dev/api/series3-media?asset=series2-poster';
import Series2FinalistPredictionAdmin from './Series2FinalistPredictionAdmin';
import Series2ResultsManager from './Series2ResultsManager';
import PlatoIdScannerApp from './PlatoIdScannerApp';
import { Series3SlidesPanel } from './Series3SlidesPanel';
import { Series3VideoManager } from './Series3VideoManager';
import Series3RegistrationReport from './Series3RegistrationReport';
import Series4TelegramPreview from './Series4TelegramPreview';
import Series4MediaManager from './Series4MediaManager';
import Series4GroupResultsManager from './Series4GroupResultsManager';
import Series4SeedingManager from './Series4SeedingManager';
import Series4KnockoutManager from './Series4KnockoutManager';
import Series4RegistrationReport from './Series4RegistrationReport';
import Series3SeedingManager from './Series3SeedingManager';
import Series3TelegramManager from './Series3TelegramManager';
import PredictionCampaignSeriesList from './PredictionCampaignSeriesList';
import SiteVisitDashboard from './SiteVisitDashboard';
import ProfileAvatarAudit from './ProfileAvatarAudit';
import UpcomingAnnouncementsManager from './UpcomingAnnouncementsManager';
import FutureSeriesDrafts from './FutureSeriesDrafts';
import CentralSuspensionManager from './CentralSuspensionManager';
import TemporaryPlayerBank from './TemporaryPlayerBank';
import ActiveIdsManager from './ActiveIdsManager';
import TemporaryLifecycleOwnerPanel from './TemporaryLifecycleOwnerPanel';
import {BlackFridayAdmin} from './BlackFridayRegistration';

type ScannerAccess = { user_id:string; email:string; status:'pending'|'approved'|'suspended'; requested_at:string };

const BUCKET = 'series2-slides';
// Temporarily hide the 18-slot editor without deleting its code or stored images.
const SHOW_SLIDE_EDITOR = false;
type SlideFile = { name: string; url: string; updated_at?: string };

export type CentralAdminCategory='competitions'|'requests'|'schedule'|'results'|'exports'|'telegram'|'players'|'predictions'|'content'|'users'|'tools'|'analytics';

export default function Series2SlidesManager({embedded=false,category}:{embedded?:boolean;category?:CentralAdminCategory}={}) {
  const [email,setEmail] = useState('');
  const [password,setPassword] = useState('');
  const [signedIn,setSignedIn] = useState(false);
  const [checking,setChecking] = useState(true);
  const [owner,setOwner] = useState(false);
  const [operators,setOperators] = useState<ScannerAccess[]>([]);
  const [signup,setSignup] = useState(false);
  const [files,setFiles] = useState<SlideFile[]>([]);
  const [poster,setPoster] = useState<SlideFile|null>(null);
  const [posterSelected,setPosterSelected] = useState<File|null>(null);
  const [posterBusy,setPosterBusy] = useState(false);
  const [posterDeleteConfirm,setPosterDeleteConfirm] = useState(false);
  const [posterDeleteBusy,setPosterDeleteBusy] = useState(false);
  const [selected,setSelected] = useState<Record<number,File>>({});
  const [busySlot,setBusySlot] = useState<number|null>(null);
  const [busy,setBusy] = useState(false);
  const [message,setMessage] = useState('');
  const [scannerOpen,setScannerOpen] = useState(false);
  const [managerPage,setManagerPage] = useState<'groupInvite'|'home'|'series3'|'series4'|'series2'|'predictions'|'players'|'activeIds'|'blackFriday'|'suspensions'|'siteVisits'|'avatarAudit'|'upcomingAnnouncements'|'futureSeries'>('home');
  const allowedPages=category?categoryPages[category]:null;
  const visibleAdminGroups=adminGroups.map(group=>({...group,items:group.items.filter(item=>!allowedPages||allowedPages.includes(item.page))})).filter(group=>group.items.length>0);

  async function verifyOwner() {
    if (!supabase) { setMessage('اتصال به سرویس اصلی برقرار نیست.'); setChecking(false); return; }
    setChecking(true);
    const {data:{user}} = await supabase.auth.getUser();
    if (!user) { setSignedIn(false); setOwner(false); setChecking(false); return; }
    setSignedIn(true);
    const {data:role,error:roleError} = await supabase.rpc('current_user_role');
    const allowed = !roleError && (role === 'owner' || role === 'مالک کل');
    setOwner(allowed);
    if (allowed) {
      const {data:rows,error:rowsError}=await supabase.from('plato_id_scanner_access')
        .select('user_id,email,status,requested_at').order('requested_at',{ascending:false});
      if(rowsError) setMessage('خواندن فهرست اپراتورها ناموفق بود: '+rowsError.message);
      else setOperators((rows||[]) as ScannerAccess[]);
      if (SHOW_SLIDE_EDITOR && (!category || categoryPages[category]?.includes('series2'))) await loadSlides();
      if (!category || categoryPages[category]?.includes('series2')) await loadPoster();
    } else {
      let {data:access,error:accessError}=await supabase.from('plato_id_scanner_access')
        .select('user_id,email,status,requested_at').eq('user_id',user.id).maybeSingle();
      if(accessError) setMessage('بررسی دسترسی اسکنر ناموفق بود: '+accessError.message);
      else if(!access) {
        const created=await supabase.from('plato_id_scanner_access')
          .insert({user_id:user.id,email:user.email||''})
          .select('user_id,email,status,requested_at').single();
        if(created.error) setMessage('ثبت درخواست اپراتوری ناموفق بود: '+created.error.message);
        else access=created.data as ScannerAccess;
      }
    }
    setChecking(false);
  }

  async function loadSlides() {
    if (!supabase) return;
    const {data,error} = await supabase.storage.from(BUCKET).list('slides',{limit:60,sortBy:{column:'name',order:'asc'}});
    if (error) { setMessage('خواندن فهرست تصاویر ناموفق بود: '+error.message); return; }
    const rows = (data||[]).filter(x => /^(\d{2})(\.(jpe?g|png|webp))?$/i.test(x.name));
    setFiles(rows.map(x => ({name:x.name,url:supabase.storage.from(BUCKET).getPublicUrl('slides/'+x.name).data.publicUrl,updated_at:x.updated_at})));
  }

  async function loadPoster() {
    const response=await fetch(SERIES2_POSTER_API,{method:'HEAD',credentials:'omit',mode:'cors',cache:'no-store'});
    if(response.status===404){setPoster(null);return;}
    if(!response.ok){setMessage('بررسی پوستر ثابت در Cloudflare R2 ناموفق بود: HTTP '+response.status);return;}
    const size=Number(response.headers.get('Content-Length')||'0');
    const type=(response.headers.get('Content-Type')||'').split(';')[0].trim().toLowerCase();
    if(size<=0||!['image/jpeg','image/png','image/webp'].includes(type)){setMessage('مشخصات فایل پوستر در R2 معتبر نیست.');return;}
    setPoster({name:'main-poster',url:SERIES2_POSTER_API,updated_at:response.headers.get('ETag')||'r2'});
  }

  useEffect(() => { void verifyOwner(); }, []);

  async function login(e:React.FormEvent) {
    e.preventDefault(); if (!supabase) return;
    setBusy(true); setMessage('');
    const result = signup
      ? await supabase.auth.signUp({email:email.trim(),password})
      : await supabase.auth.signInWithPassword({email:email.trim(),password});
    if (result.error) setMessage((signup?'ثبت‌نام':'ورود')+' ناموفق بود: '+result.error.message);
    else if (signup && !result.data.session?.user) {
      setMessage('ثبت‌نام انجام شد. ایمیل تأیید را باز کن؛ سپس از همین صفحه وارد شو تا درخواست اپراتوری ثبت شود.');
      setSignup(false);
    } else {
      setPassword('');
      await verifyOwner();
      if(signup) setMessage('حساب ساخته شد و درخواست دسترسی برای تأیید مالک ثبت شد.');
    }
    setBusy(false);
  }

  async function changeOperatorStatus(row:ScannerAccess,next:ScannerAccess['status']) {
    if(!supabase||!owner)return;
    setBusy(true);setMessage('');
    try {
      const {data:{user},error:userError}=await supabase.auth.getUser();
      if(userError)throw userError;
      if(!user)throw new Error('نشست مالک معتبر نیست.');
      const {error}=await supabase.from('plato_id_scanner_access')
        .update({status:next,reviewed_by:user.id,reviewed_at:new Date().toISOString()})
        .eq('user_id',row.user_id);
      if(error)throw error;
      setMessage('وضعیت اپراتور به‌روزرسانی شد.');
      await verifyOwner();
    } catch(e) { setMessage('تغییر دسترسی انجام نشد: '+(e instanceof Error?e.message:'خطای ناشناخته')); }
    finally {setBusy(false);}
  }

  async function uploadSlide(number:number) {
    const file=selected[number];
    if (!supabase || !file) { setMessage('ابتدا تصویر همین اسلاید را انتخاب کن.'); return; }
    if (!/^image\/(jpeg|png|webp)$/.test(file.type) || file.size>10*1024*1024) {
      setMessage('فرمت تصویر باید JPG، PNG یا WEBP و حجم آن حداکثر ۱۰ مگابایت باشد.');
      return;
    }
    setBusySlot(number); setMessage('در حال ذخیره تصویر اسلاید '+number+'…');
    try {
      const key=String(number).padStart(2,'0');
      // Every slide has one stable storage key, independent of file name, extension or picker order.
      const {error}=await supabase.storage.from(BUCKET).upload('slides/'+key,file,{
        upsert:true,contentType:file.type,cacheControl:'0'
      });
      if(error) throw new Error('اسلاید '+number+': '+error.message);
      // Remove legacy numbered files from the previous bulk uploader so they cannot override this slot.
      const {data:legacy}=await supa…4281 tokens truncated…,gap:6,flexWrap:'wrap'}}>
          {row.status!=='approved'&&<button style={primary} disabled={busy} onClick={()=>void changeOperatorStatus(row,'approved')}>تأیید</button>}
          {row.status!=='suspended'&&<button style={secondary} disabled={busy} onClick={()=>void changeOperatorStatus(row,'suspended')}>تعلیق</button>}
          {row.status==='suspended'&&<button style={secondary} disabled={busy} onClick={()=>void changeOperatorStatus(row,'pending')}>بازگشت به انتظار</button>}
        </div>
      </div>)}
    </section>
    <section style={{marginTop:20,padding:16,border:'1px solid #b18b45',borderRadius:12,background:'#111214'}}>
      <div style={{display:'flex',justifyContent:'space-between',alignItems:'center',gap:12,flexWrap:'wrap'}}>
        <div><h2 style={{color:'#f6e8c5',fontSize:19,margin:'0 0 6px'}}>اسکنر تصاویر Plato ID</h2><p style={muted}>بارگذاری تصاویر، استخراج شناسه‌ها و بازبینی دستی نتایج</p></div>
        <button type="button" style={primary} onClick={()=>setScannerOpen(v=>!v)}>{scannerOpen?'بستن اسکنر':'ورود به اسکنر Plato ID'}</button>
      </div>
      {scannerOpen&&<div style={{marginTop:14}}><PlatoIdScannerApp ownerMode embedded /></div>}
    </section>
    {SHOW_SLIDE_EDITOR && (
    <div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(220px,1fr))',gap:12,marginTop:20}}>
      {Array.from({length:18},(_,i)=>{
        const number=i+1,key=String(number).padStart(2,'0');
        const f=files.find(x=>x.name===key)||files.find(x=>x.name.toLowerCase().startsWith(key+'.'));
        return <div key={key} style={{border:'1px solid #51452d',borderRadius:12,padding:12,background:'#111214'}}>
          <div style={{color:'#d9b65d',fontWeight:700,marginBottom:8}}>اسلاید {number}</div>
          {f?<img src={f.url+'?v='+(f.updated_at||'current')} alt={'اسلاید '+number} style={{width:'100%',height:145,objectFit:'contain',background:'#090a0c',borderRadius:8}}/>:<div style={{height:145,display:'grid',placeItems:'center',color:'#8e8778',background:'#090a0c',borderRadius:8}}>تصویر ثبت نشده</div>}
          <label style={{...muted,display:'block',marginTop:10}}>انتخاب تصویر مخصوص اسلاید {number}
            <input type="file" accept="image/jpeg,image/png,image/webp" onChange={e=>{const file=e.target.files?.[0];if(file)setSelected(prev=>({...prev,[number]:file}));}} style={{...field,padding:8,fontSize:12}}/>
          </label>
          {selected[number]&&<p style={{...muted,margin:'6px 0'}}>انتخاب‌شده: {selected[number].name}</p>}
          <button style={{...primary,width:'100%',marginTop:8}} disabled={busySlot!==null||!selected[number]} onClick={()=>void uploadSlide(number)}>
            {busySlot===number?'در حال ذخیره…':f?'جایگزینی تصویر اسلاید '+number:'ذخیره تصویر اسلاید '+number}
          </button>
          <small style={{display:'block',color:'#a9a08e',marginTop:7}}>{f?'تصویر در سایت ثبت شده':'در انتظار بارگذاری'} · حداکثر ۱۰ مگابایت</small>
        </div>;
      })}
    </div>
    )}    <Series2ResultsManager />
    <Series2FinalistPredictionAdmin />
    {message&&<p role="status" style={{...muted,marginTop:16}}>{message}</p>}
    </>}
      </div>
    </div>}
  </section></div>;
}

const categoryTitles:Record<CentralAdminCategory,string>={competitions:'مسابقات',requests:'ثبت‌نام و فهرست بازیکنان',schedule:'برنامه و زمان‌بندی',results:'نتایج و جدول‌ها',exports:'گزارش‌ها و خروجی‌ها',telegram:'گزارش‌ها و اطلاع‌رسانی تلگرام',players:'بازیکنان و سوابق',predictions:'پیش‌بینی‌ها',content:'رسانه و محتوای مسابقات',users:'کاربران و دسترسی اپراتورها',tools:'ابزارهای مدیریتی و Scanner',analytics:'آمار و بازدید'};
const categoryPages:Record<CentralAdminCategory,AdminPage[]>={
 competitions:['series4','series3','series2','blackFriday','upcomingAnnouncements','futureSeries'],
 requests:['series4','series3','blackFriday'],
 schedule:['upcomingAnnouncements','futureSeries','series4','series3'],
 results:['series4','series3','series2','blackFriday'],
 exports:['series4','series3','blackFriday'],
 telegram:['series4','series3','activeIds','series2'],
 players:['activeIds','players','suspensions'],
 predictions:['predictions','series2'],
 content:['series3','series4','series2'],
 users:['avatarAudit','series2'],
 tools:['groupInvite','series2'],
 analytics:['siteVisits']
};

type Series3SectionBoundaryProps = { title: string; children: React.ReactNode };
type Series3SectionBoundaryState = { error: Error | null };

// Keep one failing Series 3 tool from unmounting the entire temporary admin panel.
class Series3SectionBoundary extends Component<Series3SectionBoundaryProps, Series3SectionBoundaryState> {
  state: Series3SectionBoundaryState = { error: null };

  static getDerivedStateFromError(error: Error): Series3SectionBoundaryState {
    return { error };
  }

  componentDidCatch(error: Error, info: React.ErrorInfo) {
    console.error('[PLATO LAND][Series 3 admin section]', this.props.title, error, info.componentStack);
  }

  render() {
    if (this.state.error) {
      return (
        <section dir="rtl" role="alert" style={{ marginTop: 18, padding: 16, border: '1px solid #9b5148', borderRadius: 12, background: '#211314', color: '#ffe0dc' }}>
          <strong style={{ display: 'block', marginBottom: 8 }}>{this.props.title} با خطا مواجه شد؛ سایر بخش‌های پنل فعال می‌مانند.</strong>
          <p style={{ fontSize: 12, lineHeight: 1.8, overflowWrap: 'anywhere', margin: '0 0 10px' }}>{this.state.error.name}: {this.state.error.message || 'بدون توضیح خطا'}</p>
          <button type="button" onClick={() => this.setState({ error: null })} style={{ padding: '9px 13px', border: '1px solid #b18b45', borderRadius: 8, background: '#302313', color: '#f6e8c5', fontWeight: 700 }}>تلاش دوباره برای بارگذاری این بخش</button>
        </section>
      );
    }
    return <div className="temporary-admin-module">{this.props.children}</div>;
  }
}

const shell:React.CSSProperties={minHeight:'100vh',background:'radial-gradient(ellipse at 50% 0%,#292216 0,#111214 48%,#090a0c 100%)',color:'#f4f0e8',padding:'16px clamp(8px,2vw,24px)',fontFamily:'inherit'};
const panel:React.CSSProperties={maxWidth:1050,margin:'12px auto',padding:'clamp(12px,3vw,24px)',border:'1px solid #705b31',borderRadius:16,background:'#171819',boxShadow:'0 20px 70px #0008'};
const heading:React.CSSProperties={color:'#f6e8c5',fontSize:24,margin:'0 0 8px'};
const muted:React.CSSProperties={color:'#c9c4b8',fontSize:13,lineHeight:1.9};
const field:React.CSSProperties={display:'block',boxSizing:'border-box',width:'100%',marginTop:7,background:'#101113',border:'1px solid #6a5a37',borderRadius:8,color:'#fff',padding:12};
const primary:React.CSSProperties={background:'linear-gradient(120deg,#a98239,#e4c77e)',border:'1px solid #e3c77d',borderRadius:9,color:'#17130b',padding:'12px 18px',fontWeight:700,cursor:'pointer'};
const secondary:React.CSSProperties={background:'#252525',border:'1px solid #555',color:'#ddd',borderRadius:9,padding:'10px 14px',cursor:'pointer'};
type AdminPage = 'groupInvite'|'upcomingAnnouncements'|'futureSeries'|'avatarAudit'|'siteVisits'|'suspensions'|'blackFriday'|'series3'|'series4'|'predictions'|'series2'|'players'|'activeIds';
const adminGroups: {title:string;items:{page:AdminPage;title:string;description:string}[]}[] = [
 {title:'مسابقات و رویدادها',items:[
 {page:'series4',title:'سری چهارم تخته‌نرد',description:'ثبت‌نام و فهرست بازیکنان، رتبه‌بندی، سیدبندی، گروه‌بندی، نتایج و گزارش تلگرام'},
 {page:'series3',title:'سری سوم تخته‌نرد',description:'مدیریت مسابقات، رسانه و گزارش‌ها'},
 {page:'series2',title:'سری دوم و ابزارهای دیگر',description:'نتایج، پوستر، اپراتورها و اسکنر'},
 {page:'blackFriday',title:'تورنمنت بلک فرایدی',description:'مدیریت رویداد'},
 {page:'upcomingAnnouncements',title:'مدیریت مسابقات به‌زودی',description:'افزودن، ویرایش و نمایش عنوان مسابقات آینده'},
 {page:'futureSeries',title:'سری‌های آینده',description:'مدیریت پیش‌نویس‌ها'}]},
 {title:'بازیکنان و رقابت‌ها',items:[
 {page:'activeIds',title:'مدیریت آیدی‌های فعال',description:'گزارش روزانه و سوابق فعالیت تلگرام'},
 {page:'players',title:'بانک دائمی بازیکنان',description:'جست‌وجو و مشاهده سوابق بازیکنان'},
 {page:'suspensions',title:'مدیریت محرومیت‌ها',description:'بررسی و مدیریت محرومیت بازیکنان'},
 {page:'predictions',title:'مدیریت پیش‌بینی‌ها',description:'تنظیم و انتشار پیش‌بینی‌ها'}]},
 {title:'ابزارهای مدیریتی',items:[
 {page:'groupInvite',title:'مدیریت لینک دعوت گروه',description:'تغییر لینک عضویت گروه Plato'},
 {page:'avatarAudit',title:'تصاویر پروفایل',description:'مدیریت تصاویر کاربران'},
 {page:'siteVisits',title:'آمار بازدید سایت',description:'مشاهده گزارش بازدیدها'}]}
];
const adminCard:React.CSSProperties={textAlign:'right',padding:18,minWidth:0,minHeight:132,border:'1px solid #705b31',borderRadius:12,background:'#191a1c',color:'#f6e8c5',cursor:'pointer',fontFamily:'inherit',lineHeight:1.6};
