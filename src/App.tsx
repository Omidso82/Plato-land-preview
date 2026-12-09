Warning: truncated output (original token count: 31791)
Total output lines: 522

import PublicSiteHeader,{PublicSiteFooter} from './PublicSiteHeader';
import './styles.css';
import { formatIranDate, formatIranDateTime, jalaliDateToIso, formatIranJalaliDateInput, formatIranClockInput, iranJalaliDateTimeToIso } from './iranDate';
import './admin-dashboard.css';
import CompetitionVisuals from './CompetitionVisuals';
import TournamentManagerDashboard from './TournamentManagerDashboard';
import TournamentManagerOperations from './TournamentManagerOperations';
import NewsCenter from './NewsCenter';
import SitePages from './SitePages';
import RecentChampions from './RecentChampions';
import GameCatalog from './GameCatalog';
import PublicParticipants from './PublicParticipants';
import PublicResults from './PublicResults';
import OwnerWorkspace from './OwnerWorkspace';
import OwnerExports from './OwnerExports';
import { MaintenanceGate, MaintenanceManager } from './MaintenanceMode';
import OwnerAuditLog from './OwnerAuditLog';
import OwnerSiteHealth from './OwnerSiteHealth';
import OwnerHelpCenter from './OwnerHelpCenter';
import OwnerBulkOperations from './OwnerBulkOperations';
import NotificationBell from './NotificationBell';
import PlayerTournamentHub from './PlayerTournamentHub';
import { supabase, supabaseConfigured } from './supabase';
import React, { useEffect, useMemo, useRef, useState } from 'react';
import {useAuthProfile} from './AuthProfileContext';
import {navigateInternal} from './clientNavigation';
import {trackDataRead} from './publicReadCache';
import * as Lucide from 'lucide-react';
const Series2SlidesManager=React.lazy(()=>import('./Series2SlidesManager'));
const FallbackIcon = (props: any) => <span aria-hidden="true" style={{display:'inline-block',width:props.size||18,height:props.size||18,verticalAlign:'middle'}} />;
const { Crown=FallbackIcon, Trophy=FallbackIcon, Gamepad2=FallbackIcon, Users=FallbackIcon, Calendar=FallbackIcon, CalendarClock=FallbackIcon, ChevronLeft=FallbackIcon, Menu=FallbackIcon, X=FallbackIcon, ShieldCheck=FallbackIcon, Search=FallbackIcon, User=FallbackIcon, Medal=FallbackIcon, HelpCircle=FallbackIcon, CheckCircle2=FallbackIcon, Clock=FallbackIcon, Lock=FallbackIcon, Sparkles=FallbackIcon, ClipboardList=FallbackIcon, Plus=FallbackIcon, Pencil=FallbackIcon, Trash2=FallbackIcon, Eye=FallbackIcon, LogIn=FallbackIcon, LogOut=FallbackIcon, Settings=FallbackIcon, Download=FallbackIcon, ExternalLink=FallbackIcon, Settings2=FallbackIcon, Save=FallbackIcon, Camera=FallbackIcon } = Lucide as any;
const ImageIcon = (Lucide as any).Image || FallbackIcon;
const LinkIcon = (Lucide as any).Link || FallbackIcon;

