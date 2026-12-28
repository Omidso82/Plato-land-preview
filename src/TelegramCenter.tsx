import {useEffect,useRef,useState} from 'react';
import {supabase} from './supabase';
import {fetchTournamentApi} from './tournamentApi';
import {clubSections,clubSelector,iranToday,persianDay,presetRange,shiftDay,type ClubPreset,type ClubFilter} from './telegramCenterClub';
import {centerNames,type CenterCatalog,type CenterTemplate} from './telegramCenterReports';
import TournamentAnnouncements from './TournamentAnnouncements';
import Series2SlidesManager from './Series2SlidesManager';
import './telegramCenter.css';

type Destination='main_channel'|'test_group';
const destinations:Record<Destination,string>={main_channel:'کانال اصلی تلگرام',test_group:'گروه آزمایشی تلگرام'};
const states:Record<string,string>={sent:'ارسال شد',reserved:'رزرو شده؛ نیازمند بررسی',failed:'ناموفق',sending:'در حال ارسال',uncertain:'نیازمند بررسی',unconfirmed:'تأیید نشده؛ دوباره ارسال نکنید'};
type RecordRow={digest:string;part:number;destination:Destination;state:string;created_at:string;template?:CenterTemplate;selector?:string};
type Packet={clubFilters?:ClubFilter[];pages:string[];key:string;history:RecordRow[];destinations:Destination[]};
type PreviousRecord={label:string;destination:string|null;state:string;part:number;created_at:string;source:string};
type Catalog={catalog:CenterCatalog;destinations:Destination[];history:RecordRow[];previousHistory:PreviousRecord[];predictionEnabled:boolean};
type Mode='tournaments'|'prediction'|'club'|'challenge'|'active'|'news'|'legacy'|'history';
const modes:{key:Mode;label:string;description:string}[]=[
 {key:'tournaments',label:'مسابقات',description:'ثبت‌نام، قرعه، برنامه و نتایج'},
 {key:'prediction',label:'پیش‌بینی‌ها',description:'مهلت، جوایز و نتایج'},
 {key:'club',label:'باشگاه بازیکنان',description:'گزارش‌ساز فعالیت، امتیاز و جوایز'},
 {key:'challenge',label:'چالش ادمین‌ها',description:'نتایج امروز و جدول ماهانه'},
 {key:'active',label:'آیدی‌های فعال',description:'گزارش روزانه'},
 {key:'news',label:'اخبار و اطلاعیه‌ها',description:'محتوای منتشرشده'},
 {key:'legacy',label:'مسابقات قبلی',description:'تخته‌نرد و مسیرهای قبلی'},
 {key:'history',label:'سوابق ارسال',description:'وضعیت ارسال و بررسی'}
];
const available:Record<Exclude<Mode,'legacy'|'history'>,CenterTemplate[]>={tournaments:['registration'],prediction:['predictions','prediction_ballots','prediction_results'],club:['club_report'],challenge:['challenge_daily','challenge_monthly'],active:['active_ids'],news:['news']};
const fa=(n:number)=>n.toLocaleString('fa-IR');
const when=(s:string)=>new Date(s).toLocaleString('fa-IR',{timeZone:'Asia/Tehran'});
function History({rows,catalog}:{rows:RecordRow[];catalog?:CenterCatalog}){
 return rows.length?<ul className="tc-history">{rows.map((h,i)=>{
   const choices=h.template==='news'?catalog?.news:h.template==='active_ids'?catalog?.dates:catalog?.events;
   const scope=h.template==='club_report'&&h.selector?h.selector.split(':').slice(0,2).map(persianDay).join(' تا '):choices?.find(c=>c.id===h.selector)?.title;
   return <li key={h.digest+h.destination+h.part+i}><strong>{h.template?centerNames[h.template]:''}{scope?' · '+scope:''}</strong><span>{destinations[h.destination]} · بخش {fa(h.part+1)}</span><span className={'tc-state tc-'+h.state}>{states[h.state]??'نیازمند بررسی'}</span><small>{when(h.created_at)}</small></li>
 })}</ul>:<p>هنوز سابقه‌ای ثبت نشده است.</p>
}
export default function TelegramCenter(){
 const [mode,setMode]=useState<Mode>('tournaments'),[template,setTemplate]=useState<CenterTemplate>('registration'),[selector,setSelector]=useState('');
 const today=iranToday();
 const [clubPreset,setClubPreset]=useState<ClubPreset>('yesterday'),[clubStart,setClubStart]=useState(()=>shiftDay(today,-1)),[clubEnd,setClubEnd]=useState(()=>shiftDay(today,-1)),[clubMask,setClubMask]=useState(1),[clubDetail,setClubDetail]=useState(false);
 const [clubFilter,setClubFilter]=useState(''),[clubFilters,setClubFilters]=useState<ClubFilter[]>([]);
 const [tournamentView,setTournamentView]=useState<'registration'|'reports'>('registration');
 const [data,setData]=useState<Catalog>(),[preview,setPreview]=useState<Packet>(),[targets,setTargets]=useState<Destination[]>([]);
 const [confirm,setConfirm]=useState(false),[busy,setBusy]=useState(false),[error,setError]=useState(''),[notice,setNotice]=useState('');
 const lock=useRef(false);
 async function api<T>(kind:string,choice='',body?:object):Promise<T>{
  const token=(await supabase?.auth.getSession())?.data.session?.access_token;
  if(!token)throw Error('ابتدا وارد حساب مالک شوید.');
  const params=new URLSearchParams({center:kind,selector:choice});
  const response=await fetchTournamentApi('/api/tournament-announcements?'+params,{method:body?'POST':'GET',headers:{Authorization:'Bearer '+token,...(body?{'Content-Type':'application/json'}:{})},body:body?JSON.stringify(body):undefined});
  const out=await response.json();if(!response.ok)throw Error(out.error||'عملیات انجام نشد.');
  if(kind==='catalog'&&(!out.catalog||!['events','predictionEvents','news','dates'].every(k=>Array.isArray(out.catalog[k]))||!Array.isArray(out.history)))throw Error('سرویس گزارش‌های جدید هنوز در دسترس نیست؛ از مسیر مسابقات قبلی استفاده کنید.');
  if(kind!=='catalog'&&!body&&(!Array.isArray(out.pages)||!Array.isArray(out.history)||!Array.isArray(out.destinations)||typeof out.key!=='string'))throw Error('پیش‌نمایش معتبر دریافت نشد.');return out;
 }
 const run=async(work:()=>Promise<void>)=>{if(lock.current)return;lock.current=true;setBusy(true);setError('');setNotice('');try{await work()}catch(e){setError((e as Error).message)}finally{lock.current=false;setBusy(false)}};
 const reset=()=>{setPreview(undefined);setTargets([]);setConfirm(false);setNotice('');setError('')};
 function pick(next:Mode){reset();setSelector('');setMode(next);if(next==='tournaments')setTournamentView('registration');if(next!=='legacy'&&next!=='history')setTemplate(available[next][0]);}
 useEffect(()=>{void run(async()=>setData(await api<Catalog>('catalog')))},[]);
 const choices=template==='news'?data?.catalog.news:template==='active_ids'?data?.catalog.dates:template==='registration'?data?.catalog.events:['predictions','prediction_results','prediction_ballots'].includes(template)?data?.catalog.predictionEvents:undefined;
 const actualSelector=template==='club_report'?clubSelector(clubStart,clubEnd,clubMask,clubDetail,today,clubFilter):choices?.some(c=>c.id===selector)?selector:choices?.[0]?.id??'';
 const pending=(d:Destination)=>(preview?.pages??[]).map((_,i)=>i).filter(i=>!preview?.history.some(h=>h.digest===preview.key&&h.destination===d&&h.part===i));
 const send=()=>void run(async()=>{
  if(!preview||!confirm||!targets.length)return;
  const packet=preview,chosen=[...targets];setConfirm(false);setTargets([]);
  let sent=0,stopped=false;
  for(const destination of chosen){
   for(const part of pending(destination)){
    try{await api(template,actualSelector,{kind:'send',confirmed:true,part,destination,key:packet.key});sent++}
    catch{stopped=true;break}
   }
   if(stopped)break;
  }
  setPreview(undefined);
  try{setData(await api<Catalog>('catalog'));setPreview(await api<Packet>(template,actualSelector))}catch{setError('تاریخچه تازه نشد؛ پیش از ارسال مجدد بررسی کنید.')}
  setNotice(stopped?'ارسال متوقف شد؛ '+fa(sent)+' بخش تأیید شد. تاریخچه را بررسی کنید و بخش نامطمئن را تکرار نکنید.':fa(sent)+' بخش با موفقیت ارسال شد.');
 });
 const legacy=mode==='legacy',history=mode==='history',oldReports=mode==='tournaments'&&tournamentView==='reports';
 return <section className="tc-center" dir="rtl">
  <div className="tc-head"><h2>مرکز تلگرام</h2><p>گزارش را انتخاب کنید، متن و مقصد را بررسی کنید و سپس ارسال کنید.</p></div>
  <nav aria-label="نوع گزارش تلگرام" className="tc-modes">{modes.map(m=><button key={m.key} type="button" className={mode===m.key?'tc-selected':''} aria-pressed={mode===m.key} disabled={busy} onClick={()=>pick(m.key)}><strong>{m.label}</strong><small>{m.description}</small></button>)}</nav>
  {mode==='tournaments'&&<div className="tc-switch"><button type="button" aria-pressed={!oldReports} className={!oldReports?'gold-button':'outline-button'} disabled={busy} onClick={()=>{reset();setTournamentView('registration')}}>اطلاعیه و ثبت‌نام</button><button type="button" aria-pressed={oldReports} className={oldReports?'gold-button':'outline-button'} disabled={busy} onClick={()=>{reset();setTournamentView('reports')}}>قرعه، برنامه و نتایج</button></div>}
  {error&&<p className="tc-error" role="alert">{error}</p>}{notice&&<p className="tc-notice" role="status">{notice}</p>}
  {legacy?<Series2SlidesManager embedded category="telegram"/>:oldReports?<TournamentAnnouncements telegramOnly/>:history?<section className="tc-panel"><h3>سوابق گزارش‌های مرکز</h3><button className="outline-button" disabled={busy} onClick={()=>void run(async()=>setData(await api<Catalog>('catalog')))}>تازه‌سازی سوابق</button>{data&&<History catalog={data.catalog} rows={data.history}/>}<h3>سوابق مسیرهای قبلی</h3>{data?.previousHistory?.length?<ul className="tc-history">{data.previousHistory.map((r,i)=><li key={r.source+r.created_at+i}><strong>{r.label}</strong><span>{r.destination==='main_channel'||r.destination==='test_group'?destinations[r.destination]:'مقصد قبلی'}</span><span>{states[r.state]??'نیازمند بررسی'}</span><small>{when(r.created_at)}</small></li>)}</ul>:<p>سابقه‌ای از مسیرهای قبلی یافت نشد.</p>}</section>:<section className="tc-panel">
   <h3>{modes.find(m=>m.key===mode)?.label}</h3>
   {!data?<><p role="status">{busy?'در حال دریافت منابع…':'دریافت منابع مرکز ممکن نشد.'}</p><button className="outline-button" disabled={busy} onClick={()=>void run(async()=>setData(await api<Catalog>('catalog')))}>دریافت مجدد</button></>:<>
    {mode==='club'?<div className="tc-club-builder">
    <label>بازه زمانی<select value={clubPreset} disabled={busy} onChange={e=>{reset();setClubFilter('');setClubFilters([]);const p=e.target.value as ClubPreset;setClubPreset(p);if(p!=='custom'){const [a,b]=presetRange(p,today);setClubStart(a);setClubEnd(b);}}}>{[['today','امروز'],['yesterday','دیروز'],['week','این هفته'],['lastweek','هفته گذشته'],['month','این ماه'],['custom','بازه دلخواه']].map(([v,l])=><option key={v} value={v}>{l}</option>)}</select></label>
    {clubPreset==='custom'&&<div className="tc-club-dates">{([['از تاریخ',clubStart,setClubStart],['تا تاریخ',clubEnd,setClubEnd]] as const).map(([label,value,setter])=><label key={label}>{label}<select value={value} disabled={busy} onChange={e=>{reset();setClubFilter('');setClubFilters([]);setter(e.target.value)}}>{Array.from({length:366},(_,i)=>shiftDay(today,-i)).map(d=><option key={d} value={d}>{persianDay(d)}</option>)}</select></label>)}</div>}
    <p>{persianDay(clubStart)} تا {persianDay(clubEnd)} • به وقت تهران</p>
    <fieldset className="tc-club-sections"><legend>بخش‌های گزارش (یک یا چند مورد)</legend>{clubSections.map(s=><label key={s.bit}><input type="checkbox" checked={Boolean(clubMask&s.bit)} disabled={busy} onChange={()=>{reset();setClubFilter('');setClubMask(old=>old^s.bit)}}/><span>{s.label}</span></label>)}</fieldset>
    {Boolean(clubMask&12)&&<label>فیلتر چالش یا مسابقه<select value={clubFilter} disabled={busy} onChange={e=>{reset();setClubFilter(e.target.value)}}><option value="">همه موارد در بازه</option>{clubFilters.filter(f=>clubMask&(f.key[0]==='c'?4:8)).map(f=><option key={f.key} value={f.key}>{f.key[0]==='c'?'چالش: ':'مسابقه: '}{f.title}</option>)}</select>{!clubFilters.length&&<small>برای دریافت فهرست موارد، پیش‌نمایش بگیرید.</small>}</label>}
    <label>میزان جزئیات<select value={clubDetail?'detail':'summary'} disabled={busy} onChange={e=>{reset();setClubDetail(e.target.value==='detail')}}><option value="summary">خلاصه</option><option value="detail">کامل (آمار و نام نمایشی و Plato ID اعضای معتبر)</option></select></label>
    {clubDetail&&<p>در گزارش کامل، نام نمایشی و Plato ID اعضای معتبر در بخش‌های مربوط قابل انتشار است؛ پیش از ارسال متن را بررسی کنید. موجودی کیف پول و اطلاعات حساب منتشر نمی‌شوند.</p>}
    {!actualSelector&&<p role="alert">حداقل یک بخش و بازه معتبر حداکثر ۹۳ روزه انتخاب کنید.</p>}
    </div>:<><label>نوع گزارش<select value={template} disabled={busy} onChange={e=>{reset();setSelector('');setTemplate(e.target.value as CenterTemplate)}}>{available[mode].map(t=><option key={t} value={t}>{centerNames[t]}</option>)}</select></label>
    {choices&&<label>{template==='active_ids'?'تاریخ گزارش':template==='news'?'اطلاعیه':'مسابقه'}<select value={actualSelector} disabled={busy} onChange={e=>{reset();setSelector(e.target.value)}}>{!choices.length&&<option value="">موردی یافت نشد</option>}{choices.map(c=><option key={c.id} value={c.id}>{c.title}</option>)}</select></label>}</>}
    <button className="gold-button" type="button" disabled={busy||template==='club_report'&&!actualSelector||Boolean(choices&&!actualSelector)||mode==='prediction'&&!data.predictionEnabled} onClick={()=>void run(async()=>{reset();const packet=await api<Packet>(template,actualSelector);setPreview(packet);if(template==='club_report')setClubFilters(packet.clubFilters??[])})}>{busy?'در حال انجام…':'دریافت پیش‌نمایش'}</button>
   </>}
   {preview&&(!preview.pages.length?<p>در حال حاضر محتوای قابل انتشار برای این گزارش وجود ندارد.</p>:<div className="tc-preview">
    <h3>پیش‌نمایش پیام</h3>
    {preview.pages.map((page,i)=><details key={i} open={i===0?true:undefined}><summary>بخش {fa(i+1)} از {fa(preview.pages.length)}</summary><pre dir="rtl">{page}</pre><button type="button" className="outline-button" disabled={busy} onClick={()=>void run(async()=>{await navigator.clipboard.writeText(page);setNotice('متن کپی شد.')})}>کپی بخش</button></details>)}
    <button type="button" className="outline-button" disabled={busy} onClick={()=>void run(async()=>{await navigator.clipboard.writeText(preview.pages.join('\n\n'));setNotice('کل گزارش کپی شد.')})}>کپی کل گزارش</button>
    {preview.destinations.length>0?<><fieldset className="tc-dest"><legend>مقصد ارسال</legend>{preview.destinations.map(d=><label key={d}><input type="checkbox" checked={targets.includes(d)} disabled={busy||!pending(d).length} onChange={()=>{setConfirm(false);setTargets(old=>old.includes(d)?old.filter(x=>x!==d):[...old,d])}}/><span>{destinations[d]} <small>{pending(d).length?fa(pending(d).length)+' بخش آمادهٔ ارسال':'همهٔ بخش‌ها سابقه دارند'}</small></span></label>)}</fieldset>
    <label className="tc-check"><input type="checkbox" checked={confirm} disabled={busy||!targets.length} onChange={e=>setConfirm(e.target.checked)}/><span>تمام بخش‌ها و مقصدهای انتخاب‌شده را بررسی و تأیید می‌کنم.</span></label>
    <button className="gold-button" disabled={busy||!confirm||!targets.length} onClick={send}>ارسال گزارش به مقصدهای انتخاب‌شده</button></>:<p>ارسال در این محیط فعال نیست.</p>}
    <details><summary>سوابق این گزارش</summary><History rows={preview.history}/></details>
   </div>)}
  </section>}
 </section>;
}

