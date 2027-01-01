import React,{useCallback,useEffect,useRef,useState} from 'react';
import {useResumeChoice,isChoice,isPage,isBoolean,useTransientView} from './navigationResume';
import {ArrowRight,ChevronDown,ChevronLeft,ChevronRight,Gift,Search,Trophy,UserRound,Users} from 'lucide-react';
import {supabase} from './supabase';
import {isReadRpc,readWithDeadline} from './readPerformance';
import {formatIranDate} from './iranDate';
import './rewardsClubCommunity.css';

type Row=Record<string,unknown>;
type DirectorySort='points_desc'|'points_asc'|'name_asc'|'name_desc'|'id_asc';
const fa=new Intl.NumberFormat('fa-IR');
const n=(value:unknown)=>Number.isFinite(Number(value))?fa.format(Number(value)):'—';
const str=(v:unknown)=>typeof v==='string'?v:'';
const rows=(v:unknown):Row[]=>Array.isArray(v)?v.filter((x):x is Row=>x!==null&&typeof x==='object'):[];
const states:Record<string,string>={pending:'در انتظار تأیید مالک',approved:'در حال تکمیل فعالیت',credited:'۸۰ امتیاز ثبت شد',rejected:'رد شده'};
const category:Record<string,string>={daily_activity:'فعالیت روزانه',profile:'تکمیل پروفایل',tournament_registration:'شرکت در مسابقات',honors:'افتخارات مسابقات',challenge:'چالش‌ها',referral:'معرفی عضو',adjustment:'اصلاحات و کسری‌ها',other_credit:'سایر امتیازها'};
const date=(v:unknown)=>typeof v==='string'&&Number.isFinite(Date.parse(v))?formatIranDate(v):'—';
async function rpc(name:string,args:Record<string,unknown>={}):Promise<unknown>{
 if(!supabase)throw new Error('Connection unavailable');
 const query=supabase.rpc(name,args as never);const {data,error}=await (isReadRpc(name)?readWithDeadline(signal=>query.abortSignal(signal)):query);
 if(error)throw new Error(error.message||'Request failed');
 return data;
}
const friendly=(e:unknown)=>{let m=e instanceof Error?e.message:'';if(/already active before request/i.test(m))return 'این عضو پیش از ثبت معرفی، فعالیت داشته است.';if(/already attributed|unique constraint|duplicate key/i.test(m))return 'این آیدی قبلاً به یک معرف اختصاص داده شده است.';if(/invalid referred/i.test(m))return 'آیدی نامعتبر است یا متعلق به خودتان است.';if(/paused/i.test(m))return 'باشگاه موقتاً متوقف است.';if(/no rows|query returned no rows/i.test(m))return 'عضو دارای حساب فعال و شناسه معتبر پیدا نشد.';return 'درخواست انجام نشد. دوباره تلاش کنید.'};
function Pager({page,more,busy,onPage}:{page:number;more:boolean;busy:boolean;onPage:(p:number)=>void}){
 return (page>0||more)?<nav className="cc-pager" aria-label="صفحه‌بندی"><button className="cc-secondary" type="button" disabled={busy||page===0} onClick={()=>onPage(page-1)}><ChevronRight size={16}/> قبلی</button><span>صفحه {n(page+1)}</span><button className="cc-secondary" type="button" disabled={busy||!more} onClick={()=>onPage(page+1)}>بعدی <ChevronLeft size={16}/></button></nav>:null;
}
// No persistent cache: each mount resolves the currently authorized thumbnail.
// Lazy list loading and a shared queue protect the existing IR avatar service.
const portraitQueue:Array<()=>void>=[];
let portraitActive=0;
function drainPortraitQueue(){
 while(portraitActive<3&&portraitQueue.length){portraitActive++;portraitQueue.shift()!();}
}
function queuePortrait(run:()=>Promise<void>){
 portraitQueue.push(()=>{void run().catch(()=>{}).finally(()=>{portraitActive--;drainPortraitQueue();});});
 drainPortraitQueue();
}
async function requestPortrait(id:string,signal:AbortSignal):Promise<Blob|null>{
 for(let attempt=0;attempt<2&&!signal.aborted;attempt++){
  const request=new AbortController();
  const cancel=()=>request.abort();
  signal.addEventListener('abort',cancel,{once:true});
  const timer=window.setTimeout(cancel,8000);
  try{
   const session=await supabase?.auth.getSession();
   const token=session?.data.session?.access_token;
   if(signal.aborted)return null;
   if(token){
    const res=await fetch('/api/ir-profile-avatar?member='+encodeURIComponent(id),{headers:{Authorization:'Bearer '+token},cache:'no-store',redirect:'error',signal:request.signal});
    if(res.ok){
     if(res.headers.get('Content-Type')?.split(';')[0].trim().toLowerCase()!=='image/jpeg')return null;
     const image=await res.blob();
     return image.size>0&&image.size<=500*1024?image:null;
    }
    // Never retry authorization or missing-object denials, or request originals.
    if(![408,429,500,502,503,504].includes(res.status))return null;
   }
  }catch{/* Retry transient errors once, then show the normal placeholder. */}
  finally{window.clearTimeout(timer);signal.removeEventListener('abort',cancel);}
  if(attempt===0&&!signal.aborted)await new Promise<void>(resolve=>window.setTimeout(resolve,350));
 }
 return null;
}
export function Portrait({id,hasPhoto,small=false}:{id:string;hasPhoto:boolean;small?:boolean}){
 const [src,setSrc]=useState('');
 const ref=useRef<HTMLSpanElement>(null);
 useEffect(()=>{
  let url='';let started=false;const controller=new AbortController();
  setSrc('');
  if(!hasPhoto||!id||window.location.origin!=='https://platoland.ir')return;
  const start=()=>{
   if(started||controller.signal.aborted)return;
   started=true;
   queuePortrait(async()=>{
    if(controller.signal.aborted)return;
    const image=await requestPortrait(id,controller.signal);
    if(!image||controller.signal.aborted)return;
    url=URL.createObjectURL(image);setSrc(url);
   });
  };
  let observer:IntersectionObserver|undefined;
  if(small&&ref.current&&typeof IntersectionObserver!=='undefined'){
   observer=new IntersectionObserver(entries=>{
    if(entries.some(entry=>entry.isIntersecting)){observer?.disconnect();start();}
   },{rootMargin:'120px'});
   observer.observe(ref.current);
  }else start();
  return()=>{observer?.disconnect();controller.abort();if(url)URL.revokeObjectURL(url);};
 },[id,hasPhoto,small]);
 return <span ref={ref} className={small?'cc-initial cc-portrait-small':'cc-portrait'} aria-hidden={small||undefined}>{hasPhoto&&src?<img src={src} alt={small?'':'عکس پروفایل'} onError={()=>setSrc('')}/>:<UserRound size={small?22:29} aria-hidden="true"/>}</span>;
}
function MemberDirectory(){
 const [sort,setSort]=useResumeChoice<DirectorySort>('member-directory-sort','points_desc',isChoice(['points_desc','points_asc','name_asc','name_desc','id_asc']));
 const [search,setSearch]=useTransientView<string>('club-directory-search',''),[committed,setCommitted]=useTransientView<string>('club-directory-committed',''),[page,setPage]=useTransientView<number>('member-directory-page',0),[list,setList]=useState<Row[]>([]),[selected,setSelected]=useTransientView<string>('club-directory-selected',''),[profile,setProfile]=useState<Row|null>(null),[busy,setBusy]=useState(false),[error,setError]=useState('');
 const seq=useRef(0);
 useEffect(()=>{if(selected)return;const t=++seq.current;setBusy(true);setError('');setList([]);
  void rpc('rewards_club_directory_sorted',{p_search:committed,p_offset:page*20,p_sort:sort}).then(v=>{if(t===seq.current)setList(rows(v));}).catch(e=>{if(t===seq.current)setError(friendly(e));}).finally(()=>{if(t===seq.current)setBusy(false);});
  return()=>{seq.current++;};
 },[committed,page,selected,sort]);
 useEffect(()=>{if(!selected)return;const t=++seq.current;setBusy(true);setError('');setProfile(null);
  void rpc('rewards_club_member_profile',{p_plato_id:selected}).then(v=>{if(t===seq.current&&v&&typeof v==='object')setProfile(v as Row);}).catch(e=>{if(t===seq.current)setError(friendly(e));}).finally(()=>{if(t===seq.current)setBusy(false);});
  return()=>{seq.current++;};
 },[selected]);
 return <section className="cc-panel" aria-label="بازیکنان باشگاه">
  {selected?<><button type="button" className="cc-secondary" onClick={()=>{setSelected('');setProfile(null);}}><ArrowRight size={16}/> بازگشت به بازیکنان</button>
  {profile&&<><div className="cc-profile-head"><Portrait key={str(profile.plato_id)} id={str(profile.plato_id)} hasPhoto={profile.has_photo===true}/><div><h2>{str(profile.display_name)}</h2><bdi dir="ltr">{str(profile.plato_id)}</bdi></div><div className="cc-points"><strong>{n(profile.points)}</strong><small>امتیاز خالص باشگاه</small></div></div>
    <h3>امتیازها از کجا آمده‌اند؟</h3><div className="cc-categories">{rows(profile.categories).length?rows(profile.categories).map(r=><div key={str(r.kind)}><span>{category[str(r.kind)]||'سایر امتیازها'}</span><bdi>{n(r.points)}</bdi></div>):<p>هنوز امتیازی ثبت نشده است.</p>}</div>
    <h3><Trophy size={18}/> افتخارات مسابقات</h3>{rows(profile.honors).length?<div className="cc-honors">{rows(profile.honors).map((r,i)=><article key={i}><Trophy size={22}/><div><strong>{str(r.title)}</strong><small>{date(r.date)}</small></div><span>{({1:'قهرمان',2:'مقام دوم',3:'مقام سوم'} as Record<number,string>)[Number(r.placement)]}</span></article>)}</div>:<p className="cc-muted">افتخار رسمی ثبت‌شده‌ای وجود ندارد.</p>}</>}
  </>:<><form className="cc-search" onSubmit={e=>{e.preventDefault();setPage(0);setCommitted(search.trim());}}><label htmlFor="cc-search">جستجوی نام یا Plato ID</label><div><input id="cc-search" value={search} maxLength={80} onChange={e=>setSearch(e.target.value)} placeholder="نام یا Plato ID"/><button type="submit" className="cc-primary"><Search size={17}/> جستجو</button></div></form>
    <div className="cc-sort"><label htmlFor="cc-directory-sort">مرتب‌سازی</label><select id="cc-directory-sort" value={sort} onChange={e=>{setPage(0);setSort(e.target.value as DirectorySort);}}><option value="points_desc">بیشترین امتیاز</option><option value="points_asc">کمترین امتیاز</option><option value="name_asc">نام (الف تا ی / A تا Z)</option><option value="name_desc">نام (ی تا الف / Z تا A)</option><option value="id_asc">Plato ID (A تا Z)</option></select></div>
    <div className="cc-member-list">{list.slice(0,20).map(r=><button type="button" className="cc-member" key={str(r.plato_id)} onClick={()=>setSelected(str(r.plato_id))}><Portrait id={str(r.plato_id)} hasPhoto={r.has_photo===true} small/><span className="cc-member-name"><strong>{str(r.display_name)}</strong><bdi dir="ltr">{str(r.plato_id)}</bdi></span><span className="cc-member-score"><strong>{n(r.points)}</strong><small>امتیاز</small></span><ChevronLeft size={19}/></button>)}</div>
    {!busy&&!error&&!list.length&&<p className="cc-muted">بازیکنی پیدا نشد.</p>}<Pager page={page} more={list.length>20} busy={busy} onPage={setPage}/></>}
  {busy&&<p role="status">در حال دریافت…</p>}{error&&<p role="alert" className="cc-error">{error}</p>}
 </section>;
}
function MyReferrals({canSubmit}:{canSubmit:boolean}){
 const [page,setPage]=useResumeChoice<number>('member-referral-page',0,isPage),[items,setItems]=useState<Row[]>([]),[id,setId]=useState(''),[busy,setBusy]=useState(false),[message,setMessage]=useState(''),[error,setError]=useState(''),[version,setVersion]=useState(0);
 const reload=useCallback(()=>setVersion(x=>x+1),[]);
 useEffect(()=>{let valid=true;setBusy(true);setError('');void rpc('rewards_my_referrals',{p_offset:page*20}).then(v=>{if(valid)setItems(rows(v));}).catch(e=>{if(valid)setError(friendly(e));}).finally(()=>{if(valid)setBusy(false);});return()=>{valid=false}},[page,version]);
 const submit=async(e:React.FormEvent)=>{e.preventDefault();if(busy||!canSubmit)return;setBusy(true);setError('');setMessage('');try{await rpc('rewards_submit_referral',{p_plato_id:id.trim()});setId('');setMessage('معرفی ثبت شد و در انتظار تأیید مالک است.');setPage(0);reload();}catch(e){setError(friendly(e));}finally{setBusy(false);}};
 return <section className="cc-panel" aria-label="معرفی دوستان"><div className="cc-referral-intro"><Gift size={27}/><div><strong>۸۰ امتیاز برای معرفی یک عضو فعال</strong><p>با تأیید مالک، زمانی امتیاز می‌گیرید که دوست شما از زمان ثبت معرفی، ۷ روز پشت سر هم فعال باشد و مجموعاً ۷۰ امتیاز فعالیت روزانه دریافت کند.</p></div></div>
 <form className="cc-search" onSubmit={submit}><label htmlFor="cc-invite">Plato ID دوست شما</label><div><input id="cc-invite" dir="ltr" value={id} onChange={e=>setId(e.target.value)} maxLength={80} pattern="[A-Za-z0-9_-]+" placeholder="Plato ID" required/><button type="submit" className="cc-primary" disabled={busy||!canSubmit}>ثبت معرفی</button></div></form>
 {!canSubmit&&<p className="cc-muted">برای ثبت معرفی، باشگاه و عضویت شما باید فعال باشد.</p>}
 {message&&<p role="status" className="cc-success">{message}</p>}{error&&<p role="alert" className="cc-error">{error}</p>}
 <div className="cc-list-title"><h3>معرفی‌های من</h3><button type="button" className="cc-secondary" onClick={reload} disabled={busy}>تازه‌سازی</button></div>
 {items.slice(0,20).map((r,i)=><article className="cc-referral" key={str(r.invited_plato_id)+i}><div className="cc-referral-row"><bdi dir="ltr">{str(r.invited_plato_id)}</bdi><span className={'cc-state cc-'+str(r.state)}>{states[str(r.state)]}</span></div>
 {r.state==='approved'&&<><div className="cc-progress" aria-label={n(r.streak_days)+' روز از ۷ روز'}>{Array.from({length:7},(_,j)=><span key={j} className={j<Number(r.streak_days)?'filled':''}/>)}</div><small>{n(r.streak_days)} از ۷ روز پیوسته</small></>}
 {r.state==='credited'&&<strong className="cc-success">+{n(r.award_points)} امتیاز</strong>}<small>ثبت: {date(r.requested_at)}</small></article>)}
 {!items.length&&!busy&&!error&&<p className="cc-muted">هنوز دوستی معرفی نکرده‌اید.</p>}<Pager page={page} more={items.length>20} busy={busy} onPage={setPage}/>
 </section>;
}
export function RewardsClubCommunity({member,active}:{member:boolean;active:boolean}){
 const [mode,setMode]=useResumeChoice<'members'|'referral'|null>('club-community-mode',null,isChoice(['members','referral',null]));
 return <section className="cc-community" dir="rtl"><nav className="cc-tabs" aria-label="امکانات باشگاه"><button className={mode==='members'?'cc-primary':'cc-secondary'} type="button" onClick={()=>setMode(mode==='members'?null:'members')} aria-expanded={mode==='members'}><Users size={20}/> بازیکنان باشگاه</button><button className={mode==='referral'?'cc-primary':'cc-secondary'} type="button" onClick={()=>setMode(mode==='referral'?null:'referral')} aria-expanded={mode==='referral'}><Gift size={20}/> معرفی دوستان</button></nav>{mode==='members'&&<MemberDirectory/>}{mode==='referral'&&<MyReferrals canSubmit={active&&member}/>}</section>;
}
const referralGroups=[
 {key:'pending',label:'در انتظار تأیید مالک',states:['pending']},
 {key:'approved',label:'تأییدشده‌ها',states:['approved','credited']},
 {key:'rejected',label:'ردشده‌ها',states:['rejected']},
] as const;
const referralGroupSize=10;
const referralRpcPageSize=20;