type Status = 'در حال ثبت‌نام' | 'در حال برگزاری' | 'پایان‌یافته' | 'لغو شده' | 'پیش‌نویس' | 'بسته';
type Tournament = { id:string; game:string; title:string; series:string; description:string; rules:string; requireProfileScreenshot:boolean; capacity:string; capacityUnit:string; reserveEnabled:boolean; reserveCloseDaysBefore:string; prize:string; status:Status; published:boolean; date:string; completedAt:string; registrationStartsAt:string; registrationEndsAt:string; registrationStartDateInput:string; registrationStartTimeInput:string; registrationEndDateInput:string; registrationEndTimeInput:string; startsAt:string; startTime:string; participation:string; teamSize:string; teamEntry:string; progression:string; seedingMetric:string; seedingOrder:string; tieBreakers:string; qualifiersPerGroup:string; publicSeeding:boolean; publicDraw:boolean; publicTables:boolean; publicBracket:boolean };
type Registration = { id:string; name:string; platoId:string; tournamentId:string; screenshotName:string; status:'در انتظار بررسی'|'تأیید شده'|'رد شده'; participation?:'individual'|'team'; teamName?:string; teammates?:{name:string;platoId:string}[] };
type Profile = { name:string; platoId:string; avatar:string; loggedIn:boolean };
const blankTournament = ():Tournament => ({id:'',game:'تخته‌نرد',title:'',series:'',description:'',rules:'',requireProfileScreenshot:true,capacity:'',capacityUnit:'players',reserveEnabled:false,reserveCloseDaysBefore:'1',prize:'',status:'پیش‌نویس',published:false,date:'',completedAt:'',registrationStartsAt:'',registrationEndsAt:'',registrationStartDateInput:'',registrationStartTimeInput:'',registrationEndDateInput:'',registrationEndTimeInput:'',startsAt:'',startTime:'',participation:'individual',teamSize:'2',teamEntry:'preformed',progression:'groups_knockout',seedingMetric:'wins',seedingOrder:'desc',tieBreakers:'',qualifiersPerGroup:'2',publicSeeding:true,publicDraw:true,publicTables:true,publicBracket:true});
const blankProfile:Profile={name:'',platoId:'',avatar:'',loggedIn:false};
function tournamentFromDb(row:any):Tournament{const p=row.platform_settings&&typeof row.platform_settings==='object'?row.platform_settings:{};const prize=row.prize_details;const screenshotSetting=p.require_profile_screenshot??p.requireProfileScreenshot??row.require_profile_screenshot??row.requireProfileScreenshot;return {id:String(row.id),game:p.game||row.game_type||'تخته‌نرد',title:row.title||'',series:row.series_name||p.series||'',description:row.description||p.description||'',rules:row.rules||p.rules||'',requireProfileScreenshot:screenshotSetting===undefined?true:screenshotSetting===true||screenshotSetting==='true',capacity:row.capacity==null?(p.capacity||''):String(row.capacity),capacityUnit:p.capacity_unit||(p.participation==='team'?'teams':'players'),reserveEnabled:p.reserve_enabled===true,reserveCloseDaysBefore:String(p.reserve_close_days_before??1),prize:typeof prize==='string'?prize:(prize?.text||prize?.display||p.prize||''),status:row.status==='draft'?'پیش‌نویس':row.status==='ongoing'?'در حال برگزاری':row.status==='completed'?'پایان‌یافته':row.status==='cancelled'?'لغو شده':row.registration_open?'در حال ثبت‌نام':'بسته',published:row.status!=='draft',date:p.date||(row.starts_at?iranDateInputValue(row.starts_at):''),completedAt:row.completed_at||'',registrationStartsAt:row.registration_starts_at||'',registrationEndsAt:row.registration_ends_at||'',registrationStartDateInput:row.registration_starts_at?formatIranJalaliDateInput(row.registration_starts_at):'',registrationStartTimeInput:row.registration_starts_at?formatIranClockInput(row.registration_starts_at):'',registrationEndDateInput:row.registration_ends_at?formatIranJalaliDateInput(row.registration_ends_at):'',registrationEndTimeInput:row.registration_ends_at?formatIranClockInput(row.registration_ends_at):'',startsAt:row.starts_at||'',startTime:row.starts_at?formatIranClockInput(row.starts_at):'',participation:p.participation||'individual',teamSize:p.teamSize||'2',teamEntry:p.teamEntry||'preformed',progression:p.progression||'groups_knockout',seedingMetric:p.seedingMetric||'wins',seedingOrder:p.seedingOrder||'desc',tieBreakers:p.tieBreakers||'',qualifiersPerGroup:p.qualifiersPerGroup||'2',publicSeeding:p.publicSeeding!==false,publicDraw:p.publicDraw!==false,publicTables:p.publicTables!==false,publicBracket:p.publicBracket!==false};}
function iranDateInputValue(value:string|Date=new Date()){const d=value instanceof Date?value:new Date(value);if(Number.isNaN(d.getTime()))return '';const parts=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Tehran',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(d);const part=(k:string)=>parts.find(x=>x.type===k)?.value||'';return `${part('year')}-${part('month')}-${part('day')}`;}
function iranDateBoundary(date:string,time:'00:00:00'|'12:00:00'|'23:59:59'){return date?new Date(`${date}T${time}+03:30`).toISOString():null;}
function tournamentToDb(t:Tournament,id:string,createdBy:string){const capacity=Number.parseInt(t.capacity,10);const dbStatus=!t.published?'draft':t.status==='در حال برگزاری'?'ongoing':t.status==='پایان‌یافته'?'completed':t.status==='لغو شده'?'cancelled':'published';return {id,title:t.title.trim(),game_type:t.game||'تخته‌نرد',series_name:t.series||null,description:t.description||null,rules:t.rules||null,status:dbStatus,registration_open:t.status==='در حال ثبت‌نام',capacity:Number.isFinite(capacity)&&capacity>0?capacity:null,prize_details:{text:t.prize||''},starts_at:t.date&&t.startTime?iranJalaliDateTimeToIso(formatIranJalaliDateInput(t.date),t.startTime):null,completed_at:dbStatus==='completed'?(t.completedAt||new Date().toISOString()):null,registration_starts_at:t.registrationStartDateInput&&t.registrationStartTimeInput?iranJalaliDateTimeToIso(t.registrationStartDateInput,t.registrationStartTimeInput):null,registration_ends_at:t.registrationEndDateInput&&t.registrationEndTimeInput?iranJalaliDateTimeToIso(t.registrationEndDateInput,t.registrationEndTimeInput):null,created_by:createdBy,updated_at:new Date().toISOString(),platform_settings:{date:t.date||'',participation:t.participation,capacity_unit:t.capacityUnit,reserve_enabled:t.reserveEnabled,reserve_close_days_before:Number.parseInt(t.reserveCloseDaysBefore,10)||0,teamSize:t.teamSize,teamEntry:t.teamEntry,progression:t.progression,seedingMetric:t.seedingMetric,seedingOrder:t.seedingOrder,tieBreakers:t.tieBreakers,qualifiersPerGroup:t.qualifiersPerGroup,publicSeeding:t.progression==='knockout_only'?false:t.publicSeeding,publicDraw:t.publicDraw,publicTables:t.publicTables,publicBracket:t.publicBracket,require_profile_screenshot:t.requireProfileScreenshot}};}
function isValidPlatoId(value:string){return /^[A-Za-z0-9_-]+$/.test(value.trim());}
function avatarStoragePath(value:string){
 if(!value)return '';
 if(value.startsWith('http://')||value.startsWith('https://')){
  const markers=['/storage/v1/object/public/avatars/','/storage/v1/object/sign/avatars/','/storage/v1/object/authenticated/avatars/'];
  for(const marker of markers){const i=value.indexOf(marker);if(i>=0){try{return decodeURIComponent(value.slice(i+marker.length).split('?')[0]);}catch{return value.slice(i+marker.length).split('?')[0]}}}
  return '';
 }
 return value;
}
async function getPrivateAvatarUrl(value:string,userId:string,accessToken?:string){
 if(!value||!supabase)return '';
 if(value.startsWith('plato-land/accounts/'+userId+'/avatars/')){if(!accessToken)return '';try{const response=await fetch('https://plato-land-media-pages.pages.dev/api/profile-avatar?key='+encodeURIComponent(value),{headers:{Authorization:'Bearer '+accessToken},cache:'no-store'});return response.ok?URL.createObjectURL(await response.blob()):''}catch{return ''}}
 const path=avatarStoragePath(value);
 if(!path||!path.startsWith(userId+'/'))return '';
 const {data,error}=await supabase.storage.from('avatars').createSignedUrl(path,3600);
 return error||!data?.signedUrl?'':data.signedUrl;
}
function Brand({onClick}:{onClick:()=>void}) { return <button className="brand" onClick={onClick} aria-label="صفحه اصلی"><span className="brand-mark"><Crown size={27}/></span><span className="brand-copy"><strong>PLATO <em>LAND</em></strong><small>بازی، رقابت، قهرمانی</small></span></button> }

function jalaliParts(iso:string){if(!iso)return null;const d=new Date(iso+"T12:00:00Z");if(Number.isNaN(d.getTime()))return null;const p=new Intl.DateTimeFormat('en-US-u-ca-persian',{timeZone:'UTC',year:'numeric',month:'numeric',day:'numeric'}).formatToParts(d);const v=(k:string)=>Number(p.find(x=>x.type===k)?.value);return {year:v('year'),month:v('month'),day:v('day')};}
function jalaliToIso(value:string){return jalaliDateToIso(value);}
function isSeriesOne(value:string){const normalized=value.trim().toLowerCase().replace(/[يى]/g,'ی').replace(/‌/g,' ').replace(/\s+/g,' ');return normalized==='سری اول'||normalized==='series 1'||normalized==='series one';}
function JalaliDateInput({value,onChange,required=false}:{value:string;onChange:(value:string)=>void;required?:boolean}){const parts=jalaliParts(value);const shown=parts?String(parts.year).padStart(4,'0')+'/'+String(parts.month).padStart(2,'0')+'/'+String(parts.day).padStart(2,'0'):'';const [draft,setDraft]=useState(shown);useEffect(()=>setDraft(shown),[shown]);return <input type="text" inputMode="numeric" dir="ltr" className="jalali-date-input" aria-label="تاریخ شمسی" placeholder="۱۴۰۵/۰۸/۱۴" value={draft} required={required} onChange={e=>{const next=e.target.value.replace(/[۰-۹]/g,c=>String('۰۱۲۳۴۵۶۷۸۹'.indexOf(c)));setDraft(next);if(!next){onChange('');return;}const iso=jalaliToIso(next);if(iso)onChange(iso);}} onBlur={()=>{if(draft&&!jalaliToIso(draft))setDraft(shown);}}/>}
function App({publicAccountEntry=false,initialPage,initialAdminSection}:{publicAccountEntry?:boolean;initialPage?:string;initialAdminSection?:string}={}){
 const [tab,setTab]=useState(()=>{const value=initialPage||new URLSearchParams(window.location.search).get('page');return value&&['home','tournaments','news','guide','about','profile','login','signup','register','admin','admin-users'].includes(value)?value:publicAccountEntry?'login':'home'}),[mobileMenu,setMobileMenu]=useState(false),[search,setSearch]=useState('');
 const [selectedGame,setSelectedGame]=useState('');
 const [competitionSection,setCompetitionSection]=useState<'active'|'upcoming'|'archive'>('active');
 const [archiveYear,setArchiveYear]=useState('all');
 const [detailsTournament,setDetailsTournament]=useState<Tournament|null>(null);
 const [adminSection,setAdminSection]=useState(()=>{const requested=initialAdminSection||new URLSearchParams(window.location.search).get('section');const valid=['overview','requests','schedule','results','news','pages','games','workspace','exports','maintenance','audit','health','help','tournaments','managers','users','temporary','content','bulk','telegram','players','predictions','tools','analytics'];return requested&&valid.includes(requested)?requested:'requests'});
 const [tournaments,setTournaments]=useState<Tournament[]>([]);
 const [tournamentsLoaded,setTournamentsLoaded]=useState(false),[tournamentsLoading,setTournamentsLoading]=useState(false),[tournamentsError,setTournamentsError]=useState('');
 const [tournamentRefresh,setTournamentRefresh]=useState(0);
 const [registrations,setRegistrations]=useState<Registration[]>([]);
 const [registrationCount,setRegistrationCount]=useState(0),[profileCount,setProfileCount]=useState(0);
 const [bans,setBans]=useState<any[]>([]);
 const [banId,setBanId]=useState(''),[banReason,setBanReason]=useState(''),[banStart,setBanStart]=useState(iranDateInputValue()),[banEnd,setBanEnd]=useState(''),[banScope,setBanScope]=useState('all'),[banTournament,setBanTournament]=useState('');
 const {profile,setProfile,authenticated,setAuthenticated,role,setRole,roleLoading,setRoleLoading,sessionResolved,sessionStatus,recovering,setRecovering,authNotice,accountEmail:sessionEmail,userId}=useAuthProfile();
 const [invite,setInvite]=useState(''),[inviteSaving,setInviteSaving]=useState(false),[editing,setEditing]=useState('');
 const [notice,setNotice]=useState(''),[preview,setPreview]=useState(false),[avatarBusy,setAvatarBusy]=useState(false);
 useEffect(()=>{if(notice!=='اطلاعات پروفایل با موفقیت ذخیره شد.'&&notice!=='تصویر پروفایل با موفقیت به‌روزرسانی شد.')return;const timer=window.setTimeout(()=>setNotice(current=>current===notice?'':current),3000);return()=>window.clearTimeout(timer)},[notice]);
 const [form,setForm]=useState<Tournament>(blankTournament());
 const [regTournament,setRegTournament]=useState(''),[regName,setRegName]=useState(''),[regId,setRegId]=useState(''),[regRules,setRegRules]=useState(false),[regImage,setRegImage]=useState(''),[regImageFile,setRegImageFile]=useState<File|null>(null),[regParticipation,setRegParticipation]=useState<'individual'|'team'>('individual'),[regTeamName,setRegTeamName]=useState(''),[regTeammates,setRegTeammates]=useState<{name:string;platoId:string}[]>([]);
 const [accountName,setAccountName]=useState(profile.name),[accountId,setAccountId]=useState(profile.platoId),[accountEmail,setAccountEmail]=useState(''),[accountPassword,setAccountPassword]=useState(''),[authMode,setAuthMode]=useState<'login'|'register'>('login'),[authBusy,setAuthBusy]=useState(false);
 const [avatar,setAvatar]=useState(profile.avatar);
 useEffect(()=>{setAvatar(profile.avatar);if(profile.loggedIn){setAccountName(profile.name);setAccountId(profile.platoId)}},[profile.name,profile.platoId,profile.avatar,profile.loggedIn]);
 useEffect(()=>{if(sessionEmail)setAccountEmail(sessionEmail)},[sessionEmail]);
 const [authDebug,setAuthDebug]=useState('');
 const [resetRequest,setResetRequest]=useState(false),[showPassword,setShowPassword]=useState(false);
 const authTextLink:React.CSSProperties={background:'transparent',border:0,color:'#d9b65b',padding:'8px 0',fontSize:14,cursor:'pointer',textAlign:'right'};
 const [newPassword,setNewPassword]=useState(''),[confirmPassword,setConfirmPassword]=useState('');
  const [siteUsers,setSiteUsers]=useState<any[]>([]);
  const [siteUsersLoading,setSiteUsersLoading]=useState(false);
  const [siteUsersError,setSiteUsersError]=useState('');
  const [siteUserSearch,setSiteUserSearch]=useState('');
  const [siteUsersRefresh,setSiteUsersRefresh]=useState(0);
  const [deletingSiteUser,setDeletingSiteUser]=useState('');
  const [managerTournamentId,setManagerTournamentId]=useState('');
  const [managerUsers,setManagerUsers]=useState<any[]>([]);
  const [managerAssignments,setManagerAssignments]=useState<any[]>([]);
  const [managerPermissions,setManagerPermissions]=useState<Record<string,string[]>>({});
  const [managerBusy,setManagerBusy]=useState(false);
  const [managerError,setManagerError]=useState('');
  const [siteAnnouncement,setSiteAnnouncement]=useState<any>(null);
  const [announcementVideoUrl,setAnnouncementVideoUrl]=useState('');
  const [announcementModalOpen,setAnnouncementModalOpen]=useState(false);
  const [announcementTitle,setAnnouncementTitle]=useState('لیگ جدید PLATO LAND به‌زودی');
  const [announcementEnabled,setAnnouncementEnabled]=useState(true);
  const [announcementFile,setAnnouncementFile]=useState<File|null>(null);
  const [announcementBusy,setAnnouncementBusy]=useState(false);
  const [announcementError,setAnnouncementError]=useState('');
  async function saveTournamentManagers(){
  if(!canManage||!supabase||!managerTournamentId)return;
  setManagerBusy(true);setManagerError('');
  try{
   const assignments=managerAssignments.map((x:any)=>({user_id:x.user_id,permissions:managerPermissions[x.user_id]||[]}));
   if(assignments.length>2)throw new Error('برای هر مسابقه حداکثر دو مدیر می‌توان تعیین کرد.');
   const {error}=await supabase.rpc('save_tournament_manager_access',{p_tournament_id:managerTournamentId,p_assignments:assignments});
   if(error)throw error;
   setNotice('مدیران و دسترسی‌های اختصاصی این مسابقه به‌صورت یکپارچه ذخیره شدند.');
  }catch(err:any){setManagerError(err?.message||'ذخیره دسترسی مدیران ناموفق بود.')}
  finally{setManagerBusy(false)}
 }
 useEffect(()=>{
   if(tab!=='admin-users'||!authenticated||!supabase)return;
   let alive=true;
   setSiteUsersLoading(true);setSiteUsersError('');
   supabase.rpc('admin_list_site_users').then(({data,error}:any)=>{
    if(!alive)return;
    if(error){setSiteUsersError(error.message||'دریافت فهرست کاربران ناموفق بود.');setSiteUsers([])}
    else setSiteUsers(data||[]);
    setSiteUsersLoading(false);
   });
   return ()=>{alive=false};
  },[tab,authenticated,siteUsersRefresh]);
 useEffect(()=>{
  if(!supabase||!['home','admin'].includes(tab))return;
  let alive=true;
  supabase.from('site_settings').select('value').eq('key','group_invite').maybeSingle().then(({data,error}:any)=>{
   if(!alive)return;
   if(error){setNotice('بارگذاری لینک دعوت از پایگاه داده ناموفق بود: '+error.message);return;}
   setInvite(typeof data?.value?.url==='string'?data.value.url:'');
  });
  return ()=>{alive=false};
 },[tab]);
 useEffect(()=>{
  if(!profile.loggedIn||!supabase||!['home','admin'].includes(tab)){setSiteAnnouncement(null);setAnnouncementVideoUrl('');return}
  let alive=true;
  (async()=>{
   const {data,error}=await supabase.from('site_announcements').select('id,title,video_path,enabled,updated_at').eq('id','main').maybeSingle();
   if(error){if(alive)setAnnouncementError('بارگذاری اطلاعیه ناموفق بود: '+error.message);return}
   if(!data||!data.enabled){if(alive){setSiteAnnouncement(data||null);setAnnouncementVideoUrl('')}return}
   const {data:signed,error:signedError}=await supabase.storage.from('site-announcements').createSignedUrl(data.video_path,3600);
   if(!alive)return;
   if(signedError||!signed?.signedUrl){setAnnouncementError('دریافت ویدیوی اطلاعیه ناموفق بود.');return}
   setSiteAnnouncement(data);setAnnouncementVideoUrl(signed.signedUrl);setAnnouncementTitle(data.title);setAnnouncementEnabled(data.enabled);
  })();
  return ()=>{alive=false};
 },[profile.loggedIn,tab]);
 const tournamentUser=useRef<string|null|undefined>(undefined);
 const tournamentRefreshRef=useRef<()=>void>(()=>{});
 useEffect(()=>{
  if(!supabase||!sessionResolved)return;
  const identityChanged=tournamentUser.current!==userId;
  tournamentUser.current=userId;
  if(identityChanged){setTournaments([]);setTournamentsLoaded(false);setTournamentsError('');}
  let alive=true,sequence=0,firstLoad=true,lastAttempt=0;
  const refresh=async()=>{
   if(firstLoad&&sequence>0)return;
   if(!firstLoad&&Date.now()-lastAttempt<20_000)return;
   lastAttempt=Date.now();
   const request=++sequence;
   if(firstLoad){setTournamentsLoading(true);setTournamentsError('');}
   try{
    const result=await trackDataRead(()=>supabase!.from('tournaments').select('id,title,game_type,series_name,description,rules,status,registration_open,capacity,prize_details,registration_starts_at,registration_ends_at,starts_at,completed_at,platform_settings,created_at,updated_at').order('created_at',{ascending:false}));
    if(!alive||request!==sequence)return;
    if(result.error)throw result.error;
    setTournaments((result.data||[]).map(tournamentFromDb));
    setTournamentsLoaded(true);setTournamentsError('');
   }catch(error:any){
    if(!alive||request!==sequence)return;
    setTournamentsError('دریافت مسابقات از پایگاه داده ناموفق بود: '+(error?.message||'خطای نامشخص'));
    setTournamentsLoaded(true);
   }finally{
    if(alive&&request===sequence){setTournamentsLoading(false);firstLoad=false;}
   }
  };
  tournamentRefreshRef.current=()=>void refresh();
  void refresh();
  window.addEventListener('focus',refresh);
  return()=>{alive=false;window.removeEventListener('focus',refresh);tournamentRefreshRef.current=()=>{}};
 },[sessionResolved,userId,tournamentRefresh]);
 useEffect(()=>{if(['home','tournaments','admin','admin-users','register'].includes(tab))tournamentRefreshRef.current()},[tab]);
 const active=tournaments.filter(t=>t.published&&t.status==='در حال برگزاری'&&!isSeriesOne(t.series));
 const publishedTournaments=tournaments.filter(t=>t.published&&t.status!=='پیش‌نویس'&&!isSeriesOne(t.series));
 const filtered=publishedTournaments.filter(t=>t.game.toLowerCase().includes(search.toLowerCase())||t.title.toLowerCase().includes(search.toLowerCase()));
 const archiveYears=Array.from(new Set(publishedTournaments.filter(t=>t.status==='پایان‌یافته'||t.status==='لغو شده').map(t=>formatIranJalaliDateInput(t.date).slice(0,4)).filter(Boolean))).sort((a,b)=>b.localeCompare(a));
 const matchesSelectedGame=(t:Tournament)=>!selectedGame||(selectedGame==='__mixed__'?/ترکیبی|mixed/i.test(t.game):t.game===selectedGame);
 const activeForSelected=active.filter(t=>matchesSelectedGame(t)&&(t.game.toLowerCase().includes(search.toLowerCase())…19791 tokens truncated…roleLoading&&(canManage||role==='مدیر مسابقات')&&adminSection==='requests'&&<TournamentManagerDashboard owner={canManage}/>}
  {authenticated&&!roleLoading&&(canManage||role==='مدیر مسابقات')&&adminSection==='schedule'&&<TournamentManagerOperations section="schedule" owner={canManage}/>}
  {authenticated&&!roleLoading&&(canManage||role==='مدیر مسابقات')&&adminSection==='results'&&<TournamentManagerOperations section="results" owner={canManage}/>}
  {canManage&&adminSection==='tournaments'&&<div className="admin-layout">{canManage?<form className="panel form-panel" onSubmit={saveTournament}><div className="admin-toolbar"><div><h2>{editing?'ویرایش مسابقه':'ساخت مسابقهٔ جدید'}</h2><p>مسابقات از پایگاه دادهٔ مشترک بارگذاری و در همان‌جا ذخیره می‌شوند.</p></div><Plus size={22}/></div><label>نام بازی<input required value={form.game} onChange={e=>setForm({...form,game:e.target.value})} placeholder="مثلاً تخته‌نرد، فوتبال، منچ"/></label><label>عنوان مسابقه<input required value={form.title} onChange={e=>setForm({...form,title:e.target.value})}/></label><label>سری / دوره<input value={form.series} onChange={e=>setForm({...form,series:e.target.value})} placeholder="مثلاً سری اول"/></label><label>توضیحات<input value={form.description} onChange={e=>setForm({...form,description:e.target.value})}/></label>
  <section className="builder-section"><h3>نحوه شرکت در مسابقه</h3><p>برای هر مسابقه جداگانه انتخاب کن.</p><label>نوع شرکت<select value={form.participation} onChange={e=>setForm({...form,participation:e.target.value,capacityUnit:e.target.value==='team'?'teams':'players'})}><option value="individual">انفرادی</option><option value="team">تیمی</option><option value="both">انفرادی یا تیمی (انتخاب بازیکن)</option></select></label>{form.participation!=='individual'&&<><div className="form-grid"><label>تعداد اعضای هر تیم<input type="number" min="2" max="50" value={form.teamSize} onChange={e=>setForm({...form,teamSize:e.target.value})}/></label><label>روش تشکیل تیم<select value={form.teamEntry} onChange={e=>setForm({...form,teamEntry:e.target.value})}><option value="preformed">ثبت‌نام تیم آماده با سرگروه</option><option value="solo_assignment" disabled>ثبت‌نام انفرادی و تیم‌بندی توسط مدیر (به‌زودی)</option></select></label></div></>}</section>
  <label>قوانین کامل مسابقه<textarea required rows={5} value={form.rules} onChange={e=>setForm({...form,rules:e.target.value})}/></label><section className="builder-section"><h3>مدرک پروفایل Plato هنگام ثبت‌نام</h3><p>اگر این گزینه فعال باشد، بازیکن باید تصویر کامل پروفایل Plato را بارگذاری کند؛ در غیر این صورت فیلد تصویر در فرم ثبت‌نام نمایش داده نمی‌شود.</p><label className="check-row"><input type="checkbox" checked={form.requireProfileScreenshot} onChange={e=>setForm({...form,requireProfileScreenshot:e.target.checked})}/><span>بارگذاری تصویر پروفایل Plato برای این مسابقه الزامی باشد</span></label></section>
  <section className="builder-section"><h3>ساختار مراحل مسابقه</h3><label>فرمت مسابقات<select value={form.progression} onChange={e=>setForm({...form,progression:e.target.value,publicSeeding:e.target.value==='knockout_only'?false:form.publicSeeding})}><option value="groups_knockout">مرحله گروهی و سپس حذفی</option><option value="groups_only">فقط گروهی</option><option value="knockout_only">فقط حذفی</option></select></label>{form.progression!=='knockout_only'&&<label>تعداد صعودکنندگان از هر گروه<input type="number" min="1" max="32" value={form.qualifiersPerGroup} onChange={e=>setForm({...form,qualifiersPerGroup:e.target.value})}/></label>}</section>
  <section className={`builder-section ${form.progression==='knockout_only'?'builder-section-disabled':''}`}><h3>سیدبندی و قرعه‌کشی</h3>{form.progression==='knockout_only'&&<p className="seeding-disabled-note">در مسابقهٔ حذفی، سیدبندی انجام نمی‌شود؛ تعیین حریف‌ها فقط از طریق قرعه‌کشی خواهد بود.</p>}<fieldset className="seeding-controls" disabled={form.progression==='knockout_only'}><label>معیار اصلی سیدبندی<select value={form.seedingMetric} onChange={e=>setForm({...form,seedingMetric:e.target.value})}><option value="wins">تعداد برد</option><option value="win_rate">درصد برد</option><option value="level">سطح بازیکن</option><option value="rating">امتیاز یا ریتینگ</option><option value="points">امتیاز مسابقات</option><option value="manual">رتبه‌بندی دستی توسط مدیر</option></select></label><label>ترتیب رتبه‌بندی<select value={form.seedingOrder} onChange={e=>setForm({...form,seedingOrder:e.target.value})}><option value="desc">از بیشترین به کمترین</option><option value="asc">از کمترین به بیشترین</option></select></label><label>معیارهای بعدی برای تساوی (هر مورد در یک خط)<textarea rows={3} value={form.tieBreakers} onChange={e=>setForm({...form,tieBreakers:e.target.value})} placeholder="مثلاً تعداد برد، سطح بازیکن، نتیجه رودررو"/></label></fieldset></section>
  <section className="builder-section"><h3>نمایش عمومی اطلاعات مسابقه</h3><p>مشخص کن بازیکنان کدام خروجی‌ها را ببینند.</p><label className="check-row"><input type="checkbox" checked={form.progression!=='knockout_only'&&form.publicSeeding} disabled={form.progression==='knockout_only'} onChange={e=>setForm({...form,publicSeeding:e.target.checked})}/><span>نمایش سیدبندی و سبدها</span></label><label className="check-row"><input type="checkbox" checked={form.publicDraw} onChange={e=>setForm({...form,publicDraw:e.target.checked})}/><span>نمایش قرعه‌کشی و گروه‌بندی</span></label><label className="check-row"><input type="checkbox" checked={form.publicTables} onChange={e=>setForm({...form,publicTables:e.target.checked})}/><span>نمایش جدول و نتایج گروهی</span></label><label className="check-row"><input type="checkbox" checked={form.publicBracket} onChange={e=>setForm({...form,publicBracket:e.target.checked})}/><span>نمایش نمودار مرحله حذفی</span></label></section>
  <div className="form-grid"><label>ظرفیت (خالی = نامحدود)<input type="number" min="1" value={form.capacity} onChange={e=>setForm({...form,capacity:e.target.value})}/></label><label>واحد ظرفیت<select value={form.capacityUnit} onChange={e=>setForm({...form,capacityUnit:e.target.value})}><option value="players">بازیکن</option><option value="teams">تیم</option></select></label></div><label className="check-row"><input type="checkbox" checked={form.reserveEnabled} onChange={e=>setForm({...form,reserveEnabled:e.target.checked})}/><span>فعال‌سازی صف ذخیره برای همین مسابقه</span></label>{form.reserveEnabled&&<label>بستن ثبت‌نام ذخیره چند روز پیش از شروع؟<input type="number" min="0" max="30" value={form.reserveCloseDaysBefore} onChange={e=>setForm({...form,reserveCloseDaysBefore:e.target.value})}/><small>۰ یعنی تا زمان شروع مسابقه؛ ۱ یعنی یک روز قبل. این تنظیم فقط برای همین مسابقه است.</small></label>}<label>جوایز<input value={form.prize} onChange={e=>setForm({...form,prize:e.target.value})}/></label><label>تاریخ شروع مسابقه (شمسی)<JalaliDateInput value={form.date} onChange={date=>setForm({...form,date})}/></label><label>ساعت شروع مسابقه (ایران)<input type="time" dir="ltr" value={form.startTime} onChange={e=>setForm({...form,startTime:e.target.value})}/></label>
<label>شروع ثبت‌نام (تاریخ شمسی)<input type="text" dir="ltr" inputMode="numeric" placeholder="۱۴۰۵/۰۸/۱۰" value={form.registrationStartDateInput} onChange={e=>setForm({...form,registrationStartDateInput:e.target.value})}/></label><label>ساعت شروع ثبت‌نام (ایران)<input type="time" dir="ltr" value={form.registrationStartTimeInput} onChange={e=>setForm({...form,registrationStartTimeInput:e.target.value})}/></label>
<label>پایان ثبت‌نام (تاریخ شمسی)<input type="text" dir="ltr" inputMode="numeric" placeholder="۱۴۰۵/۰۸/۱۵" value={form.registrationEndDateInput} onChange={e=>setForm({...form,registrationEndDateInput:e.target.value})}/></label><label>ساعت پایان ثبت‌نام (ایران)<input type="time" dir="ltr" value={form.registrationEndTimeInput} onChange={e=>setForm({...form,registrationEndTimeInput:e.target.value})}/></label><label>وضعیت<select value={form.status} onChange={e=>setForm({...form,status:e.target.value as Status})}><option>پیش‌نویس</option><option>در حال ثبت‌نام</option><option>در حال برگزاری</option><option>بسته</option><option>پایان‌یافته</option><option>لغو شده</option></select></label><label className="check-row"><input type="checkbox" checked={form.published} onChange={e=>setForm({...form,published:e.target.checked})}/><span>انتشار برای بازیکنان</span></label><button className="gold-button full-button" type="submit"><Save size={16}/>{editing?'ذخیرهٔ ویرایش':'ایجاد مسابقه'}</button>{editing&&<button type="button" className="outline-button" onClick={()=>{setEditing('');setForm(blankTournament())}}>لغو ویرایش</button>}</form>:<div className="panel form-panel"><div className="auth-lock"><Lock size={30}/></div><h2>دسترسی مالک لازم است</h2><p>مدیر مسابقات اجازهٔ ایجاد یا ویرایش یا حذف مسابقه و تغییر تنظیمات حیاتی را ندارد. این بخش فقط برای مالک کل نمایش داده می‌شود.</p></div>}
  <section className="panel admin-panel"><div className="admin-toolbar"><div><h2>مسابقات تعریف‌شده</h2><p>{tournaments.length} مسابقه · {active.length} منتشرشده</p></div></div>{tournaments.length?tournaments.map(t=><div className="admin-tournament" key={t.id}><div><strong>{t.title}</strong><span>{t.game} · {t.series} · {t.status}</span><small>{t.published?'منتشرشده':'پیش‌نویس'}</small></div><div className="admin-actions"><button disabled={!canManage} onClick={()=>editTournament(t)}><Pencil size={14}/> ویرایش</button><button disabled={!canManage} className="danger-action" onClick={()=>deleteTournament(t.id)}><Trash2 size={14}/> حذف</button><button disabled={!canManage} onClick={()=>togglePublish(t.id)}>{t.published?'لغو انتشار':'انتشار'}</button></div></div>):<div className="empty-state"><Trophy/><strong>فهرست مسابقات خالی است</strong></div>}
  <CompetitionVisuals tournaments={tournaments} registrations={registrations}/>
  {canManage&&<div className="settings-section ban-management"><h2>فهرست محرومیت بازیکنان</h2><p className="form-footnote">محرومیت‌ها در پایگاه داده ذخیره می‌شوند و هنگام ثبت‌نام، Plato ID تمام اعضای تیم نیز بررسی می‌شود؛ فقط مالک سایت به این فهرست دسترسی دارد.</p><form className="form-panel" onSubmit={async e=>{e.preventDefault();const id=banId.trim();const reason=banReason.trim();if(!id||!reason){setNotice('Plato ID و دلیل محرومیت الزامی است.');return}if(!isValidPlatoId(id)){setNotice('Plato ID باید فقط با حروف انگلیسی، عدد، خط تیره یا زیرخط وارد شود.');return}if(banEnd&&banEnd<banStart){setNotice('تاریخ پایان نمی‌تواند قبل از تاریخ شروع باشد.');return}if(banScope==='selected'&&!banTournament){setNotice('برای محرومیت محدود، مسابقه را انتخاب کن.');return}try{const {data:{user},error:userError}=await supabase!.auth.getUser();if(userError)throw userError;if(!user)throw new Error('نشست مالک معتبر نیست.');const {data,error}=await supabase!.from('player_bans').insert({plato_id:id,reason,starts_at:iranDateBoundary(banStart,'00:00:00'),ends_at:banEnd?iranDateBoundary(banEnd,'23:59:59'):null,active:true,tournament_id:banScope==='all'?null:banTournament,created_by:user.id}).select('id,plato_id,reason,starts_at,ends_at,active,tournament_id').single();if(error)throw error;setBans(old=>[{id:data.id,platoId:data.plato_id,reason:data.reason,startDate:iranDateInputValue(data.starts_at),endDate:data.ends_at?iranDateInputValue(data.ends_at):'',scope:data.tournament_id?'selected':'all',tournamentIds:data.tournament_id?[data.tournament_id]:[]},...old]);setBanId('');setBanReason('');setBanEnd('');setNotice('محرومیت در پایگاه داده ذخیره شد و برای تمام اعضای تیم نیز بررسی می‌شود.');}catch(err:any){setNotice('ذخیره محرومیت ناموفق بود: '+(err?.message||'خطای ناشناخته'));}}}><label>Plato ID بازیکن<input value={banId} onChange={e=>setBanId(e.target.value)} placeholder="مثلاً Player123" required/></label><label>دلیل محرومیت<input value={banReason} onChange={e=>setBanReason(e.target.value)} placeholder="مثلاً انصراف پس از شروع مسابقات" required/></label><div className="form-grid"><label>شروع محرومیت<JalaliDateInput value={banStart} onChange={setBanStart} required/></label><label>پایان محرومیت (اختیاری)<JalaliDateInput value={banEnd} onChange={setBanEnd}/></label></div><label>محدوده محرومیت<select value={banScope} onChange={e=>setBanScope(e.target.value)}><option value="all">تمام مسابقات</option><option value="selected">فقط مسابقهٔ انتخاب‌شده در فرم ثبت‌نام</option></select></label>{banScope==='selected'&&<label>مسابقهٔ مشمول محرومیت<select value={banTournament} onChange={e=>setBanTournament(e.target.value)} required><option value="">انتخاب مسابقه</option>{tournaments.map(t=><option key={t.id} value={t.id}>{t.title}</option>)}</select></label>}<button className="gold-button full-button" type="submit">افزودن به فهرست محرومیت</button></form>{bans.length===0?<p className="empty-state">هنوز محرومیتی ثبت نشده است.</p>:bans.map(b=><div className="registration-row" key={b.id}><div className="player-data"><strong>{b.platoId}</strong><span>{b.reason}</span><small>{b.startDate?formatIranDate(b.startDate):'—'} تا {b.endDate?formatIranDate(b.endDate):'بدون تاریخ پایان'} · {b.scope==='all'?'تمام مسابقات':'محدودهٔ انتخابی'}</small></div><button className="outline-button" type="button" onClick={async()=>{try{const {error}=await supabase!.from('player_bans').delete().eq('id',b.id);if(error)throw error;setBans(old=>old.filter(x=>x.id!==b.id));setNotice('محرومیت از پایگاه داده حذف شد.');}catch(err:any){setNotice('حذف محرومیت ناموفق بود: '+(err?.message||'خطای ناشناخته'));}}}>لغو محرومیت</button></div>)}</div>}
  {canManage&&<div className="settings-section"><h2><Settings size={18}/> تنظیمات سایت</h2><label>لینک دعوت گروه PLATO LAND<input value={invite} onChange={e=>setInvite(e.target.value)} placeholder="لینک دعوت معتبر Plato را وارد کن"/></label><p className="form-footnote">لینک دعوت در پایگاه داده مشترک ذخیره می‌شود و در همهٔ دستگاه‌ها نمایش داده خواهد شد.</p><button type="button" className="gold-button" onClick={()=>void saveGroupInvite()} disabled={inviteSaving}>{inviteSaving?'در حال ذخیره…':'ذخیره لینک دعوت'}</button></div>}</section></div>}
  {canManage&&<div className="info-note"><HelpCircle size={17}/> ورود و نقش کاربر از Supabase خوانده می‌شود. درخواست‌ها و مدارک ثبت‌نام در پایگاه داده مشترک ذخیره می‌شوند.</div>}<button className="outline-button" onClick={()=>{setAuthenticated(false);setPreview(false);setEditing('');go('home');setNotice('از پنل مدیریت خارج شدی.')}}><LogOut size={16}/> خروج از مدیریت</button></>}</div>}
  </main>{detailsTournament&&<TournamentDetails t={detailsTournament} onClose={()=>setDetailsTournament(null)} onRegister={()=>{setRegTournament(detailsTournament.id);setDetailsTournament(null);go("register");}}/>}{shownTab==='profile'?<PublicSiteFooter/>:<footer className="site-footer"><div className="footer-main"><Brand onClick={()=>go('home')}/><p>جایی برای بازی، رقابت و ساختن داستان‌های قهرمانی.</p><div className="footer-links">{nav.map(n=><button key={n[0]} onClick={()=>go(n[0])}>{n[1]}</button>)}<button onClick={()=>go('about')}>درباره ما</button></div></div><div className="footer-bottom"><span>© 2026 PLATO LAND. تمامی حقوق محفوظ است.</span></div></footer>}{notice&&<div className="toast" role="status">{notice}<button onClick={()=>setNotice('')}><X size={15}/></button></div>}
 </div>
}
function PageHeading({title,desc,kicker}:{title:string;desc:string;kicker?:string}){return <div className="page-heading">{kicker&&<span className="section-kicker">{kicker}</span>}<h1>{title}</h1><p>{desc}</p></div>}
function TournamentDetails({t,onClose,onRegister}:{t:Tournament;onClose:()=>void;onRegister:()=>void}){
 const [section,setSection]=useState<'overview'|'rules'|'schedule'|'participants'>('overview');
 return <div className="tournament-details-backdrop" role="presentation" onClick={onClose}><section className="tournament-details-modal" role="dialog" aria-modal="true" aria-label={'جزئیات مسابقه '+t.title} onClick={e=>e.stopPropagation()}>
  <div className="tournament-details-head"><div><span className="section-kicker">{t.game} · {t.status}</span><h2>{t.title}</h2>{t.series&&<small>{t.series}</small>}</div><button type="button" className="icon-button" onClick={onClose} aria-label="بستن"><X size={22}/></button></div>
  <div className="tournament-details-facts"><div><span>ظرفیت</span><strong>{t.capacity||'اعلام نشده'} {t.capacityUnit==='teams'?'تیم':'بازیکن'}</strong></div><div><span>جایزه</span><strong>{t.prize||'اعلام نشده'}</strong></div><div><span>تاریخ شروع</span><strong>{t.startsAt?formatIranDateTime(t.startsAt):t.date?formatIranDate(t.date):'اعلام نشده'}</strong></div></div>
  <div className="tournament-details-tabs" role="tablist"><button type="button" role="tab" aria-selected={section==='overview'} className={section==='overview'?'active':''} onClick={()=>setSection('overview')}>معرفی مسابقه</button><button type="button" role="tab" aria-selected={section==='rules'} className={section==='rules'?'active':''} onClick={()=>setSection('rules')}>قوانین</button><button type="button" role="tab" aria-selected={section==='schedule'} className={section==='schedule'?'active':''} onClick={()=>setSection('schedule')}>زمان‌بندی</button><button type="button" role="tab" aria-selected={section==='participants'} className={section==='participants'?'active':''} onClick={()=>setSection('participants')}>شرکت‌کنندگان</button></div>
  <div className="tournament-details-content">{section==='overview'?<><h3>درباره مسابقه</h3><p>{t.description||'توضیحات تکمیلی این مسابقه هنوز اعلام نشده است.'}</p><p>نوع رقابت: {t.participation==='team'?'تیمی':'انفرادی'}</p></>:section==='rules'?<><h3>قوانین مسابقه</h3><p className="tournament-detail-rules">{t.rules||'قوانین این مسابقه هنوز ثبت نشده است.'}</p></>:section==='schedule'?<><h3>زمان‌بندی مسابقه</h3>{t.registrationStartsAt&&<p>شروع ثبت‌نام: {formatIranDateTime(t.registrationStartsAt)}</p>}{t.registrationEndsAt&&<p>پایان ثبت‌نام: {formatIranDateTime(t.registrationEndsAt)}</p>}{t.startsAt?<p>شروع مسابقه: {formatIranDateTime(t.startsAt)}</p>:t.date?<p>تاریخ مسابقه: {formatIranDate(t.date)}</p>:null}{!t.registrationStartsAt&&!t.registrationEndsAt&&!t.startsAt&&!t.date&&<p>برنامه زمان‌بندی هنوز اعلام نشده است.</p>}</>:section==='participants'?<PublicParticipants tournamentId={t.id} capacityUnit={t.capacityUnit}/>:<PublicResults tournamentId={t.id}/>}</div>
  <div className="tournament-details-actions"><button type="button" className="outline-button" onClick={onClose}>بستن</button><button type="button" className="gold-button" disabled={t.status!=='در حال ثبت‌نام'} onClick={onRegister}>{t.status==='در حال ثبت‌نام'?'ثبت‌نام در مسابقه':'ثبت‌نام در حال حاضر بسته است'}</button></div>
 </section></div>;
}
function TournamentCard({t,register,details}:{t:Tournament;register:()=>void;details:()=>void}){
 const [registeredCount,setRegisteredCount]=useState<number|null>(null);
 useEffect(()=>{setRegisteredCount(null);if(!supabase)return;let alive=true;const loadCount=async()=>{const {data,error}=await supabase!.from('registrations').select('slot_count').eq('tournament_id',t.id).in('status',['approved','registered']).eq('is_reserve',false);if(!alive)return;if(!error)setRegisteredCount((data||[]).reduce((sum:any,row:any)=>sum+Math.max(1,Number(row.slot_count)||1),0));};void loadCount();const channel=supabase.channel('tournament-count-'+t.id).on('postgres_changes',{event:'*',schema:'public',table:'registrations',filter:'tournament_id=eq.'+t.id},()=>void loadCount()).subscribe();return()=>{alive=false;void supabase?.removeChannel(channel);};},[t.id]);
 return <article className="tournament-card"><div className="tournament-art"><div className="tournament-art-circle"><Crown size={62}/></div><span className="live-badge">{t.status}</span><span className="tournament-edition">{t.series}</span></div><div className="tournament-content"><div className="tournament-meta"><span><Gamepad2 size={15}/>{t.game}</span><span><Calendar size={15}/>{t.date?formatIranDate(t.date):t.series||'تاریخ اعلام نشده'}</span></div><h3>{t.title}</h3><p>{t.description||'جزئیات این مسابقه توسط مدیر اعلام می‌شود.'}</p><div className="rules-inline"><strong>قوانین مسابقه</strong><p>{t.rules}</p></div><div className="tournament-facts"><div><span>ثبت‌نام‌شده / ظرفیت</span><strong>{registeredCount===null?(t.capacity||'اعلام نشده'):(t.capacity?registeredCount.toLocaleString('fa-IR')+' / '+t.capacity:registeredCount.toLocaleString('fa-IR'))}</strong></div><div><span>جایزه</span><strong>{t.prize||'اعلام نشده'}</strong></div></div><div className="tournament-actions"><button type="button" className="outline-button" onClick={details}>جزئیات مسابقه</button><button className="gold-button" disabled={t.status!=='در حال ثبت‌نام'} onClick={register}>{t.status==='در حال ثبت‌نام'?'ثبت‌نام در این مسابقه':'ثبت‌نام غیرفعال'} <ChevronLeft size={17}/></button></div></div></article>}
export default App;
