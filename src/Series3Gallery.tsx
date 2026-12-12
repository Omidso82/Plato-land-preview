import {GroupInviteLink} from './GroupInvite';
import React,{useEffect,useRef,useState} from 'react';
import {Crown,UsersRound,ArrowUpRight,ArrowLeft,ChevronRight,Archive,PlayCircle,X,Volume2,VolumeX} from 'lucide-react';
import {supabase} from './supabase';
import TemporaryPageHeader from './TemporaryPageHeader';
import PublicSiteHeader,{PublicSiteFooter} from './PublicSiteHeader';
import {isSeries3RulesVideoKey,series3RulesVideoUrl} from './series3RulesVideoClient';
import {isSeries3TeaserKey,series3TeaserUrl} from './series3TeaserClient';
import {isSeries3PosterKey,series3PosterUrl} from './series3PosterClient';
import Series3PublicDashboard from './Series3PublicDashboard';
import {TournamentDirectoryEntry,type PublicTournamentEntry} from './PublicTournamentDirectory';
import {trackDataRead} from './publicReadCache';

const backgammonArchiveEntries: readonly PublicTournamentEntry[] = [
 {id:'series1',title:'آرشیو مسابقات سری اول',game:'تخته‌نرد',state:'archive',href:'/series1-archive/'},
 {id:'series2',title:'آرشیو مسابقات سری دوم',game:'تخته‌نرد',state:'archive',href:'/?page=series2-archive'},
];

type PublicSeries3Status = {active: boolean; stages: {key: string; starts_at: string}[]};