// Owner-only progress RPC preserves the original 21-row lookahead.
async function loadAllOwnerReferrals(isLive:()=>boolean):Promise<Row[]|null>{
 const byId=new Map<string,Row>();
 for(let offset=0;offset<=10000;offset+=referralRpcPageSize){
  if(!isLive())return null;
  const batch=rows(await rpc('rewards_owner_referrals_progress',{p_offset:offset}));
  if(!isLive())return null;
  for(const record of batch.slice(0,referralRpcPageSize)){
   const id=str(record.referral_id);
   if(!id||!Object.prototype.hasOwnProperty.call(states,str(record.state)))throw new Error('Invalid referral record');
   byId.set(id,record);
  }
  if(batch.length<=referralRpcPageSize)return [...byId.values()].sort((a,b)=>Date.parse(str(b.requested_at))-Date.parse(str(a.requested_at))||str(a.referral_id).localeCompare(str(b.referral_id)));
 }
 throw new Error('Referral pagination limit reached');
}
function OwnerReferralProgress({record:r}:{record:Row}){
 if(r.state!=='approved'&&r.state!=='credited')return null;
 if(r.state==='credited'&&Number(r.award_points)===80)return <p className="cc-success" role="status">✓ ۸۰ امتیاز واریز شد</p>;
 const days=Number(r.streak_days),points=Number(r.activity_points);
 if(r.streak_days==null||r.activity_points==null||typeof r.qualified!=='boolean'||!Number.isInteger(days)||days<0||days>7||!Number.isFinite(points)||points<0||r.state==='credited')return <p className="cc-muted">وضعیت پیشرفت در دسترس نیست؛ تازه‌سازی کنید.</p>;
 const percent=r.qualified?100:Math.min(99,Math.round(Math.min(days/7,points/70)*100));
 return <div className="cc-owner-progress" style={{display:'grid',gap:8,marginTop:8}}>
  <div className="cc-referral-row"><strong>پیشرفت دریافت ۸۰ امتیاز</strong><strong>{n(percent)}٪</strong></div>
  <div className="cc-progress" role="progressbar" aria-label="پیشرفت معرفی" aria-valuemin={0} aria-valuemax={100} aria-valuenow={percent}>{Array.from({length:7},(_,j)=><span key={j} className={j<days?'filled':''}/>)}</div>
  <div className="cc-referral-row"><small>{n(days)} از ۷ روز پیوسته</small><small>{n(points)} از ۷۰ امتیاز فعالیت</small></div>
  {r.qualified?<small className="cc-success">شرایط فعالیت تکمیل شده؛ در انتظار پرداخت خودکار</small>:<small className="cc-muted">{days<7?n(7-days)+' روز پیوسته باقی‌مانده': 'شرط روزهای پیوسته تکمیل شده'}{points<70?' · '+n(70-points)+' امتیاز فعالیت باقی‌مانده':''}</small>}
 </div>;
}
export function RewardsOwnerReferrals(){
 const [list,setList]=useState<Row[]>([]),[version,setVersion]=useState(0),[loading,setLoading]=useState(false),[saving,setSaving]=useState(false),[loaded,setLoaded]=useState(false),[error,setError]=useState(''),[notice,setNotice]=useState(''),[decision,setDecision]=useState<{id:string;approve:boolean}|null>(null),[reason,setReason]=useState(''),[lateFor,setLateFor]=useState<string|null>(null),[lateChecked,setLateChecked]=useState(false);
 const [expanded,setExpanded]=useResumeChoice<boolean>('owner-referrals-expanded',false,isBoolean),[groupMask,setGroupMask]=useResumeChoice<number>('owner-referrals-groups',0,(v)=>typeof v==='number'&&Number.isInteger(v)&&v>=0&&v<=7),[limits,setLimits]=useState<Record<string,number>>({});
 const busy=loading||saving;
 const refresh=()=>{setLoading(true);setVersion(v=>v+1);};
 const toggle=()=>{if(saving)return;if(expanded){setExpanded(false);setGroupMask(0);setLimits({});setDecision(null);setReason('');setLateFor(null);setLateChecked(false);setNotice('');setError('');}else{setLoading(true);setLoaded(false);setExpanded(true);}};
 useEffect(()=>{if(!expanded)return;let live=true;setLoading(true);setError('');void loadAllOwnerReferrals(()=>live).then(v=>{if(live&&v!==null){setList(v);setLoaded(true);}}).catch(e=>{if(live)setError(friendly(e));}).finally(()=>{if(live)setLoading(false);});return()=>{live=false}},[expanded,version]);
 const submit=async(e:React.FormEvent)=>{e.preventDefault();if(!decision||busy||!reason.trim()||(lateFor===decision.id&&!lateChecked))return;setSaving(true);setNotice('');setError('');try{if(decision.approve&&lateFor===decision.id&&lateChecked){await rpc('rewards_owner_approve_late_referral',{p_referral:decision.id,p_reason:reason.trim()});}else{await rpc('rewards_owner_decide_referral',{p_referral:decision.id,p_approve:decision.approve,p_reason:reason.trim()});}setDecision(null);setReason('');setLateFor(null);setLateChecked(false);setNotice('تصمیم مالک ثبت شد.');refresh();}catch(e){if(decision.approve&&e instanceof Error&&/already active before request/i.test(e.message)){setLateFor(decision.id);setLateChecked(false);setError('این عضو پیش از ثبت معرفی فعالیت داشته است. فقط اگر از دعوت واقعی او مطمئن هستید، تأیید استثنایی را انتخاب کنید.');}else setError(friendly(e));}finally{setSaving(false);}};
 return <section className="cc-panel cc-owner-referrals" dir="rtl" aria-label="مدیریت معرفی اعضا">
 <h3><button className="cc-owner-toggle" type="button" aria-expanded={expanded} onClick={toggle} disabled={saving}><span>مدیریت معرفی اعضا</span><ChevronDown size={20} aria-hidden="true"/></button></h3>
 {expanded&&<><div className="cc-list-title"><span className="cc-muted">{loaded? n(list.length)+' معرفی ثبت‌شده':loading?'در حال دریافت معرفی‌ها…':''}</span><button className="cc-secondary" type="button" onClick={refresh} disabled={busy}>تازه‌سازی</button></div>
 {notice&&<p className="cc-success" role="status">{notice}</p>}{error&&<p className="cc-error" role="alert">{error}</p>}
 {loading&&<p className="cc-muted" role="status">در حال دریافت اطلاعات…</p>}
 {loaded&&referralGroups.map(group=>{
   const items=list.filter(r=>(group.states as readonly string[]).includes(str(r.state)));
   const bit=1<<referralGroups.indexOf(group),open=!!(groupMask&bit),limit=limits[group.key]??referralGroupSize;
   return <section className={'cc-owner-group cc-owner-group-'+group.key} key={group.key}>
     <h4><button type="button" className="cc-owner-toggle" aria-expanded={open} onClick={()=>setGroupMask(g=>g^bit)}><span>{group.label}</span><span className="cc-owner-count">{n(items.length)}</span><ChevronDown size={18} aria-hidden="true"/></button></h4>
     {open&&<div className="cc-owner-group-body">
       {items.slice(0,limit).map(r=><article className="cc-referral" key={str(r.referral_id)}><div className="cc-referral-row"><strong>{states[str(r.state)]}</strong><small>{date(r.requested_at)}</small></div><div className="cc-people"><div><small>معرف</small><strong>{str(r.referrer_name)||'—'}</strong><bdi dir="ltr">{str(r.referrer_plato_id)||'—'}</bdi></div><div><small>معرفی‌شده</small><strong>{str(r.invited_name)||'هنوز متصل نشده'}</strong><bdi dir="ltr">{str(r.invited_plato_id)}</bdi></div></div>
 <OwnerReferralProgress record={r}/>
 {r.state==='pending'&&<><div className="cc-tabs"><button type="button" className="cc-primary" disabled={busy||!r.ready_to_approve} onClick={()=>{setDecision({id:str(r.referral_id),approve:true});setReason('');setLateFor(null);setLateChecked(false);setError('');}}>تأیید معرفی</button><button type="button" className="cc-secondary" disabled={busy} onClick={()=>{setDecision({id:str(r.referral_id),approve:false});setReason('');setLateFor(null);setLateChecked(false);setError('');}}>رد معرفی</button></div>{!r.ready_to_approve&&<p className="cc-muted">حساب و Plato ID معتبر عضو جدید لازم است.</p>}</>}
 {decision?.id===r.referral_id&&<form onSubmit={submit} className="cc-decision"><label htmlFor="cc-reason">{decision.approve?'دلیل و تأیید دعوت واقعی به گروه':'دلیل رد معرفی'}</label><textarea id="cc-reason" value={reason} onChange={e=>setReason(e.target.value)} required maxLength={300} rows={2}/>{decision.approve&&lateFor===decision.id&&<><p className="cc-muted">تأیید استثنایی، امتیاز یا فعالیت قبل از ثبت معرفی را محاسبه نمی‌کند؛ ۷ روز پیوسته و ۷۰ امتیاز جدید همچنان الزامی است.</p><label><input type="checkbox" checked={lateChecked} onChange={e=>setLateChecked(e.target.checked)}/> دعوت واقعی به گروه را تأیید می‌کنم و از ثبت دیرهنگام مطلع هستم.</label></>}<button type="submit" className="cc-primary" disabled={busy||!reason.trim()||(lateFor===decision.id&&!lateChecked)}>{lateFor===decision.id?'ثبت تأیید استثنایی':'ثبت تصمیم'}</button><button type="button" className="cc-secondary" onClick={()=>{setDecision(null);setLateFor(null);setLateChecked(false);setError('');}}>انصراف</button></form>}
 </article>)}
       {!items.length&&<p className="cc-muted">درخواستی در این دسته وجود ندارد.</p>}
       {items.length>limit&&<button type="button" className="cc-secondary" onClick={()=>setLimits(l=>({...l,[group.key]:limit+referralGroupSize}))}>نمایش بیشتر ({n(items.length-limit)} مورد باقی‌مانده)</button>}
     </div>}
   </section>
 })}
 </>}
 </section>;
}