export default function Series3Gallery({tournamentEntries = [], tournamentEntriesPending = false, showTournamentEntry = false}:{
 tournamentEntries?: readonly PublicTournamentEntry[];
 tournamentEntriesPending?: boolean;
 showTournamentEntry?: boolean;
} = {}){
 const [bfArchived,setBfArchived]=useState<boolean|null>(null);
 useEffect(()=>{let alive=true;async function refresh(){try{const d=await trackDataRead(async()=>{const r=await fetch('https://dfrppbapaaydbjeflozw.supabase.co/functions/v1/plato-land-black-friday-registration',{cache:'no-store'});if(!r.ok)throw new Error('Public event status unavailable');return r.json()});if(alive&&typeof d.archived==='boolean')setBfArchived(d.archived);}catch{}}void refresh();window.addEventListener('focus',refresh);return()=>{alive=false;window.removeEventListener('focus',refresh)}},[]);
 const [series3StatusPending,setSeries3StatusPending]=useState(true);
 const [series3Status,setSeries3Status]=useState<PublicSeries3Status | null>(null);
 const [archiveStatus,setArchiveStatus]=useState({series3:false,series4:false});
 const [archiveStatusReady,setArchiveStatusReady]=useState(false);
 const [predictionSeries,setPredictionSeries]=useState<number[]>([]);
 useEffect(()=>{if(!supabase||!archiveStatusReady)return;let alive=true;async function refresh(){try{const [b,c]=await trackDataRead(()=>Promise.all([supabase!.from('plato_land_prediction_campaigns').select('id').eq('event_key','series3').in('status',['published','closed']).limit(1),supabase!.rpc('series4_public_prediction_campaigns')]));if(alive)setPredictionSeries([...(!archiveStatus.series3&&!b.error&&b.data?.length?[3]:[]),...(!archiveStatus.series4&&!c.error&&c.data?.length?[4]:[])]);}catch{if(alive)setPredictionSeries([])}}void refresh();window.addEventListener('focus',refresh);return()=>{alive=false;window.removeEventListener('focus',refresh)}},[archiveStatusReady,archiveStatus.series3,archiveStatus.series4]);
 useEffect(()=>{
  let active=true;
  let request=0;
  async function readStatus(){
   const seq=++request;
   async function readActiveStatus(){
    try {
     const response=await trackDataRead(()=>supabase!.rpc('plato_temp_public_series3_active'));
     if(!active||seq!==request)return;
     const data=response?.data;
     setSeries3Status(!response?.error && data && typeof data.active === 'boolean' && Array.isArray(data.stages) ? data : null);
    }catch{
     if(active&&seq===request)setSeries3Status(null);
    }finally{
     if(active&&seq===request)setSeries3StatusPending(false);
    }
   }
   void readActiveStatus();
   try {
    const response=await trackDataRead(()=>supabase!.rpc('plato_temp_public_archive_status'));
    if(!active||seq!==request)return;
    if(!response?.error&&response?.data){setArchiveStatus({series3:response.data.series3===true,series4:response.data.series4===true});setArchiveStatusReady(true)}
   } catch {
    if(active&&seq===request)setArchiveStatus({series3:false,series4:false});
   }
  }
  void readStatus();
  window.addEventListener('focus',readStatus);
  return()=>{active=false;window.removeEventListener('focus',readStatus);};
 },[]);

 const [poster,setPoster]=useState('');
 const [rulesVideo,setRulesVideo]=useState('');
 const [teaserVideo,setTeaserVideo]=useState('');
 const [heroMode,setHeroMode]=useState<'poster'|'video'|null>(null);
 const [videoOpen,setVideoOpen]=useState(false);
 const [heroVideoFailed,setHeroVideoFailed]=useState(false);
 const [teaserMuted,setTeaserMuted]=useState(true);
 const teaserElement=useRef<HTMLVideoElement|null>(null);
 async function recordVideoOpen(){
  if(!supabase)return;
  try{
   // Fresh one-time values for this click only; no persistent visitor identity is created.
   const {error}=await supabase.from('plato_land_series3_video_events').insert({
    visitor_id:crypto.randomUUID(),session_id:crypto.randomUUID(),event_type:'modal_open',watched_seconds:0
   });
   if(error)console.warn('Series 3 video open count was not recorded',error.message);
  }catch(error){console.warn('Series 3 video open count failed',error);}
 }
 function openRulesVideo(){setVideoOpen(true);void recordVideoOpen();}
 function closeRulesVideo(){setVideoOpen(false);}

 useEffect(()=>{
  let active=true;
  async function load(){
   if(!supabase)return;
   const {data:homeSettings,error:homeSettingsError}=await trackDataRead(()=>supabase!.from('plato_land_series3_home_media_settings').select('media_mode,storage_path,poster_storage_path').eq('id',1).maybeSingle());
   if(!active)return;
   if(homeSettingsError||!homeSettings||!['poster','video'].includes(homeSettings.media_mode)){
    setHeroMode(null);
   }else if(homeSettings.media_mode==='video'&&homeSettings.storage_path){
    // Lock the page to video mode before loading any video asset.
    // The exact immutable R2 key is read from Supabase; there is no Storage fallback.
    setHeroMode('video');
    const teaserKey=typeof homeSettings.storage_path==='string'?homeSettings.storage_path:'';
    if(isSeries3TeaserKey(teaserKey)){
     try{
      const url=series3TeaserUrl(teaserKey);
      const response=await trackDataRead(()=>fetch(url,{method:'HEAD',mode:'cors',cache:'no-store'}));
      const size=Number(response.headers.get('Content-Length')||'0');
      const type=(response.headers.get('Content-Type')||'').split(';')[0].trim().toLowerCase();
      if(active&&response.ok&&size>0&&type==='video/mp4')setTeaserVideo(url);
     }catch(error){console.warn('Series 3 teaser is not available from R2.',error);}
    }
   }else if(homeSettings.media_mode==='poster'){
    // Only load the poster after the admin has explicitly selected poster mode.
    setHeroMode('poster');
    const posterKey=typeof homeSettings.poster_storage_path==='string'?homeSettings.poster_storage_path:'';
    if(isSeries3PosterKey(posterKey)){
     try{
      const url=series3PosterUrl();
      const response=await trackDataRead(()=>fetch(url,{method:'HEAD',mode:'cors',cache:'no-store'}));
      const size=Number(response.headers.get('Content-Length')||'0');
      const type=(response.headers.get('Content-Type')||'').split(';')[0].trim().toLowerCase();
      if(active&&response.ok&&size>0&&['image/jpeg','image/png','image/webp'].includes(type))setPoster(url+'&v='+encodeURIComponent(String(size)));
     }catch(error){console.warn('Series 3 poster is not available from R2.',error);}
    }else if(!posterKey){
     // Transitional legacy read only: keep the current Supabase poster visible until an R2 upload is verified and referenced.
     const imageStorage=supabase.storage.from('series3-slides');
     const {data:posterItems,error:posterError}=await trackDataRead(()=>imageStorage.list('poster',{limit:10}));
     if(active&&!posterError){
      const item=(posterItems||[]).find(x=>x.name==='series3-main-poster');
      if(item){const url=imageStorage.getPublicUrl('poster/series3-main-poster').data.publicUrl;setPoster(url+'?v='+encodeURIComponent(item.updated_at||item.created_at||''));}
     }
    }
   }
    const {data:settings,error:settingsError}=await trackDataRead(()=>supabase!.from('plato_land_series3_video_settings').select('storage_path,is_active').eq('id',1).maybeSingle());
   if(active&&!settingsError&&settings?.is_active&&typeof settings.storage_path==='string'&&isSeries3RulesVideoKey(settings.storage_path)){
    try{
     const url=series3RulesVideoUrl(settings.storage_path);
     const response=await trackDataRead(()=>fetch(url,{method:'HEAD',mode:'cors',cache:'no-store'}));
     const size=Number(response.headers.get('Content-Length')||'0');
     const type=(response.headers.get('Content-Type')||'').split(';')[0].trim().toLowerCase();
     if(active&&response.ok&&size>0&&type==='video/mp4')setRulesVideo(url);
    }catch(error){console.warn('Series 3 rules video is not available from R2 yet.',error);}
   }
  }
  void load();return()=>{active=false};
 },[]);

 useEffect(()=>{if(!videoOpen)return;
  const close=(e:KeyboardEvent)=>{if(e.key==='Escape')closeRulesVideo()};
  window.addEventListener('keydown',close);return()=>window.removeEventListener('keydown',close)
 },[videoOpen]);

 const entries: PublicTournamentEntry[] = [
  ...tournamentEntries.filter(entry=>entry.id!=='series4'||!archiveStatus.series4),
  ...backgammonArchiveEntries,
 ];
 if(bfArchived===true)entries.unshift({id:'black-friday',title:'تورنمنت حذفی بلک فرایدی',game:'تخته‌نرد',state:'archive',href:'/?page=black-friday',format:'تیمی · ۵ و ۶ آذر ۱۴۰۵'});
 if(archiveStatus.series3){
  entries.push({id:'series3',title:'آرشیو مسابقات سری سوم',game:'تخته‌نرد',state:'archive',href:'/series3/#series3-archive'});
 }else if(series3Status?.active){
  entries.unshift({id:'series3',title:'سری سوم تخته‌نرد',game:'تخته‌نرد',state:'active',href:'/series3/#series3-dashboard',format:'چندروزه · گروهی و حذفی',poster:poster||undefined});
 }
 if(archiveStatus.series4){
  entries.push({id:'series4',title:'آرشیو مسابقات سری چهارم',game:'تخته‌نرد',state:'archive',href:'/series4-archive/'});
 }

 const [upcoming,setUpcoming]=useState<{id:string;title:string}[]>([]);
 const [upcomingLoaded,setUpcomingLoaded]=useState(false);
 const upcomingId=showTournamentEntry?new URLSearchParams(window.location.search).get('upcoming'):null;
 const tournamentId=showTournamentEntry?new URLSearchParams(window.location.search).get('tournament'):null;
 const selectedTournament=tournamentId?tournamentEntries.find(x=>x.id==='tournament-'+tournamentId):undefined;
 useEffect(()=>{if(!showTournamentEntry)return;let alive=true;async function load(){try{const r=await trackDataRead(()=>supabase?.from('plato_temp_upcoming_announcements').select('id,title').eq('visible',true).order('created_at',{ascending:false}));if(alive&&r&&!r.error){setUpcoming(r.data||[]);setUpcomingLoaded(true)}}catch{}}void load();return()=>{alive=false}},[showTournamentEntry]);
 if(tournamentId){if(!selectedTournament&&tournamentEntriesPending)return <main dir="rtl" style={{minHeight:'100vh',background:'#111113',color:'#f0d99f',padding:20}}><TemporaryPageHeader backHref="/#temporary-active" backLabel="بازگشت به مسابقات"/><p role="status" aria-busy="true" style={{textAlign:'center',padding:48}}>در حال دریافت اطلاعات مسابقه…</p><PublicSiteFooter/></main>;return <main dir="rtl" style={{minHeight:'100vh',background:'#111113',color:'#f0d99f',padding:20}}><TemporaryPageHeader backHref="/#temporary-active" backLabel="بازگشت به مسابقات"/><article style={{maxWidth:760,margin:'28px auto',padding:24,border:'1px solid #b18b45',borderRadius:16,background:'#171819',lineHeight:1.9}}>{selectedTournament?<><p style={{color:'#e4c77e',fontWeight:800}}>{selectedTournament.state==='registration'?'ثبت‌نام باز':selectedTournament.state==='active'?'در حال برگزاری':'منتشرشده'}</p><h1>{selectedTournament.title}</h1><p>{selectedTournament.game}</p>{selectedTournament.description&&<p>{selectedTournament.description}</p>}{selectedTournament.registrationStartsAt&&<p>شروع ثبت‌نام: {new Intl.DateTimeFormat('fa-IR-u-ca-persian',{timeZone:'Asia/Tehran',dateStyle:'long',timeStyle:'short'}).format(new Date(selectedTournament.registrationStartsAt))}</p>}{selectedTournament.startsAt&&<p>شروع مسابقه: {new Intl.DateTimeFormat('fa-IR-u-ca-persian',{timeZone:'Asia/Tehran',dateStyle:'long',timeStyle:'short'}).format(new Date(selectedTournament.startsAt))}</p>}<p>ظرفیت: {selectedTournament.capacity===null||selectedTournament.capacity===undefined?'نامحدود':selectedTournament.capacity}</p>{selectedTournament.prizeDetails&&<section><h2>جوایز مسابقه</h2><p>{selectedTournament.prizeDetails}</p></section>}{selectedTournament.rules&&<section><h2>قوانین مسابقه</h2><p>{selectedTournament.rules}</p></section>}{selectedTournament.state==='registration'&&<a href="/account?page=register" className="tournament-directory__action">رفتن به صفحهٔ ثبت‌نام</a>}</>:<p>این مسابقه در دسترس نیست.</p>}</article><PublicSiteFooter/></main>}
 if(upcomingId){const item=upcoming.find(x=>x.id===upcomingId);return <main dir="rtl" style={{minHeight:'100vh',background:'#111113',color:'#f0d99f',padding:20}}><TemporaryPageHeader backHref="/#temporary-upcoming" backLabel="بازگشت به مسابقات"/><section style={{textAlign:'center',padding:'48px 16px'}}>{item?<><Crown size={48}/><h1>{item.title}</h1><h2>به‌زودی...</h2><p>اطلاعات تکمیلی به‌زودی اعلام خواهد شد.</p></>:<p>{upcomingLoaded?'این مسابقه در دسترس نیست.':<span aria-busy="true" aria-label="در حال دریافت اطلاعات" style={{display:'block',minHeight:36}}/>}</p>}</section><PublicSiteFooter/></main>}
 entries.push(...upcoming.map(x=>({id:'announcement-'+x.id,title:x.title,game:'',state:'upcoming' as const,href:'/?upcoming='+x.id})));
 const activeContent = <>
   {!showTournamentEntry&&(heroMode==='video'&&teaserVideo&&!heroVideoFailed?<section style={{position:'relative',marginBottom:16}}><video ref={teaserElement} key={teaserVideo} src={teaserVideo} crossOrigin="anonymous" autoPlay muted={teaserMuted} loop playsInline preload="auto" onCanPlay={()=>{if(teaserElement.current){teaserElement.current.muted=teaserMuted;void teaserElement.current.play().catch(()=>{});}}} onError={()=>setHeroVideoFailed(true)} aria-label="تیزر مسابقات سری سوم" style={{width:'100%',maxHeight:420,objectFit:'contain',display:'block',background:'#08090b'}}/><button type="button" onClick={()=>{const nextMuted=!teaserMuted;setTeaserMuted(nextMuted);if(teaserElement.current){teaserElement.current.muted=nextMuted;if(!nextMuted){teaserElement.current.volume=1;void teaserElement.current.play().catch(()=>{});}}}} aria-label={teaserMuted?'فعال‌کردن صدای تیزر':'قطع صدای تیزر'} style={{position:'absolute',bottom:12,right:12,zIndex:2,display:'inline-flex',alignItems:'center',justifyContent:'center',padding:6,border:0,borderRadius:6,background:'rgba(0,0,0,.28)',color:'#f4dfad',cursor:'pointer',boxShadow:'none'}}>{teaserMuted?<VolumeX size={16}/>:<Volume2 size={16}/>}</button></section>:heroMode==='poster'&&poster?<section style={{background:'transparent',border:0,borderRadius:0,padding:0,marginBottom:16}}><img src={poster} alt="پوستر اصلی سری سوم" style={{width:'100%',maxHeight:420,objectFit:'contain',display:'block',borderRadius:10}}/></section>:null)}
   {bfArchived===false&&<section style={{margin:'0 0 18px',padding:16,border:'1px solid #b18b45',borderRadius:13,background:'linear-gradient(115deg,#322714,#141416)'}}><div style={{display:'flex',alignItems:'center',gap:10}}><Crown size={24} color="#d6b46d"/><strong style={{color:'#f0d99f',fontSize:17}}>تورنمنت بلک فرایدی</strong></div><p style={{fontSize:13,color:'#c8b58c',lineHeight:1.8}}>مسابقات حذفی تیمی تخته‌نرد · ۱۶ بازیکن · جایزه ۵۰ پیپ</p><a href="/?page=black-friday" style={{display:'flex',justifyContent:'center',alignItems:'center',gap:8,padding:12,borderRadius:9,background:'linear-gradient(120deg,#b48b43,#e4c77e)',color:'#17130b',fontWeight:900,textDecoration:'none'}}>ورود به تورنمنت <ArrowLeft size={16}/></a></section>}
   {!showTournamentEntry&&rulesVideo&&<button type="button" onClick={openRulesVideo} style={{width:'100%',display:'flex',alignItems:'center',justifyContent:'center',gap:10,padding:'16px',marginBottom:18,border:'1px solid #b18b45',borderRadius:13,background:'linear-gradient(120deg,#2a2114,#151416)',color:'#f0d99f',fontSize:15,fontWeight:900,cursor:'pointer'}}><PlayCircle size={23}/> قوانین مهم سری سوم</button>}
   {predictionSeries.filter(n=>showTournamentEntry||n===3).map(n=><section key={n} style={{display:'flex',alignItems:'center',justifyContent:'space-between',gap:12,flexWrap:'wrap',padding:'15px 16px',margin:'0 0 18px',border:'1px solid #b18b45',borderRadius:13,background:'linear-gradient(115deg,rgba(50,39,20,.96),rgba(20,20,22,.98))'}}>
    <div style={{display:'flex',alignItems:'center',gap:11,minWidth:0}}><span style={{width:38,height:38,display:'grid',placeItems:'center',borderRadius:10,background:'rgba(214,180,109,.14)',flexShrink:0}}><Crown size={20} color="#d6b46d"/></span><div><div style={{fontSize:15,fontWeight:900,color:'#f0d99f'}}>پیش‌بینی‌های {n===3?'سری سوم':'سری چهارم'}</div><div style={{fontSize:11,color:'#c8b58c',marginTop:4}}></div></div></div>
    <a href={n===3?"/predictions":"/series4-predictions/"} style={{display:'inline-flex',alignItems:'center',justifyContent:'center',gap:7,padding:'10px 15px',border:'1px solid #b18b45',borderRadius:9,color:'#17130b',background:'linear-gradient(120deg,#b48b43,#e4c77e)',textDecoration:'none',fontSize:12,fontWeight:900,whiteSpace:'nowrap'}}>مشاهده پیش‌بینی‌ها <ArrowLeft size={15}/></a>
   </section>)}
   {!showTournamentEntry&&<Series3PublicDashboard archived={archiveStatus.series3} activeStatus={series3Status?.active} officialStages={series3Status?.stages}/>}
 </>;
 return <main className={showTournamentEntry?'public-home-shell':undefined} dir="rtl" style={{minHeight:'100vh',background:'radial-gradient(ellipse at top,#2a2112 0%,#101114 48%,#08090b 100%)',color:'#f4ead2',padding:'24px 14px 48px',fontFamily:'inherit'}}>
  <div className={showTournamentEntry?'public-home-content':undefined} style={{maxWidth:920,margin:'0 auto'}}>
   {showTournamentEntry ? <PublicSiteHeader current="tournaments" showSlogan/> : <TemporaryPageHeader backHref="/" backLabel="بازگشت به صفحه اصلی"/>}
   {showTournamentEntry && <section aria-label="عضویت در گروه پلاتولند" style={{margin:'0 auto 16px',width:'85%',maxWidth:420,boxSizing:'border-box',padding:10,border:'1px solid #b18b45',borderRadius:13,background:'linear-gradient(115deg,#322714,#141416)',display:'grid',gap:8}}><div style={{display:'flex',alignItems:'center',justifyContent:'center',gap:8}}><span style={{width:32,height:32,display:'grid',placeItems:'center',borderRadius:10,background:'#3b301c',flexShrink:0}}><UsersRound size={19} color="#e4c77e"/></span><div><strong style={{color:'#f0d99f',fontSize:14}}>عضو خانواده پلاتولند شوید</strong></div></div><GroupInviteLink style={{display:'flex',alignItems:'center',justifyContent:'center',gap:8,padding:8,fontSize:13,borderRadius:9,background:'linear-gradient(120deg,#b48b43,#e4c77e)',color:'#17130b',fontWeight:900,textDecoration:'none'}}>عضویت در گروه Plato <ArrowUpRight size={17}/></GroupInviteLink></section>}
   {showTournamentEntry ? <TournamentDirectoryEntry entries={entries} activePending={series3StatusPending||tournamentEntriesPending} activeContent={activeContent}/> : activeContent}
   {!showTournamentEntry &&
   <section id="temporary-archive" aria-label="آرشیو مسابقات">{bfArchived===true&&<p><a href="/?page=black-friday" style={{color:"#f0d99f"}}>آرشیو تورنمنت بلک فرایدی</a></p>}
   <p><a href="/series1-archive/" style={{color:'#f0d99f'}}>آرشیو مسابقات سری اول</a></p>
   {archiveStatus.series4 && <p><a href="/series4-archive/" style={{color:'#f0d99f'}}>آرشیو مسابقات سری چهارم</a></p>}
   <section style={{display:'flex',alignItems:'center',justifyContent:'space-between',gap:12,flexWrap:'wrap',padding:'13px 16px',margin:'16px 0 0',border:'1px solid rgba(140,106,52,.65)',borderRadius:12,background:'linear-gradient(110deg,rgba(42,33,20,.88),rgba(20,20,22,.96))'}}>
    <div style={{display:'flex',alignItems:'center',gap:10,minWidth:0}}><span style={{width:34,height:34,display:'grid',placeItems:'center',borderRadius:9,background:'rgba(214,180,109,.12)',flexShrink:0}}><Archive size={18} color="#d6b46d"/></span><div><div style={{fontSize:13,fontWeight:800,color:'#f0d99f'}}>آرشیو مسابقات سری دوم</div><div style={{fontSize:11,color:'#b7a27b',marginTop:3}}>مشاهده نتایج و سوابق دوره گذشته</div></div></div>
    <a href="/?page=series2-archive" style={{display:'inline-flex',alignItems:'center',justifyContent:'center',gap:7,padding:'9px 13px',border:'1px solid #8c6a34',borderRadius:9,color:'#f0d99f',background:'#211b12',textDecoration:'none',fontSize:12,fontWeight:800,whiteSpace:'nowrap'}}>ورود به آرشیو <ChevronRight size={15}/></a>
   </section>
   </section>
   }
   {videoOpen&&<div role="dialog" aria-modal="true" aria-label="قوانین مهم سری سوم" onClick={closeRulesVideo} style={{position:'fixed',inset:0,zIndex:9999,background:'rgba(0,0,0,.88)',display:'grid',placeItems:'center',padding:14}}>
    <section onClick={e=>e.stopPropagation()} style={{width:'min(960px,100%)',background:'#111214',border:'1px solid #8c6a34',borderRadius:14,padding:12,boxShadow:'0 20px 80px #000'}}>
     <div style={{display:'flex',alignItems:'center',justifyContent:'space-between',gap:10,marginBottom:10,color:'#f0d99f',fontWeight:800}}><span>قوانین مهم سری سوم</span><button type="button" aria-label="بستن ویدیو" onClick={closeRulesVideo} style={{background:'transparent',border:0,color:'#f0d99f',cursor:'pointer'}}><X size={23}/></button></div>
     <video key={rulesVideo} src={rulesVideo} crossOrigin="anonymous" controls playsInline autoPlay style={{display:'block',width:'100%',maxHeight:'75vh',background:'#000',borderRadius:8}}/>
    </section>
   </div>}
   {showTournamentEntry&&<PublicSiteFooter/>}
  </div>
 </main>;
}
