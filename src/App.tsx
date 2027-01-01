import { persianDisplayText } from './persianDisplayText';
import {useResumeChoice,isChoice} from './navigationResume';
import RewardsH19 from './RewardsH19';
import RewardsPrizeCenter from './RewardsPrizeCenter';
import PublicSiteHeader,{PublicSiteFooter} from './PublicSiteHeader';
import './styles.css';
import { formatIranDate, formatIranDateTime, jalaliDateToIso, formatIranJalaliDateInput, formatIranClockInput, iranJalaliDateTimeToIso } from './iranDate';
import './admin-dashboard.css';
import AdminR26Dashboard,{AdminR26SectionLinks,AdminDisclosure} from './AdminR26Dashboard';
import {adminRole,canOpenAdminSection,ownerSections,adminSectionLabel} from './adminCardRoutes';
import CompetitionVisuals from './CompetitionVisuals';
import TournamentManagerDashboard from './TournamentManagerDashboard';
import TournamentManagerOperations from './TournamentManagerOperations';
import TournamentKnockoutManager from './TournamentKnockoutManager';
import NewsCenter from './NewsCenter';
import SitePages from './SitePages';
import RecentChampions from './RecentChampions';
import GameCatalog from './GameCatalog';
import PublicParticipants from './PublicParticipants';
import PublicResults from './PublicResults';
import PublicTournamentKnockout from './PublicTournamentKnockout';
import PublicTournamentExperience, { readTournamentExperience } from './PublicTournamentExperience';
import { publicTournamentStatus } from './publicTournamentStatus';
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
import {syncClubPhoto} from './syncClubPhoto';
import {AVATAR_ACCEPT,avatarHttpError,compressAvatar,validateAvatarInput} from './profileAvatarCompression.js';
import {IR_AVATAR_UPLOAD_READY,avatarUploadUrl,readAvatarMedia} from './profileAvatarMedia.js';
import React, { useEffect, useMemo, useRef, useState } from 'react';
import {useAuthProfile} from './AuthProfileContext';
import ScannerAccountEntry from './ScannerAccountEntry';
import {canSubmitTournamentRegistration,isAuthenticatedSession,syncPrimaryRegistrationIdentity} from './authProfileState.js';
import {navigateInternal} from './clientNavigation';
import {trackDataRead} from './publicReadCache';
import {startBoundedRead,needsTournamentCatalog,isFreshRead} from './readPerformance';
import { consumeSignupConfirmationCallback, isSignupConfirmationCallback, isPositiveAuthNotice, passwordRecoveryLinkNotice, passwordResetRedirectTo, resendSignupEmailOptions, signupEmailRedirectTo } from './authEmailRedirect';
import {isValidSignupOtp,normalizeSignupOtp,isSignupEmailCooldown,isEmailUnconfirmed,isSignupEmailAddress} from './authEmailOtp.js';
import { Download, ExternalLink, Lock, HelpCircle, Crown, Trophy, Gamepad2, Users, Calendar, CalendarClock, ChevronLeft, Menu, X, ShieldCheck, Search, User, Medal, CheckCircle2, Clock, Sparkles, ClipboardList, Plus, Pencil, Trash2, Eye, LogIn, LogOut, Settings, Save, Camera, Image, Link, PlayCircle, Play, RefreshCw, LayoutDashboard, Newspaper, FileText, ClipboardCheck, FileSpreadsheet, Wrench, Activity, HeartPulse, BookOpen, Send, Video, CheckSquare } from 'lucide-react';
const TelegramCenter=React.lazy(()=>import('./TelegramCenter'));
const Series2SlidesManager=React.lazy(()=>import('./Series2SlidesManager'));
const ImageIcon=Image, LinkIcon=Link;

type Status = 'در حال ثبت‌نام' | 'در حال برگزاری' | 'پایان‌یافته' | 'لغو شده' | 'پیش‌نویس' | 'بسته';
type Tournament = { platformSettings?:Record<string,unknown>; id:string; game:string; title:string; series:string; description:string; rules:string; requireProfileScreenshot:boolean; capacity:string; capacityUnit:string; reserveEnabled:boolean; reserveCloseDaysBefore:string; prize:string; status:Status; registrationEnabled:boolean; published:boolean; date:string; completedAt:string; registrationStartsAt:string; registrationEndsAt:string; registrationStartDateInput:string; registrationStartTimeInput:string; registrationEndDateInput:string; registrationEndTimeInput:string; startsAt:string; startTime:string; participation:string; teamSize:string; teamEntry:string; progression:string; seedingMetric:string; seedingOrder:string; tieBreakers:string; qualifiersPerGroup:string; publicSeeding:boolean; publicDraw:boolean; publicTables:boolean; publicBracket:boolean };
type Registration = { id:string; name:string; platoId:string; tournamentId:string; screenshotName:string; status:'در انتظار بررسی'|'تأیید شده'|'رد شده'; participation?:'individual'|'team'; teamName?:string; teammates?:{name:string;platoId:string}[] };
type Profile = { name:string; platoId:string; avatar:string; loggedIn:boolean };
type AvatarFeedback = { phase:'compressing'|'uploading'|'saving'|'verifying'|'success'|'error'; message:string; name:string; preview:string; account:string };
const blankTournament = ():Tournament => ({id:'',game:'تخته‌نرد',title:'',series:'',description:'',rules:'',requireProfileScreenshot:true,capacity:'',capacityUnit:'players',reserveEnabled:false,reserveCloseDaysBefore:'1',prize:'',status:'پیش‌نویس',registrationEnabled:false,published:false,date:'',completedAt:'',registrationStartsAt:'',registrationEndsAt:'',registrationStartDateInput:'',registrationStartTimeInput:'',registrationEndDateInput:'',registrationEndTimeInput:'',startsAt:'',startTime:'',participation:'individual',teamSize:'2',teamEntry:'preformed',progression:'groups_knockout',seedingMetric:'wins',seedingOrder:'desc',tieBreakers:'',qualifiersPerGroup:'2',publicSeeding:true,publicDraw:true,publicTables:true,publicBracket:true});
const blankProfile:Profile={name:'',platoId:'',avatar:'',loggedIn:false};
function tournamentFromDb(row:any):Tournament{const p=row.platform_settings&&typeof row.platform_settings==='object'?row.platform_settings:{};const prize=row.prize_details;const screenshotSetting=p.require_profile_screenshot??p.requireProfileScreenshot??row.require_profile_screenshot??row.requireProfileScreenshot;return {platformSettings:p,id:String(row.id),game:(p.game||row.game_type)==='قوتبال'?'فوتبال':(p.game||row.game_type||'تخته‌نرد'),title:row.title||'',series:row.series_name||p.series||'',description:row.description||p.description||'',rules:row.rules||p.rules||'',requireProfileScreenshot:screenshotSetting===undefined?true:screenshotSetting===true||screenshotSetting==='true',capacity:row.capacity==null?(p.capacity||''):String(row.capacity),capacityUnit:p.capacity_unit||(p.participation==='team'?'teams':'players'),reserveEnabled:p.reserve_enabled===true,reserveCloseDaysBefore:String(p.reserve_close_days_before??1),prize:typeof prize==='string'?prize:(prize?.text||prize?.display||p.prize||''),status:row.status==='draft'?(['بسته','در حال برگزاری','پایان‌یافته','لغو شده'].includes(p.lifecycle_status)?p.lifecycle_status:'پیش‌نویس'):row.status==='ongoing'?'در حال برگزاری':row.status==='completed'?'پایان‌یافته':row.status==='cancelled'?'لغو شده':'بسته',registrationEnabled:row.status==='draft'?p.registration_permission===true:row.registration_open===true,published:row.status!=='draft',date:p.date||(row.starts_at?iranDateInputValue(row.starts_at):''),completedAt:row.completed_at||'',registrationStartsAt:row.registration_starts_at||'',registrationEndsAt:row.registration_ends_at||'',registrationStartDateInput:row.registration_starts_at?formatIranJalaliDateInput(row.registration_starts_at):'',registrationStartTimeInput:row.registration_starts_at?formatIranClockInput(row.registration_starts_at):'',registrationEndDateInput:row.registration_ends_at?formatIranJalaliDateInput(row.registration_ends_at):'',registrationEndTimeInput:row.registration_ends_at?formatIranClockInput(row.registration_ends_at):'',startsAt:row.starts_at||'',startTime:row.starts_at?formatIranClockInput(row.starts_at):'',participation:p.participation||'individual',teamSize:p.teamSize||'2',teamEntry:p.teamEntry||'preformed',progression:p.progression||'groups_knockout',seedingMetric:p.seedingMetric||'wins',seedingOrder:p.seedingOrder||'desc',tieBreakers:p.tieBreakers||'',qualifiersPerGroup:p.qualifiersPerGroup||'2',publicSeeding:p.publicSeeding!==false,publicDraw:p.publicDraw!==false,publicTables:p.publicTables!==false,publicBracket:p.publicBracket!==false};}
function iranDateInputValue(value:string|Date=new Date()){const d=value instanceof Date?value:new Date(value);if(Number.isNaN(d.getTime()))return '';const parts=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Tehran',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(d);const part=(k:string)=>parts.find(x=>x.type===k)?.value||'';return `${part('year')}-${part('month')}-${part('day')}`;}
function iranDateBoundary(date:string,time:'00:00:00'|'12:00:00'|'23:59:59'){return date?new Date(`${date}T${time}+03:30`).toISOString():null;}
function tournamentToDb(t:Tournament,id:string,createdBy:string){const capacity=Number.parseInt(t.capacity,10);const dbStatus=!t.published?'draft':t.status==='در حال برگزاری'?'ongoing':t.status==='پایان‌یافته'?'completed':t.status==='لغو شده'?'cancelled':'published';return {id,title:t.title.trim(),game_type:t.game||'تخته‌نرد',series_name:t.series||null,description:t.description||null,rules:t.rules||null,status:dbStatus,registration_open:t.registrationEnabled&&dbStatus==='published',capacity:Number.isFinite(capacity)&&capacity>0?capacity:null,prize_details:{text:t.prize||''},starts_at:t.date&&t.startTime?iranJalaliDateTimeToIso(formatIranJalaliDateInput(t.date),t.startTime):null,completed_at:dbStatus==='completed'?(t.completedAt||new Date().toISOString()):null,registration_starts_at:t.registrationStartDateInput&&t.registrationStartTimeInput?iranJalaliDateTimeToIso(t.registrationStartDateInput,t.registrationStartTimeInput):null,registration_ends_at:t.registrationEndDateInput&&t.registrationEndTimeInput?iranJalaliDateTimeToIso(t.registrationEndDateInput,t.registrationEndTimeInput):null,created_by:createdBy,updated_at:new Date().toISOString(),platform_settings:{...t.platformSettings,lifecycle_status:t.status,registration_permission:t.registrationEnabled,date:t.date||'',participation:t.participation,capacity_unit:t.capacityUnit,reserve_enabled:t.reserveEnabled,reserve_close_days_before:Number.parseInt(t.reserveCloseDaysBefore,10)||0,teamSize:t.teamSize,teamEntry:t.teamEntry,progression:t.progression,seedingMetric:t.seedingMetric,seedingOrder:t.seedingOrder,tieBreakers:t.tieBreakers,qualifiersPerGroup:t.qualifiersPerGroup,publicSeeding:t.progression==='knockout_only'?false:t.publicSeeding,publicDraw:t.publicDraw,publicTables:t.publicTables,publicBracket:t.publicBracket,require_profile_screenshot:t.requireProfileScreenshot}};}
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
 if(value.startsWith('plato-land/accounts/'+userId+'/avatars/')){const blob=await readAvatarMedia(window.location.origin,true,value,userId,accessToken||'');return blob?URL.createObjectURL(blob):''}
 const path=avatarStoragePath(value);
 if(!path||!path.startsWith(userId+'/'))return '';
 const {data,error}=await supabase.storage.from('avatars').createSignedUrl(path,3600);
 return error||!data?.signedUrl?'':data.signedUrl;
}
function Brand({onClick}:{onClick:()=>void}) { return <button className="brand" onClick={onClick} aria-label="صفحه اصلی"><span className="brand-mark"><Crown size={27}/></span><span className="brand-copy"><strong>PLATO <em>LAND</em></strong><small>بازی، رقابت، قهرمانی</small></span></button> }

function jalaliParts(iso:string){if(!iso)return null;const d=new Date(iso+"T12:00:00Z");if(Number.isNaN(d.getTime()))return null;const p=new Intl.DateTimeFormat('en-US-u-ca-persian',{timeZone:'UTC',year:'numeric',month:'numeric',day:'numeric'}).formatToParts(d);const v=(k:string)=>Number(p.find(x=>x.type===k)?.value);return {year:v('year'),month:v('month'),day:v('day')};}
function jalaliToIso(value:string){return jalaliDateToIso(value);}
function registrationAvailable(t:Tournament){const now=Date.now();return t.published&&t.registrationEnabled&&t.status==='بسته'&&(!t.registrationStartsAt||Date.parse(t.registrationStartsAt)<=now)&&(!t.registrationEndsAt||Date.parse(t.registrationEndsAt)>now);}

function isSeriesOne(value:string){const normalized=value.trim().toLowerCase().replace(/[يى]/g,'ی').replace(/‌/g,' ').replace(/\s+/g,' ');return normalized==='سری اول'||normalized==='series 1'||normalized==='series one';}
function JalaliDateInput({value,onChange,required=false}:{value:string;onChange:(value:string)=>void;required?:boolean}){const parts=jalaliParts(value);const shown=parts?String(parts.year).padStart(4,'0')+'/'+String(parts.month).padStart(2,'0')+'/'+String(parts.day).padStart(2,'0'):'';const [draft,setDraft]=useState(shown);useEffect(()=>setDraft(shown),[shown]);return <input type="text" inputMode="text" dir="ltr" className="jalali-date-input" aria-label="تاریخ شمسی" placeholder="۱۴۰۵/۰۸/۱۴" value={draft} required={required} onChange={e=>{const next=e.target.value.replace(/[۰-۹]/g,c=>String('۰۱۲۳۴۵۶۷۸۹'.indexOf(c)));setDraft(next);if(!next){onChange('');return;}const iso=jalaliToIso(next);if(iso)onChange(iso);}} onBlur={()=>{if(draft&&!jalaliToIso(draft))setDraft(shown);}}/>}
function App({publicAccountEntry=false,initialPage,initialAdminSection,tournamentPageId}:{publicAccountEntry?:boolean;initialPage?:string;initialAdminSection?:string;tournamentPageId?:string}={}){
 const signupConfirmationCallback=useRef(isSignupConfirmationCallback(window.location));
 const [tab,setTab]=useState(()=>{const value=initialPage||new URLSearchParams(window.location.search).get('page')||(tournamentPageId?'register':'');return value&&['home','tournaments','news','guide','about','profile','login','signup','register','admin','admin-users','rewards'].includes(value)?value:publicAccountEntry?'login':'home'}),[mobileMenu,setMobileMenu]=useState(false),[search,setSearch]=useState('');
 const [selectedGame,setSelectedGame]=useState('');
 const [competitionSection,setCompetitionSection]=useState<'active'|'upcoming'|'archive'>('active');
 const [archiveYear,setArchiveYear]=useState('all');
 const [detailsTournament,setDetailsTournament]=useState<Tournament|null>(null);
 const REWARDS_PLAYER_PUBLIC_ENABLED=true;
 const [adminSection,setAdminSection]=useState(()=>{const requested=initialAdminSection||new URLSearchParams(window.location.search).get('section');const valid=ownerSections;return requested&&valid.includes(requested)?requested:'overview'});
 const [lastAdminSection,setLastAdminSection]=useResumeChoice<string>('admin-last-section','overview',isChoice(ownerSections));
 const adminDashboardScrollY=useRef(0);
 const [tournaments,setTournaments]=useState<Tournament[]>([]);
 const [,setLifecycleClock]=useState(0);
 const catalogNeeded=needsTournamentCatalog(tab,adminSection);
 // No tournament clock work on unrelated routes (especially large private lists).
 useEffect(()=>{if(!catalogNeeded)return;const timer=window.setInterval(()=>setLifecycleClock(v=>v+1),1000);return()=>window.clearInterval(timer);},[catalogNeeded]);
 const [tournamentsLoaded,setTournamentsLoaded]=useState(false),[tournamentsLoading,setTournamentsLoading]=useState(false),[tournamentsError,setTournamentsError]=useState('');
 const [tournamentRefresh,setTournamentRefresh]=useState(0);
 const [registrations,setRegistrations]=useState<Registration[]>([]);
 const [registrationCount,setRegistrationCount]=useState<number|null>(null),[profileCount,setProfileCount]=useState<number|null>(null);
 const [bans,setBans]=useState<any[]>([]);
 const [banId,setBanId]=useState(''),[banReason,setBanReason]=useState(''),[banStart,setBanStart]=useState(iranDateInputValue()),[banEnd,setBanEnd]=useState(''),[banScope,setBanScope]=useState('all'),[banTournament,setBanTournament]=useState('');
 const {profile,setProfile,authenticated,setAuthenticated,role,setRole,roleLoading,setRoleLoading,sessionResolved,sessionStatus,recovering,setRecovering,authNotice,setAuthNotice,accountEmail:sessionEmail,userId,profileReady,setProfileReady,profileUserId,refreshProfile}=useAuthProfile();
 const sessionLoggedIn=isAuthenticatedSession(sessionStatus,userId);
 const [invite,setInvite]=useState(''),[inviteSaving,setInviteSaving]=useState(false),[editing,setEditing]=useState('');
 const [notice,setNotice]=useState(()=>publicAccountEntry?passwordRecoveryLinkNotice(window.location):''),[preview,setPreview]=useState(false),[avatarBusy,setAvatarBusy]=useState(false);
 const [avatarFeedback,setAvatarFeedback]=useState<AvatarFeedback|null>(null);
 const avatarTask=useRef<AbortController|null>(null);
 const avatarPreviewRef=useRef('');
 useEffect(()=>{
  setAvatarFeedback(null);setAvatarBusy(false);
  return()=>{avatarTask.current?.abort();avatarTask.current=null;if(avatarPreviewRef.current){URL.revokeObjectURL(avatarPreviewRef.current);avatarPreviewRef.current='';}}
 },[userId]);
 const visibleAvatarFeedback=avatarFeedback?.account===userId?avatarFeedback:null;
 useEffect(()=>{if(notice!=='اطلاعات پروفایل با موفقیت ذخیره شد.'&&notice!=='تصویر پروفایل با موفقیت به‌روزرسانی شد.')return;const timer=window.setTimeout(()=>setNotice(current=>current===notice?'':current),3000);return()=>window.clearTimeout(timer)},[notice]);
 const [form,setForm]=useState<Tournament>(blankTournament());

 const [regTournament,setRegTournament]=useState(tournamentPageId||''),[regName,setRegName]=useState(''),[regId,setRegId]=useState(''),[regRules,setRegRules]=useState(false),[regImage,setRegImage]=useState(''),[regImageFile,setRegImageFile]=useState<File|null>(null),[regParticipation,setRegParticipation]=useState<'individual'|'team'>('individual'),[regTeamName,setRegTeamName]=useState(''),[regTeammates,setRegTeammates]=useState<{name:string;platoId:string}[]>([]);
 const registrationIdentityUser=useRef<string|null>(null),registrationNameDirty=useRef(false),registrationPlatoIdDirty=useRef(false);
 useEffect(()=>{const next=syncPrimaryRegistrationIdentity({profile,profileUserId,userId,previousUserId:registrationIdentityUser.current,currentName:regName,currentPlatoId:regId,nameDirty:registrationNameDirty.current,platoIdDirty:registrationPlatoIdDirty.current});registrationIdentityUser.current=next.userId;registrationNameDirty.current=next.nameDirty;registrationPlatoIdDirty.current=next.platoIdDirty;if(next.name!==regName)setRegName(next.name);if(next.platoId!==regId)setRegId(next.platoId)},[profile,profileUserId,userId]);
 const [accountName,setAccountName]=useState(profile.name),[accountId,setAccountId]=useState(profile.platoId),[accountEmail,setAccountEmail]=useState(''),[accountPassword,setAccountPassword]=useState(''),[verificationCode,setVerificationCode]=useState(''),[authMode,setAuthMode]=useState<'login'|'register'|'verify-email'>('login'),[authBusy,setAuthBusy]=useState(false);
 const authRequestInFlight=useRef(false);
 const [avatar,setAvatar]=useState(profile.avatar);
 useEffect(()=>{setAvatar(profile.avatar);if(profile.loggedIn){setAccountName(profile.name);setAccountId(profile.platoId)}},[profile.name,profile.platoId,profile.avatar,profile.loggedIn]);
 useEffect(()=>{if(sessionEmail)setAccountEmail(sessionEmail)},[sessionEmail]);
 useEffect(()=>{
  if(!publicAccountEntry||!signupConfirmationCallback.current||!sessionResolved||!profile.loggedIn||!supabase)return;
  if(!consumeSignupConfirmationCallback(signupConfirmationCallback))return;
  let active=true;
  const completeEmailConfirmation=async()=>{
   setAccountEmail(sessionEmail);
   const {error}=await supabase.auth.signOut({scope:'local'});
   if(!active)return;
   if(error){setNotice('ایمیل تأیید شد، اما خروج امن از نشست خودکار انجام نشد. صفحه را بازخوانی کن و سپس وارد شو.');return}
   setAuthMode('login');setAccountPassword('');
   window.history.replaceState(null,'','/account/?page=login&email-confirmed=1');
   setNotice('ایمیل شما با موفقیت تأیید شد. اکنون با همان ایمیل و رمز عبور وارد شوید.');
  };
  void completeEmailConfirmation();
  return()=>{active=false};
 },[publicAccountEntry,sessionResolved,profile.loggedIn,sessionEmail]);
 const [authDebug,setAuthDebug]=useState('');
 const [resetRequest,setResetRequest]=useState(false),[showPassword,setShowPassword]=useState(false);
 const authTextLink:React.CSSProperties={background:'transparent',border:0,color:'#d9b65b',padding:'8px 0',fontSize:14,cursor:'pointer',textAlign:'right'};
 const [newPassword,setNewPassword]=useState(''),[confirmPassword,setConfirmPassword]=useState('');
  const [siteUsers,setSiteUsers]=useState<any[]>([]);
  const [siteUsersOwner,setSiteUsersOwner]=useState<string|null>(null);
  const siteUsersIdentity=sessionLoggedIn&&authenticated&&!roleLoading&&role==='مالک کل'?userId:null;
  const siteUsersAvailable=!!siteUsersIdentity&&siteUsersOwner===siteUsersIdentity;
  const visibleSiteUsers=siteUsersAvailable?siteUsers:[];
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
  const target=tournaments.find(t=>t.id===managerTournamentId);
  if(!target||!window.confirm('مدیران و مجوزهای مسابقه «'+target.title+'» با '+managerAssignments.length+' انتساب ذخیره شوند؟'))return;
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
  // Keep the private list only while this verified owner's users page is open.
  // Clear on navigation, logout, role loss or account changes.
  useEffect(()=>{
   setSiteUsers([]);setSiteUsersOwner(null);
   setSiteUsersError('');setSiteUsersLoading(false);
  },[siteUsersIdentity,tab]);
  useEffect(()=>{
   if(tab!=='admin-users'||!siteUsersIdentity||!supabase)return;
   let alive=true;
   setSiteUsersLoading(true);setSiteUsersError('');
   const read=startBoundedRead(signal=>supabase!.rpc('admin_list_site_users').abortSignal(signal));
   void read.promise.then(({data,error}:any)=>{
    if(!alive)return;
    if(error)throw error;
    setSiteUsers(data||[]);setSiteUsersOwner(siteUsersIdentity);
   }).catch((error:any)=>{
    if(!alive)return;setSiteUsers([]);setSiteUsersOwner(null);
    setSiteUsersError(error?.message||'دریافت فهرست کاربران ناموفق بود.');
   }).finally(()=>{if(alive)setSiteUsersLoading(false)});
   return()=>{alive=false;read.cancel();setSiteUsersLoading(false)};
  },[tab,siteUsersIdentity,siteUsersRefresh]);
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
 const tournamentRead=useRef({at:0,refresh:-1});
 useEffect(()=>{
  if(!supabase||!sessionResolved)return;
  const identityChanged=tournamentUser.current!==userId;
  tournamentUser.current=userId;
  if(identityChanged){tournamentRead.current={at:0,refresh:-1};setTournaments([]);setTournamentsLoaded(false);setTournamentsError('');}
  if(!catalogNeeded){setTournamentsLoading(false);return}
  let alive=true,busy=false,lastAttempt=0,cancelRead:(()=>void)|undefined;
  const refresh=async(force=false)=>{
   if(!alive||busy)return;
   const current=tournamentRead.current;
   if(!force&&((current.refresh===tournamentRefresh&&isFreshRead(current.at))||isFreshRead(lastAttempt)))return;
   busy=true;lastAttempt=Date.now();
   if(!current.at){setTournamentsLoading(true);setTournamentsError('');}
   const read=startBoundedRead(signal=>supabase!.from('tournaments').select('id,title,game_type,series_name,description,rules,status,registration_open,capacity,prize_details,registration_starts_at,registration_ends_at,starts_at,completed_at,platform_settings,created_at,updated_at').order('created_at',{ascending:false}).abortSignal(signal),20_000);
   cancelRead=read.cancel;
   try{
    const result=await trackDataRead(()=>read.promise);
    if(!alive)return;
    if(result.error)throw result.error;
    setTournaments((result.data||[]).map(tournamentFromDb));
    tournamentRead.current={at:Date.now(),refresh:tournamentRefresh};
    setTournamentsLoaded(true);setTournamentsError('');
   }catch(error:any){
    if(!alive)return;
    setTournamentsError('دریافت مسابقات از پایگاه داده ناموفق بود: '+(error?.message||'خطای نامشخص'));
    setTournamentsLoaded(true);
   }finally{
    busy=false;
    if(alive)setTournamentsLoading(false);
   }
  };
  void refresh(tournamentRead.current.refresh!==tournamentRefresh);
  const onFocus=()=>void refresh();
  window.addEventListener('focus',onFocus);
  return()=>{alive=false;cancelRead?.();window.removeEventListener('focus',onFocus);setTournamentsLoading(false)};
 },[sessionResolved,userId,tournamentRefresh,catalogNeeded]);
 const active=tournaments.filter(t=>t.published&&t.status!=='پایان‌یافته'&&t.status!=='لغو شده'&&t.status!=='پیش‌نویس'&&!(isSeriesOne(t.series)&&/تخته.?نرد|backgammon/i.test(t.game)));
 const publishedTournaments=tournaments.filter(t=>t.published&&t.status!=='پیش‌نویس'&&!(isSeriesOne(t.series)&&/تخته.?نرد|backgammon/i.test(t.game)));
 const filtered=publishedTournaments.filter(t=>t.game.toLowerCase().includes(search.toLowerCase())||t.title.toLowerCase().includes(search.toLowerCase()));
 const archiveYears=Array.from(new Set(publishedTournaments.filter(t=>t.status==='پایان‌یافته'||t.status==='لغو شده').map(t=>formatIranJalaliDateInput(t.date).slice(0,4)).filter(Boolean))).sort((a,b)=>b.localeCompare(a));
 const matchesSelectedGame=(t:Tournament)=>!selectedGame||(selectedGame==='__mixed__'?/ترکیبی|mixed/i.test(t.game):t.game===selectedGame);
 const activeForSelected=active.filter(t=>matchesSelectedGame(t)&&(t.game.toLowerCase().includes(search.toLowerCase())||t.title.toLowerCase().includes(search.toLowerCase())));
 const upcomingForSelected=publishedTournaments.filter(t=>matchesSelectedGame(t)&&(registrationAvailable(t)||(t.status==='بسته'&&t.date&&iranDateBoundary(t.date,'23:59:59')>new Date().toISOString()))&&(t.game.toLowerCase().includes(search.toLowerCase())||t.title.toLowerCase().includes(search.toLowerCase())));
 const archiveForSelected=publishedTournaments.filter(t=>matchesSelectedGame(t)&&(t.status==='پایان‌یافته'||t.status==='لغو شده')&&(archiveYear==='all'||formatIranJalaliDateInput(t.date).startsWith(archiveYear))&&(t.game.toLowerCase().includes(search.toLowerCase())||t.title.toLowerCase().includes(search.toLowerCase())));
 const selected=tournaments.find(t=>t.id===regTournament);
 const currentAdminRole=adminRole(authenticated,roleLoading,role);
 const canManage=currentAdminRole==='owner';
 useEffect(()=>{if(tab!=='admin'||currentAdminRole==='denied')return;const url=new URL(window.location.href);const explicit=url.searchParams.get('section');if(!explicit){const remembered=canOpenAdminSection(currentAdminRole,lastAdminSection)?lastAdminSection:(canManage?'overview':'requests');url.searchParams.set('section',remembered);window.history.replaceState({...history.state,adminSection:remembered},'',url);setAdminSection(remembered);return;}if(explicit===adminSection&&canOpenAdminSection(currentAdminRole,adminSection))setLastAdminSection(adminSection);},[tab,currentAdminRole,adminSection,lastAdminSection,canManage,setLastAdminSection]);
 function navigateAdminSection(section:string){if(!canOpenAdminSection(currentAdminRole,section)||section===adminSection)return;if(canManage&&adminSection==='overview')adminDashboardScrollY.current=window.scrollY;const url=new URL(window.location.href);url.searchParams.set('page','admin');url.searchParams.set('section',section);window.history.pushState({page:'admin',adminDetail:true,adminSection:section,adminDashboardScrollY:adminDashboardScrollY.current},'',url);setAdminSection(section);if(canManage&&section!=='overview')window.scrollTo({top:0,behavior:'auto'});}
 function returnToAdminDashboard(){if(!canManage)return;const url=new URL(window.location.href);url.searchParams.set('page','admin');url.searchParams.set('section','overview');window.history.pushState({page:'admin',adminDashboard:true,adminSection:'overview'},'',url);setAdminSection('overview');requestAnimationFrame(()=>requestAnimationFrame(()=>window.scrollTo({top:adminDashboardScrollY.current,behavior:'auto'})));}
 useEffect(()=>{if(currentAdminRole==='manager'&&!canOpenAdminSection(currentAdminRole,adminSection)){const url=new URL(window.location.href);if(tab==='admin'){url.searchParams.set('section','requests');window.history.replaceState({page:'admin',adminSection:'requests'},'',url);}setAdminSection('requests');}},[currentAdminRole,adminSection,tab]);
 useEffect(()=>{
  if(!canManage||!supabase||tab!=='admin'||adminSection!=='overview'){setRegistrationCount(null);setProfileCount(null);return;}
  let alive=true;
  const loadCounts=async()=>{
   const [{count:registrationsTotal,error:registrationsError},{count:profilesTotal,error:profilesError}]=await Promise.all([
    supabase.from('registrations').select('id',{count:'exact',head:true}),
    supabase.from('profiles').select('id',{count:'exact',head:true})
   ]);
   if(!alive)return;
   if(registrationsError||profilesError){setRegistrationCount(null);setProfileCount(null);setNotice('به‌روزرسانی آمار داشبورد ناموفق بود: '+(registrationsError?.message||profilesError?.message));return;}
   setRegistrationCount(registrationsTotal||0);
   setProfileCount(profilesTotal||0);
  };
  void loadCounts();
  const channel=supabase.channel('owner-dashboard-counts')
   .on('postgres_changes',{event:'*',schema:'public',table:'registrations'},()=>void loadCounts())
   .on('postgres_changes',{event:'*',schema:'public',table:'profiles'},()=>void loadCounts())
   .subscribe();
  return ()=>{alive=false;void supabase?.removeChannel(channel);};
 },[canManage,tab,adminSection]);
 useEffect(()=>{
  if(!canManage||!supabase||tab!=='admin'||adminSection!=='players')return;
  let alive=true;
  supabase.from('player_bans').select('id,plato_id,reason,starts_at,ends_at,active,tournament_id').order('created_at',{ascending:false}).then(({data,error}:any)=>{
   if(!alive)return;
   if(error){setNotice('بارگذاری فهرست محرومیت‌ها ناموفق بود: '+error.message);return;}
   setBans((data||[]).map((b:any)=>({id:b.id,platoId:b.plato_id,reason:b.reason,startDate:b.starts_at?iranDateInputValue(b.starts_at):'',endDate:b.ends_at?iranDateInputValue(b.ends_at):'',scope:b.tournament_id?'selected':'all',tournamentIds:b.tournament_id?[b.tournament_id]:[]})));
  });
  return ()=>{alive=false};
 },[canManage,tab,adminSection]);
 useEffect(()=>{
  if(!canManage||!supabase||tab!=='admin'||adminSection!=='managers'||!managerTournamentId)return;
  let alive=true;
  setManagerBusy(true);setManagerError('');
  Promise.all([
   supabase.rpc('admin_list_site_users'),
   supabase.from('tournament_manager_access').select('user_id,permissions_configured').eq('tournament_id',managerTournamentId)
  ]).then(async ([users,assigned]:any[])=>{
   if(!alive)return;
   if(users.error||assigned.error){setManagerError(users.error?.message||assigned.error?.message||'دریافت اطلاعات مدیران ناموفق بود.');return}
   const {data:{user:ownerUser},error:ownerUserError}=await supabase.auth.getUser();
   if(ownerUserError)throw ownerUserError;
   const rows=assigned.data||[];
   const ids=rows.map((x:any)=>x.user_id);
   const permissions=ids.length?await supabase.from('tournament_manager_section_permissions').select('user_id,permission_key').eq('tournament_id',managerTournamentId).in('user_id',ids):{data:[],error:null};
   if(permissions.error)throw permissions.error;
   const defaults=['registrations','groups','schedule','results'];
   const selections:Record<string,string[]>={};
   rows.forEach((row:any)=>{selections[row.user_id]=row.permissions_configured?(permissions.data||[]).filter((p:any)=>p.user_id===row.user_id).map((p:any)=>p.permission_key):defaults;});
   setManagerUsers((users.data||[]).filter((u:any)=>u.user_id&&u.user_id!==ownerUser?.id));
   setManagerAssignments(rows);
   setManagerPermissions(selections);
  }).catch((err:any)=>{if(alive)setManagerError(err?.message||'خطای دریافت اطلاعات')})
   .finally(()=>{if(alive)setManagerBusy(false)});
  return ()=>{alive=false};
 },[canManage,managerTournamentId,tab,adminSection]);
 const nav=[['home','صفحه اصلی'],['tournaments','مسابقات'],['news','اخبار و اطلاعیه‌ها'],['guide','راهنما']];
 useEffect(()=>{const onPopState=()=>{const params=new URLSearchParams(window.location.search);const value=params.get('page');const next=value&&['home','tournaments','news','guide','about','profile','login','signup','register','admin','admin-users','rewards'].includes(value)?value:tournamentPageId?'register':publicAccountEntry?'login':'home';setTab(next);setMobileMenu(false);if(next==='admin'){const requested=params.get('section');const valid=ownerSections;const section=requested&&valid.includes(requested)?requested:(canManage?'overview':'requests');setAdminSection(section);if(section==='overview')requestAnimationFrame(()=>requestAnimationFrame(()=>window.scrollTo({top:adminDashboardScrollY.current,behavior:'auto'})));}};window.addEventListener('popstate',onPopState);return()=>window.removeEventListener('popstate',onPopState);},[publicAccountEntry,canManage,tournamentPageId]);
 useEffect(()=>{if(tab!=='admin'||adminSection!=='overview')return;const url=new URL(window.location.href);if(url.searchParams.get('page')!=='admin')return;window.history.replaceState({...window.history.state,page:'admin',adminDashboard:true,adminSection:'overview'},'',url);},[tab,adminSection]);
 useEffect(()=>{const url=new URL(window.location.href);const current=url.searchParams.get('page')||(tournamentPageId?'register':'home');if(current!==tab){if(tab==='home'||(tournamentPageId&&tab==='register'))url.searchParams.delete('page');else url.searchParams.set('page',tab);window.history.replaceState({page:tab},'',url);}},[tab,tournamentPageId]);
 function go(next:string){if(next==='home'||next==='tournaments'||next==='news'||next==='guide'||next==='about'){if(next==='home'&&preview){const url=new URL(window.location.href);url.searchParams.set('page','home');window.history.pushState({page:'home'},'',url);setTab('home');setMobileMenu(false);return;}navigateInternal(next==='home'?'/':next==='tournaments'?'/#temporary-competition-entry':'/?page='+next);return;}if((next==='profile'||next==='register')&&sessionStatus==='signed-out'&&!profile.loggedIn){setNotice(next==='register'?'برای ثبت‌نام در مسابقه ابتدا وارد حساب کاربری شو.':'برای مشاهدهٔ پروفایل ابتدا وارد حساب کاربری شو.');next='login';}if(next==='login')setAuthMode('login');if(next==='signup'){setAuthMode('register');next='login';}const url=new URL(window.location.href);if(next==='admin'){const section=canOpenAdminSection(currentAdminRole,lastAdminSection)?lastAdminSection:canManage?'overview':'requests';setAdminSection(section);url.searchParams.set('section',section);}else url.searchParams.delete('section');if(next!=='rewards'){url.searchParams.delete('view');if(url.hash==='#king-crown')url.hash='';}if(next==='home')url.searchParams.delete('page');else url.searchParams.set('page',next);window.history.pushState({page:next},'',url);setTab(next);setMobileMenu(false);if(next!=='login')setNotice('');window.scrollTo({top:0,behavior:'smooth'})}
 async function saveTournament(e:React.FormEvent){e.preventDefault();if(!canManage||!supabase){setNotice('فقط مالک کل با اتصال معتبر به پایگاه داده می‌تواند مسابقه را ذخیره کند.');return}if(!form.title.trim()){setNotice('عنوان مسابقه الزامی است.');return}
  if(form.startTime&&!form.date){setNotice('برای وارد کردن ساعت شروع، ابتدا تاریخ شمسی مسابقه را مشخص کن.');return}
  if(form.date&&form.startTime&&!iranJalaliDateTimeToIso(formatIranJalaliDateInput(form.date),form.startTime)){setNotice('تاریخ یا ساعت شروع مسابقه معتبر نیست.');return}
  const hasRegStartDate=!!form.registrationStartDateInput.trim(),hasRegStartTime=!!form.registrationStartTimeInput.trim(),hasRegEndDate=!!form.registrationEndDateInput.trim(),hasRegEndTime=!!form.registrationEndTimeInput.trim();
  if(hasRegStartDate!==hasRegStartTime||hasRegEndDate!==hasRegEndTime){setNotice('برای هر زمان ثبت‌نام، تاریخ شمسی و ساعت ایران را هر دو وارد کن.');return}
  const regStart=hasRegStartDate?iranJalaliDateTimeToIso(form.registrationStartDateInput,form.registrationStartTimeInput):null;
  const regEnd=hasRegEndDate?iranJalaliDateTimeToIso(form.registrationEndDateInput,form.registrationEndTimeInput):null;
  if((hasRegStartDate&&!regStart)||(hasRegEndDate&&!regEnd)){setNotice('تاریخ یا ساعت بازه ثبت‌نام معتبر نیست.');return}
  if(regStart&&regEnd&&new Date(regEnd).getTime()<=new Date(regStart).getTime()){setNotice('پایان ثبت‌نام باید بعد از شروع ثبت‌نام باشد.');return}
  try{const {data:{user},error:userError}=await supabase.auth.getUser();if(userError)throw userError;if(!user)throw new Error('نشست مالک معتبر نیست.');const id=editing||crypto.randomUUID();const {data,error}=await supabase.from('tournaments').upsert(tournamentToDb(form,id,user.id),{onConflict:'id'}).select('*').single();if(error)throw error;const saved=tournamentFromDb(data);setTournaments(old=>editing?old.map(t=>t.id===editing?saved:t):[saved,...old]);setNotice(editing?'تغییرات مسابقه در پایگاه داده ذخیره شد.':'مسابقه در پایگاه داده مشترک ایجاد شد.');setForm(blankTournament());setEditing('');}catch(err:any){setNotice('ذخیره مسابقه ناموفق بود: '+(err?.message||'خطای ناشناخته'));}}
 function editTournament(t:Tournament){setForm({...blankTournament(),...t});setEditing(t.id);window.scrollTo({top:0,behavior:'smooth'})}
 async function deleteTournament(id:string){if(!canManage||!supabase){setNotice('فقط مالک کل می‌تواند مسابقه را حذف کند.');return}const t=tournaments.find(x=>x.id===id);if(!t)return;if(!window.confirm('مسابقهٔ «'+t.title+'» حذف شود؟'))return;try{const {error}=await supabase.from('tournaments').delete().eq('id',id);if(error)throw error;setTournaments(old=>old.filter(x=>x.id!==id));setNotice('مسابقه از پایگاه داده حذف شد.');}catch(err:any){setNotice('حذف مسابقه ناموفق بود: '+(err?.message||'خطای ناشناخته'));}}
 async function togglePublish(id:string){if(!canManage||!supabase){setNotice('فقط مالک کل می‌تواند انتشار مسابقه را تغییر دهد.');return}const current=tournaments.find(t=>t.id===id);if(!current)return;try{const {data:{user},error:userError}=await supabase.auth.getUser();if(userError)throw userError;if(!user)throw new Error('نشست مالک معتبر نیست.');const next={...current,published:!current.published};const {data,error}=await supabase.from('tournaments').update(tournamentToDb(next,id,user.id)).eq('id',id).select('*').single();if(error)throw error;const saved=tournamentFromDb(data);setTournaments(old=>old.map(t=>t.id===id?saved:t));setNotice(saved.published?'مسابقه در سایت منتشر شد.':'انتشار مسابقه برداشته شد.');}catch(err:any){setNotice('تغییر وضعیت انتشار ناموفق بود: '+(err?.message||'خطای ناشناخته'));}}
 async function submitReg(e:React.FormEvent){
  e.preventDefault();
  if(!tournamentsLoaded||tournamentsLoading){setNotice('اطلاعات مسابقه هنوز از سرور دریافت نشده است؛ چند لحظه دیگر دوباره تلاش کن.');return;}
  if(!regTournament||!regRules||!regName.trim()||!regId.trim()){setNotice('مسابقه، نام، Plato ID و پذیرش قوانین را کامل کن.');return;}
  if(!isValidPlatoId(regId)){setNotice('Plato ID باید فقط با حروف انگلیسی، عدد، خط تیره یا زیرخط وارد شود.');return;}
  if(!supabase||!sessionLoggedIn){setNotice('برای ثبت‌نام پایدار ابتدا وارد حساب کاربری شو.');return;}if(!canSubmitTournamentRegistration({sessionStatus,userId,profileReady,profileUserId,profile})){setNotice(authNotice||'پروفایل ذخیره‌شده هنوز برای این نشست تأیید نشده است. ابتدا پروفایل را بازیابی کن.');return;}
  let currentTournament:Tournament;
  try{
   if(tournamentPageId&&!(await readTournamentExperience(tournamentPageId))?.registration_available){setNotice('ثبت‌نام این مسابقه طبق وضعیت فعلی سرور بسته است.');return;}
   const {data:row,error:readError}=await supabase.from('tournaments').select('*').eq('id',regTournament).maybeSingle();
   if(readError)throw readError;
   if(!row){setNotice('این مسابقه در پایگاه داده پیدا نشد؛ فهرست مسابقات را تازه‌سازی و دوباره انتخاب کن.');return;}
   currentTournament=tournamentFromDb(row);
   setTournaments(old=>old.map(t=>t.id===currentTournament.id?currentTournament:t));
   if(row.status!=='published'||row.registration_open!==true){setNotice('ثبت‌نام این مسابقه طبق وضعیت فعلی سرور بسته است؛ صفحه مسابقات را تازه‌سازی کن.');return;}
   const now=Date.now();
   if(row.registration_starts_at&&new Date(row.registration_starts_at).getTime()>now){setNotice('مهلت ثبت‌نام این مسابقه هنوز شروع نشده است.');return;}
   if(row.registration_ends_at&&new Date(row.registration_ends_at).getTime()<=now){setNotice('مهلت ثبت‌نام این مسابقه به پایان رسیده است.');return;}
  }catch(err:any){setNotice('دریافت آخرین وضعیت مسابقه از سرور ناموفق بود: '+(err?.message||'خطای ناشناخته'));return;}
  if(currentTournament!.requireProfileScreenshot!==false&&!regImageFile){setNotice('برای این مسابقه بارگذاری تصویر کامل پروفایل Plato الزامی است.');return;}
  if(regImageFile&&(!regImageFile.type.startsWith('image/')||regImageFile.size>8*1024*1024)){setNotice('تصویر باید معتبر و حداکثر ۸ مگابایت باشد.');return;}
  const isTeam=currentTournament!.participation==='team'||(currentTournament!.participation==='both'&&regParticipation==='team');
  const preformedTeam=isTeam&&currentTournament!.teamEntry==='preformed';
  if(isTeam&&!preformedTeam){setNotice('ثبت‌نام تیم آماده در حال حاضر فعال است؛ قابلیت تیم‌بندی توسط مدیر هنوز آماده نشده و برای جلوگیری از ثبت ناقص غیرفعال است.');return;}
  const requiredTeammates=preformedTeam?Math.max(0,Number.parseInt(currentTournament!.teamSize,10)-1):0;
  const members=[{displayName:regName.trim(),platoId:regId.trim()},...(preformedTeam?regTeammates.slice(0,requiredTeammates).map(m=>({displayName:m.name.trim(),platoId:m.platoId.trim()})):[])];
  if(preformedTeam&&(!regTeamName.trim()||members.length!==Number.parseInt(currentTournament!.teamSize,10)||members.some(m=>!m.displayName||!m.platoId))){setNotice('نام تیم و اطلاعات تمام اعضا را کامل وارد کن.');return;}
  if(members.some(m=>!isValidPlatoId(m.platoId))){setNotice('Plato ID تمام اعضای تیم باید فقط با حروف انگلیسی، عدد، خط تیره یا زیرخط وارد شود.');return;}
  if(new Set(members.map(m=>m.platoId.trim().toLowerCase())).size!==members.length){setNotice('Plato ID تکراری در اعضای تیم وجود دارد.');return;}
  if(regId.trim().toLowerCase()!==profile.platoId.trim().toLowerCase()){setNotice('Plato ID بازیکن اصلی باید با پروفایل حساب کاربری یکسان باشد.');return;}
  setAuthBusy(true);
  try{
   const {data:{user},error:userError}=await supabase.auth.getUser();if(userError)throw userError;if(!user)throw new Error('نشست کاربری معتبر نیست.');
   let path:string|null=null;
   if(currentTournament!.requireProfileScreenshot!==false){
    const ext=(regImageFile!.name.split('.').pop()||'jpg').toLowerCase().replace(/[^a-z0-9]/g,'')||'jpg';
    path=user.id+'/'+regTournament+'/'+crypto.randomUUID()+'.'+ext;
    const {error:uploadError}=await supabase.storage.from('registration-evidence').upload(path,regImageFile!,{contentType:regImageFile!.type,cacheControl:'3600',upsert:false});
    if(uploadError)throw uploadError;
   }
   const {error:submitError}=await supabase.rpc('submit_tournament_registration',{
    p_tournament_id:regTournament,p_evidence_path:path,
    p_extracted_data:{displayName:regName.trim(),platoId:regId.trim(),teamName:preformedTeam?regTeamName.trim():null,memberCount:members.length,screenshotRequired:currentTournament!.requireProfileScreenshot!==false},
    p_display_name:regName.trim(),p_plato_id:regId.trim(),p_rules_text:currentTournament!.rules,
    p_registration_type:isTeam?'team':'individual',p_team_name:preformedTeam?regTeamName.trim():null,
    p_members:isTeam?members:[]
   });
   if(submitError)throw submitError;
   setNotice('درخواست شما با موفقیت ثبت شد و در انتظار بررسی است');
   setRegName('');setRegId('');setRegRules(false);setRegImage('');setRegImageFile(null);setRegTeamName('');setRegTeammates([]);setRegParticipation('individual');
  }catch(err:any){const message=String(err?.message||'');setNotice('ثبت‌نام انجام نشد: '+(message.includes('قبلاً در این مسابقه ثبت‌نام کرده‌اند')||message.includes('قبلاً در این مسابقه ثبت‌نام کرده است')?'این Plato ID قبلاً در همین مسابقه ثبت‌نام کرده است و ثبت‌نام دوباره مجاز نیست.':message||'خطای ناشناخته'));}
  finally{setAuthBusy(false);}
 }
 async function saveProfile(e:React.FormEvent){e.preventDefault();if(!accountName.trim()||!accountId.trim()){setNotice('نام و Plato ID را وارد کن.');return}if(!isValidPlatoId(accountId)){setNotice('Plato ID باید فقط با حروف انگلیسی، عدد، خط تیره یا زیرخط وارد شود.');return}if(!supabase){setNotice('اتصال Supabase آماده نیست؛ پروفایل ذخیره نشد.');return}setAuthBusy(true);try{const {data:{user},error:authError}=await supabase.auth.getUser();if(authError)throw authError;if(!user){setNotice('برای ذخیرهٔ دائمی پروفایل ابتدا وارد حساب شو.');return}const {error}=await supabase.from('profiles').upsert({id:user.id,display_name:accountName.trim(),plato_id:accountId.trim(),updated_at:new Date().toISOString()},{onConflict:'id'});if(error)throw error;const p={name:accountName.trim(),platoId:accountId.trim(),avatar,loggedIn:true};setProfile(p);setProfileReady(true);setAuthNotice('');setNotice('اطلاعات پروفایل با موفقیت ذخیره شد.')}catch(err:any){setNotice('ذخیرهٔ پروفایل ناموفق بود: '+(err?.message||'خطای ناشناخته'))}finally{setAuthBusy(false)}}
 async function uploadAvatar(file?:File|null){
  if(!file||avatarTask.current)return;
  const account=userId;
  if(!account)return;
  if(avatarPreviewRef.current){URL.revokeObjectURL(avatarPreviewRef.current);avatarPreviewRef.current='';}
  const controller=new AbortController();
  avatarTask.current=controller;
  const active=()=>avatarTask.current===controller;
  let previewUrl='',stored=false,registered=false,timedOut=false;
  let timer:number|undefined;
  const status=(phase:AvatarFeedback['phase'],message:string)=>{
   if(active())setAvatarFeedback({phase,message,name:file.name||'عکس انتخاب‌شده',preview:previewUrl,account});
  };
  const requireCurrent=async()=>{
   const {data:{session}}=await supabase!.auth.getSession();
   if(!active()||!session||session.user.id!==account)throw new Error('نشست حساب تغییر کرده است؛ دوباره وارد شو.');
   return session;
  };
  setAvatarBusy(true);setNotice('');
  try{
   status('compressing','در حال بررسی و فشرده‌سازی عکس…');
   if(!supabase)throw new Error('اتصال به حساب کاربری برقرار نیست؛ دوباره تلاش کن.');
   validateAvatarInput(file);
   await requireCurrent();
   const uploadUrl=avatarUploadUrl(window.location.origin,true,IR_AVATAR_UPLOAD_READY);
   if(!uploadUrl)throw new Error('بارگذاری عکس موقتاً در حال آماده‌سازی است؛ کمی بعد دوباره تلاش کن.');
   const compressed=await compressAvatar(file);
   const session=await requireCurrent();
   previewUrl=URL.createObjectURL(compressed);avatarPreviewRef.current=previewUrl;
   status('uploading','عکس آماده شد؛ در حال بارگذاری روی سرور…');
   timer=window.setTimeout(()=>{timedOut=true;controller.abort();},45000);
   let response:Response;
   try{response=await fetch(uploadUrl,{method:'POST',headers:{Authorization:'Bearer '+session.access_token,'Content-Type':compressed.type},body:compressed,cache:'no-store',redirect:'error',signal:controller.signal});}
   catch{throw new Error(timedOut?'بارگذاری عکس بیش از حد طول کشید؛ دوباره تلاش کن.':'ارتباط با سرور عکس برقرار نشد؛ اتصال اینترنت را بررسی کن و دوباره تلاش کن.');}
   if(!response.ok)throw new Error(avatarHttpError(response.status));
   const result=await response.json().catch(()=>null);
   if(!result||result.ok!==true||typeof result.key!=='string'||!result.key.startsWith('plato-land/accounts/'+account+'/avatars/')||result.size!==compressed.size)throw new Error('سرور دریافت کامل عکس را تأیید نکرد؛ دوباره تلاش کن.');
   stored=true;
   await requireCurrent();
   status('saving','عکس دریافت شد؛ در حال ثبت در پروفایل…');
   const {data,error}=await supabase.from('profiles').update({avatar_url:result.key,updated_at:new Date().toISOString()}).eq('id',account).select('id').abortSignal(controller.signal).single();
   if(error||!data)throw new Error('ثبت عکس در پروفایل ناموفق بود؛ تصویر قبلی حفظ شده است.');
   registered=true;
   const currentSession=await requireCurrent();
   void syncClubPhoto().catch(()=>{});
   status('verifying','عکس ثبت شد؛ در حال بررسی نمایش…');
   const blob=await readAvatarMedia(window.location.origin,true,result.key,account,currentSession.access_token,(url:string,options:RequestInit)=>fetch(url,{...options,signal:controller.signal}));
   await requireCurrent();
   if(!blob){status('error','عکس در پروفایل ثبت شد، اما دریافت و نمایش آن تأیید نشد. صفحه را به‌روزرسانی کن.');return}
   const displayUrl=URL.createObjectURL(blob);
   setAvatar(displayUrl);setProfile(old=>({...old,avatar:displayUrl}));
   status('success','عکس پروفایل با موفقیت ذخیره و تأیید شد.');
  }catch(err:any){
   if(active())status('error',registered?'عکس در پروفایل ثبت شد، اما نمایش آن تأیید نشد. صفحه را به‌روزرسانی کن.':(stored?'فایل به سرور رسید، اما ثبت پروفایل تأیید نشد. ':'')+(timedOut?'زمان ارتباط با سرور تمام شد؛ دوباره تلاش کن.':(err?.message||'ذخیرهٔ عکس ناموفق بود؛ دوباره تلاش کن.')));
  }finally{if(timer!==undefined)window.clearTimeout(timer);if(active()){avatarTask.current=null;setAvatarBusy(false)}}
 } async function logout(){if(!supabase){setNotice('اتصال حساب کاربری برقرار نیست؛ خروج انجام نشد.');return}try{const {error}=await supabase.auth.signOut({scope:'local'});if(error)throw error;setProfile({...blankProfile,loggedIn:false});setProfileReady(false);setAuthenticated(false);setRole('مدیر مسابقات');setRoleLoading(false);setPreview(false);setAnnouncementModalOpen(false);setTab('login');setNotice('با موفقیت از حساب کاربری خارج شدی.')}catch(err:any){setNotice('خروج از حساب انجام نشد: '+(err?.message||'خطای ناشناخته'))}}
 async function saveGroupInvite(){
  if(!canManage||!supabase||inviteSaving)return;
  setInviteSaving(true);
  try{
   const {data:{user},error:userError}=await supabase.auth.getUser();
   if(userError)throw userError;if(!user)throw new Error('نشست مالک معتبر نیست.');
   const url=invite.trim();
   if(url&&!/^https:\/\//i.test(url))throw new Error('لینک دعوت باید با https:// شروع شود.');
   const {error}=await supabase.from('site_settings').upsert({key:'group_invite',value:{url},updated_by:user.id,updated_at:new Date().toISOString()},{onConflict:'key'});
   if(error)throw error;
   setInvite(url);setNotice('لینک دعوت در پایگاه داده مشترک ذخیره شد.');
  }catch(err:any){setNotice('ذخیره لینک دعوت ناموفق بود: '+(err?.message||'خطای ناشناخته'));}
  finally{setInviteSaving(false);}
 }
 async function saveSiteAnnouncement(e:React.FormEvent){
  e.preventDefault();
  if(!canManage||!supabase||announcementBusy)return;
  const title=announcementTitle.trim();
  if(!title){setAnnouncementError('عنوان ویدیو را وارد کن.');return}
  if(!announcementFile&&!siteAnnouncement?.video_path){setAnnouncementError('ابتدا فایل ویدیو را انتخاب کن.');return}
  if(announcementFile){
   if(!['video/mp4','video/webm','video/quicktime'].includes(announcementFile.type)){setAnnouncementError('فرمت مجاز ویدیو MP4، WebM یا MOV است.');return}
   if(announcementFile.size>50*1024*1024){setAnnouncementError('حجم ویدیو نباید بیشتر از ۵۰ مگابایت باشد. برای انتشار، ویدیو را فشرده کن و دوباره انتخاب کن.');return}
  }
  setAnnouncementBusy(true);setAnnouncementError('');
  let uploadedPath='';
  try{
   const {data:{user},error:userError}=await supabase.auth.getUser();
   if(userError)throw userError;
   if(!user)throw new Error('نشست مدیر معتبر نیست؛ دوباره وارد شو.');
   let videoPath=siteAnnouncement?.video_path||'';
   if(announcementFile){
    const ext=(announcementFile.name.split('.').pop()||'mp4').toLowerCase().replace(/[^a-z0-9]/g,'')||'mp4';
    videoPath='promo/'+user.id+'/'+Date.now()+'-'+Math.random().toString(36).slice(2,8)+'.'+ext;
    const {error:uploadError}=await supabase.storage.from('site-announcements').upload(videoPath,announcementFile,{contentType:announcementFile.type,cacheControl:'3600',upsert:false});
    if(uploadError)throw uploadError;
    uploadedPath=videoPath;
   }
   const {error:saveError}=await supabase.from('site_announcements').upsert({id:'main',title:title,video_path:videoPath,enabled:announcementEnabled,updated_by:user.id,updated_at:new Date().toISOString()},{onConflict:'id'});
   if(saveError)throw saveError;
   const {data:signed,error:signedError}=await supabase.storage.from('site-announcements').createSignedUrl(videoPath,3600);
   if(signedError||!signed?.signedUrl)throw signedError||new Error('ویدیو ذخیره شد اما لینک پخش ساخته نشد.');
   const oldPath=siteAnnouncement?.video_path;
   setSiteAnnouncement({id:'main',title:title,video_path:videoPath,enabled:announcementEnabled,updated_at:new Date().toISOString()});
   setAnnouncementVideoUrl(announcementEnabled?signed.signedUrl:'');
   setAnnouncementFile(null);
   const fileInput=document.getElementById('site-announcement-video') as HTMLInputElement|null;
   if(fileInput)fileInput.value='';
   if(oldPath&&oldPath!==videoPath)await supabase.storage.from('site-announcements').remove([oldPath]);
   setNotice(announcementEnabled?'ویدیوی اطلاع‌رسانی ذخیره و در صفحهٔ اول کاربران فعال شد.':'ویدیو ذخیره شد؛ نمایش آن فعلاً غیرفعال است.');
  }catch(err:any){
   if(uploadedPath)await supabase.storage.from('site-announcements').remove([uploadedPath]);
   setAnnouncementError('ذخیرهٔ ویدیو انجام نشد: '+(err?.message||'خطای ناشناخته'));
  }finally{setAnnouncementBusy(false)}
 }
 async function deleteSiteAnnouncement(){
  if(!canManage||!supabase||!siteAnnouncement?.video_path||announcementBusy)return;
  if(!window.confirm('ویدیوی اطلاع‌رسانی از صفحهٔ اول حذف شود؟'))return;
  setAnnouncementBusy(true);setAnnouncementError('');
  try{
   const {error}=await supabase.from('site_announcements').delete().eq('id','main');
   if(error)throw error;
   await supabase.storage.from('site-announcements').remove([siteAnnouncement.video_path]);
   setSiteAnnouncement(null);setAnnouncementVideoUrl('');setAnnouncementTitle('لیگ جدید PLATO LAND به‌زودی');setAnnouncementEnabled(true);setAnnouncementFile(null);
   setAnnouncementModalOpen(false);setNotice('ویدیوی اطلاع‌رسانی حذف شد.');
  }catch(err:any){setAnnouncementError('حذف ویدیو انجام نشد: '+(err?.message||'خطای ناشناخته'))}
  finally{setAnnouncementBusy(false)}
 }
 async function deleteSiteUser(user:any){
  if(!canManage||!supabase||!user?.user_id||deletingSiteUser)return;
  const label=user.email||user.display_name||'این کاربر';
  if(!window.confirm(`حساب «${label}» برای همیشه از کاربران سایت حذف شود؟ این کار قابل بازگشت نیست و کاربر می‌تواند دوباره ثبت‌نام کند.`))return;
  setDeletingSiteUser(user.user_id);setSiteUsersError('');
  try{
   const {data,error}=await supabase.functions.invoke('admin-delete-user',{body:{user_id:user.user_id}});
   if(error)throw error;
   if(data?.error)throw new Error(data.error);
   setSiteUsers(old=>old.filter(item=>item.user_id!==user.user_id));
   setNotice('حساب کاربر با موفقیت حذف شد. اکنون می‌تواند دوباره ثبت‌نام کند و ایمیل تأیید تازه دریافت کند.');
  }catch(err:any){
   setSiteUsersError('حذف حساب انجام نشد: '+(err?.message||'خطای ناشناخته'));
  }finally{setDeletingSiteUser('')}
 }
 async function loginPlayer(e:React.FormEvent){
  e.preventDefault();
  if(authBusy||authRequestInFlight.current)return;
  setAuthDebug('درخواست ورود دریافت شد؛ در حال بررسی اتصال…');
  if(!supabaseConfigured||!supabase){setNotice('اتصال به سامانه برقرار نیست. لطفاً بعداً تلاش کنید.');setAuthDebug('اتصال به سامانه برقرار نیست.');return}
  if(!accountEmail.trim()||!accountPassword){setNotice('ایمیل و رمز عبور را وارد کن.');return}
  authRequestInFlight.current=true;setAuthBusy(true);
  try{
   const {error}=await supabase.auth.signInWithPassword({email:accountEmail.trim(),password:accountPassword});
   if(error)throw error;
   setAuthDebug('ورود پذیرفته شد؛ در حال دریافت پروفایل…');
   setNotice('ورود موفق بود؛ اطلاعات حساب در حال بارگذاری است.');
   navigateInternal(tournamentPageId?'/?tournament='+encodeURIComponent(tournamentPageId):regTournament?'/?page=register':tab==='rewards'&&(new URLSearchParams(window.location.search).get('view')==='king'||window.location.hash==='#king-crown')?'/account/?page=rewards&view=king':'/');
  }catch(err:any){
   const raw=err?.message||'';
   const unconfirmed=isEmailUnconfirmed(err);
   if(unconfirmed){setAuthMode('verify-email');setVerificationCode('')}
   const msg=/invalid login credentials/i.test(raw)
    ?'اطلاعات ورود صحیح نیست. اگر هنوز در PLATO LAND حساب نساخته‌ای، ابتدا از گزینهٔ «حساب نداری؟ ثبت‌نام کن» ثبت‌نام کن. اگر قبلاً ثبت‌نام کرده‌ای، ایمیل و رمز عبورت را بررسی کن.'
    :unconfirmed
     ?'ایمیل این حساب هنوز تأیید نشده است. کد هشت‌رقمی را وارد کن یا کد تازه بفرست.'
     :'ورود انجام نشد. لطفاً دوباره تلاش کنید.';
   setAuthDebug('ورود ناموفق؛ اطلاعات حساب را بررسی کن یا ابتدا ثبت‌نام کن.');
   setNotice(msg);
  }finally{authRequestInFlight.current=false;setAuthBusy(false)}
} async function requestPasswordReset(){
  if(!supabase||authBusy||authRequestInFlight.current)return;
  const email=accountEmail.trim();
  if(!isSignupEmailAddress(email)){setNotice('ابتدا ایمیل معتبر خود را وارد کن.');return}
  const redirectTo=passwordResetRedirectTo(window.location.origin);
  if(!redirectTo){setNotice('بازیابی رمز عبور برای این دامنه پیکربندی نشده است.');return}
  authRequestInFlight.current=true;setAuthBusy(true);setAuthDebug('');setNotice('');
  try{
   const {error}=await supabase.auth.resetPasswordForEmail(email,{redirectTo});
   if(error)throw error;
   setNotice('اگر حسابی با این ایمیل وجود داشته باشد، لینک بازیابی ارسال می‌شود. صندوق ورودی و پوشهٔ هرزنامه را بررسی کن.');
  }catch(error:any){
   setNotice(Number(error?.status)===429||isSignupEmailCooldown(error)?'برای درخواست دوبارهٔ لینک بازیابی، حداقل ۶۰ ثانیه صبر کن و سپس دوباره تلاش کن.':'درخواست بازیابی انجام نشد. کمی بعد دوباره تلاش کن.');
  }finally{authRequestInFlight.current=false;setAuthBusy(false)}
 }
 async function completePasswordReset(e:React.FormEvent){
  e.preventDefault();if(!supabase||authBusy||authRequestInFlight.current||!recovering)return;
  if(newPassword.length<8||newPassword!==confirmPassword){setNotice('رمز جدید باید حداقل ۸ کاراکتر باشد و با تکرار آن یکسان باشد.');return}
  authRequestInFlight.current=true;setAuthBusy(true);setNotice('');
  try{
   const {data:{user},error:sessionError}=await supabase.auth.getUser();
   if(sessionError||!user){setNotice('لینک بازیابی معتبر نیست یا منقضی شده است. از صفحه ورود یک لینک جدید درخواست کن.');return}
   const {error}=await supabase.auth.updateUser({password:newPassword});if(error)throw error;
   setNewPassword('');setConfirmPassword('');setAccountPassword('');setResetRequest(false);setAuthMode('login');
   const {error:signOutError}=await supabase.auth.signOut({scope:'local'}).catch(()=>({error:true}));
   setRecovering(false);
   if(publicAccountEntry){window.history.replaceState(null,'','/account/?page=login');setTab('login')}
   setNotice(signOutError?'رمز عبور با موفقیت تغییر کرد. برای ورود دوباره، از حساب خارج شو.':'رمز عبور با موفقیت تغییر کرد. اکنون با رمز جدید وارد شو.');
  }catch{setNotice('تغییر رمز انجام نشد. اعتبار لینک بازیابی را بررسی کن و دوباره تلاش کن.')}
  finally{authRequestInFlight.current=false;setAuthBusy(false)}
 }
 async function resendConfirmation(){
  if(!supabase||authBusy||authRequestInFlight.current)return;
  const email=accountEmail.trim();
  if(!isSignupEmailAddress(email)){setNotice('ابتدا ایمیل معتبر خود را وارد کن.');return}
  authRequestInFlight.current=true;setAuthBusy(true);setAuthDebug('');setVerificationCode('');
  try{
   const {error}=await supabase.auth.resend({type:'signup',email,...resendSignupEmailOptions(window.location.origin)});
   if(error)throw error;
   setAuthMode('verify-email');
   setNotice('اگر حساب در انتظار تأیید باشد، کد تازه ارسال می‌شود. پوشهٔ هرزنامه را هم بررسی کن.');
  }catch(err){
   setNotice(isSignupEmailCooldown(err)?'برای ارسال دوبارهٔ کد تأیید، حداقل ۶۰ ثانیه از درخواست قبلی صبر کن. اگر کد قبلی را داری، همین‌جا وارد کن.':'ارسال کد انجام نشد. کمی بعد دوباره تلاش کن.');
  }finally{authRequestInFlight.current=false;setAuthBusy(false)}
}
async function verifySignupOtp(e:React.FormEvent){
  e.preventDefault();
  if(!supabaseConfigured||!supabase||authBusy||authRequestInFlight.current)return;
  const email=accountEmail.trim();
  const token=normalizeSignupOtp(verificationCode);
  if(!email||!isValidSignupOtp(token)){setNotice('کد تأیید باید دقیقاً هشت رقم باشد.');return}
  authRequestInFlight.current=true;setAuthBusy(true);setAuthDebug('');
  try{
   const {data,error}=await supabase.auth.verifyOtp({email,token,type:'signup'});
   if(error)throw error;
   if(!data.session?.user){
    setAuthMode('login');
    setNotice('کد تأیید شد، اما نشست ورود خودکار برنگشت. با همان ایمیل و رمز عبور وارد شوید.');
    setVerificationCode('');
    return;
   }
   setVerificationCode('');setAccountPassword('');
   setNotice('ایمیل شما با موفقیت تأیید شد و ورود انجام شد.');
   if(tournamentPageId||regTournament)navigateInternal(tournamentPageId?'/?tournament='+encodeURIComponent(tournamentPageId):'/?page=register');
  }catch{
   setNotice('کد تأیید معتبر نیست یا منقضی شده. آن را بررسی کن یا کد تازه بفرست.');
  }finally{authRequestInFlight.current=false;setAuthBusy(false)}
} async function registerPlayer(e:React.FormEvent){
  e.preventDefault();
  if(authBusy||authRequestInFlight.current)return;
  if(!supabaseConfigured||!supabase){setNotice('اتصال به سامانه برقرار نیست. لطفاً بعداً تلاش کنید.');return}
  if(!accountName.trim()||!accountId.trim()||!accountEmail.trim()||accountPassword.length<8){setNotice('نام، Plato ID، ایمیل و رمز حداقل ۸ کاراکتری لازم است.');return}
  if(!isValidPlatoId(accountId)){setNotice('Plato ID باید فقط با حروف انگلیسی، عدد، خط تیره یا زیرخط وارد شود.');return}
  authRequestInFlight.current=true;setAuthBusy(true);
  try{
   const {data,error}=await supabase.auth.signUp({email:accountEmail.trim(),password:accountPassword,options:{emailRedirectTo:signupEmailRedirectTo(window.location.origin),data:{display_name:accountName.trim(),plato_id:accountId.trim()}}});
   if(error){
    if(isSignupEmailCooldown(error)){
     setVerificationCode('');setAuthMode('verify-email');
     setNotice('درخواست کد تأیید محدود شده است. اگر کد قبلی را داری، همین‌جا وارد کن؛ برای ارسال دوباره حداقل ۶۰ ثانیه از درخواست قبلی صبر کن.');
     return;
    }
    if(error.code==='user_already_exists'||error.code==='email_exists'){
     setVerificationCode('');setAuthMode('verify-email');
     setNotice('اگر این حساب در انتظار تأیید است، کد تازه را دوباره ارسال کن. برای حساب تأییدشده، از گزینهٔ ورود استفاده کن.');
     return;
    }
    throw error;
   }
   if(data.session?.user){
    const {error:profileError}=await supabase.from('profiles').upsert({id:data.session.user.id,display_name:accountName.trim(),plato_id:accountId.trim(),avatar_url:null,updated_at:new Date().toISOString()},{onConflict:'id'});
    if(profileError)throw profileError;
    setNotice('حساب ساخته شد. در حال ورود به PLATO LAND هستی.');
   }else{
    setVerificationCode('');setAuthMode('verify-email');
    setNotice('');
   }
  }catch{
   setNotice('ثبت‌نام انجام نشد. اطلاعات را بررسی کنید و دوباره تلاش کنید.');
  }finally{authRequestInFlight.current=false;setAuthBusy(false)}
} if(authMode==='verify-email'&&!profile.loggedIn)return <div className="app-shell login-only-shell"><main className="login-screen"><PublicSiteHeader current="account"/><section className="panel form-panel login-card" aria-live="polite"><div className="auth-lock"><ShieldCheck size={30}/></div><h1>تأیید ایمیل</h1><p>کد تأیید ۸ رقمی را از ایمیل خود وارد کنید. صندوق ورودی و پوشه هرزنامه (Spam) را بررسی کنید؛ اگر کد را دریافت نکرده‌اید، ارسال دوباره را انتخاب کنید.</p>{notice&&(isPositiveAuthNotice(notice)?<div role="status" style={{padding:14,border:'1px solid #8e793d',borderRadius:12,color:'#f0d58b',background:'rgba(180,150,60,.08)'}}>{notice}</div>:<div className="auth-inline-error" role="alert">{notice}</div>)}<form onSubmit={verifySignupOtp}><label>کد تأیید هشت‌رقمی<input type="text" inputMode="numeric" autoComplete="one-time-code" dir="ltr" pattern="[0-9]{8}" maxLength={8} required value={verificationCode} onChange={e=>setVerificationCode(normalizeSignupOtp(e.currentTarget.value))} aria-label="کد تأیید هشت‌رقمی"/></label><button type="submit" className="gold-button full-button" disabled={authBusy||!isValidSignupOtp(verificationCode)}>{authBusy?'در حال بررسی…':'تأیید کد و ورود'}</button></form><button type="button" className="gold-button full-button" disabled={authBusy} onClick={()=>void resendConfirmation()}>{authBusy?'در حال ارسال…':'ارسال دوبارهٔ کد تأیید'}</button><p className="form-footnote">اگر ایمیل قبلاً برای این حساب ثبت شده و تأیید نشده است، کد تازه بفرست؛ حساب جدیدی ساخته نمی‌شود.</p><button type="button" className="text-link" disabled={authBusy} onClick={()=>{setAuthMode('login');setVerificationCode('');setNotice('')}}>بازگشت به ورود</button></section><PublicSiteFooter/></main></div>;
 if(recovering)return <div className="app-shell login-only-shell"><main className="login-screen"><PublicSiteHeader current="account"/><section className="panel form-panel login-card"><h1>تعیین رمز عبور جدید</h1><form onSubmit={completePasswordReset}><label>رمز جدید<input type="password" autoComplete="new-password" minLength={8} required value={newPassword} onChange={e=>setNewPassword(e.target.value)}/></label><label>تکرار رمز جدید<input type="password" autoComplete="new-password" minLength={8} required value={confirmPassword} onChange={e=>setConfirmPassword(e.target.value)}/></label><button className="gold-button full-button" disabled={authBusy||!sessionResolved} type="submit">ذخیره رمز جدید</button></form>{notice&&<div className="auth-inline-error" role="alert">{notice}</div>}<a href="/account/?page=login">بازگشت به حساب کاربری</a></section><PublicSiteFooter/></main></div>;
 const accountTab=tab==='login'||tab==='signup'||tab==='profile'||tab==='rewards';
 if(accountTab&&!profile.loggedIn&&sessionStatus!=='signed-out')return <div className="app-shell login-only-shell"><main className="login-screen"><PublicSiteHeader current="account"/><section className="panel form-panel login-card"><div className="auth-lock"><Crown size={30}/></div><h1>{sessionStatus==='error'?'اتصال به سامانه برقرار نیست.':sessionStatus==='checking'?'در حال بررسی نشست حساب':'در حال دریافت اطلاعات حساب'}</h1><p role={sessionStatus==='error'?'alert':'status'}>{notice||authNotice|| (sessionStatus==='error'?'برای ورود، کمی بعد دوباره تلاش کن.':'اطلاعات حساب پس از تأیید نشست نمایش داده می‌شود.')}</p>{sessionStatus==='error'&&<button type="button" className="outline-button" onClick={()=>void refreshProfile()}>تلاش مجدد</button>}</section><PublicSiteFooter/></main></div>;
 if(!profile.loggedIn&&sessionStatus==='signed-out'&&(tab==='login'||tab==='signup'||tab==='profile'||tab==='rewards')) return <div className="app-shell login-only-shell"><main className="login-screen">{publicAccountEntry ? <PublicSiteHeader current="account"/> : <div className="login-brand"><span className="brand-mark"><Crown size={38}/></span><strong>PLATO <em>LAND</em></strong><small>بازی، رقابت، قهرمانی</small></div>}<section className={`panel form-panel login-card auth-mode-${authMode}`}><div className="auth-lock"><Crown size={30}/></div><h1>{resetRequest?'بازیابی رمز عبور':authMode==='login'?'خوش آمدید':'ساخت حساب کاربری'}</h1><p>{resetRequest?'ایمیل حساب خود را وارد کنید تا لینک بازیابی ارسال شود.':authMode==='login'?'وارد حساب کاربری خود شوید.':'اطلاعات حساب جدید خود را وارد کنید.'}</p><form onSubmit={resetRequest?e=>{e.preventDefault();void requestPasswordReset()}:authMode==='login'?loginPlayer:registerPlayer}>{!resetRequest&&authMode==='register'&&<><label>نام نمایشی<input value={accountName} onChange={e=>setAccountName(e.target.value)} required maxLength={60} placeholder="نام بازیکن"/></label><label>Plato ID<input value={accountId} onChange={e=>setAccountId(e.target.value)} required maxLength={80} placeholder="Plato ID"/></label></>}<label>ایمیل<input type="email" value={accountEmail} onChange={e=>setAccountEmail(e.target.value)} required autoComplete="email" placeholder="name@example.com"/></label>{!resetRequest&&<><label>رمز عبور<div style={{position:"relative"}}><input style={{paddingLeft:48}} type={showPassword?"text":"password"} value={accountPassword} onChange={e=>setAccountPassword(e.target.value)} required minLength={8} autoComplete={authMode==='login'?'current-password':'new-password'} placeholder={authMode==="login"?"رمز عبور خود را وارد کنید":"حداقل ۸ کاراکتر"}/><button type="button" aria-label={showPassword?"پنهان کردن رمز":"نمایش رمز"} onClick={()=>setShowPassword(v=>!v)} style={{position:"absolute",left:10,top:"50%",transform:"translateY(-50%)",background:"transparent",border:0,color:"#d9b65b",padding:6}}><Eye size={20}/></button></div></label>{authMode==="login"&&<button type="button" style={authTextLink} onClick={()=>{setResetRequest(true);setNotice("");setAuthDebug("")}}>رمز عبور را فراموش کرده‌اید؟</button>}</>}<button className="gold-button full-button" type="submit" disabled={authBusy}>{authBusy?'لطفاً صبر کنید…':resetRequest?'ارسال لینک بازیابی':authMode==='login'?<><LogIn size={17}/> ورود به حساب کاربری</>:<>ثبت‌نام و ساخت حساب</>}</button></form>{notice&&(notice==='با موفقیت از حساب کاربری خارج شدی.'?<div role="status" style={{padding:14,border:"1px solid #43845a",borderRadius:12,color:"#a7e4b7",background:"rgba(45,130,75,.12)"}}>{notice}</div>:isPositiveAuthNotice(notice)?<div role="status" style={{padding:14,border:'1px solid #8e793d',borderRadius:12,color:'#f0d58b',background:'rgba(180,150,60,.08)'}}>{notice}</div>:<div className="auth-inline-error" role="alert">{notice}</div>)}{!resetRequest&&authMode==='login'&&notice.startsWith('ایمیل شما هنوز تأیید نشده')&&<button type="button" style={authTextLink} disabled={authBusy} onClick={()=>void resendConfirmation()}>ارسال مجدد ایمیل تأیید</button>}{resetRequest?<button type="button" style={authTextLink} onClick={()=>{setResetRequest(false);setNotice('')}}>بازگشت به ورود</button>:<div style={{borderTop:'1px solid #393123',paddingTop:18,textAlign:'center',marginTop:8}}><span>{authMode==='login'?'هنوز حساب کاربری ندارید؟ ':'قبلاً حساب ساخته‌اید؟ '}</span><button type="button" style={authTextLink} onClick={()=>{setAuthMode(authMode==='login'?'register':'login');setNotice('');setAuthDebug('');setShowPassword(false)}}>{authMode==='login'?'ثبت‌نام کنید':'وارد شوید'}</button></div>}<p className="form-footnote"><ShieldCheck size={14}/> ورود امن به PLATO LAND</p></section></main></div>;
 if(tab==='rewards'&&profile.loggedIn&&userId){if(!REWARDS_PLAYER_PUBLIC_ENABLED)return <div className="app-shell"><main className="page inner-page narrow-page"><PublicSiteHeader current="account" showSlogan profileAvatar={avatar}/><section className="panel form-panel"><h1>باشگاه بازیکنان</h1><p role="status">پنل عمومی باشگاه تا تکمیل پذیرش و تأیید انتشار غیرفعال است.</p><button className="outline-button" type="button" onClick={()=>go('profile')}>بازگشت به حساب</button></section><PublicSiteFooter/></main></div>;return <div className="app-shell"><main className="page inner-page narrow-page"><PublicSiteHeader current="account" showSlogan profileAvatar={avatar}/><RewardsH19 key={userId} userId={userId} mode="player"/><PublicSiteFooter/></main></div>;}
 const shownTab=publicAccountEntry&&profile.loggedIn&&(tab==='login'||tab==='signup')?'profile':preview&&tab==='admin'?'home':tab;
 const sectionCategories={tournaments:'competitions',requests:'requests',results:'results',telegram:'telegram',players:'players',predictions:'predictions',content:'content',users:'users',tools:'tools',analytics:'analytics'} as const;
 const centralAdminCategory=adminSection==='telegram'&&import.meta.env.VITE_P06_PUBLICATION==='true'?undefined:sectionCategories[adminSection as keyof typeof sectionCategories];
  const adminSectionTitle=adminSectionLabel(adminSection);
  const adaptiveAdminEnabled=import.meta.env.VITE_P05_ADAPTIVE_ADMIN==='true';
  const adaptivePredictionEnabled=adaptiveAdminEnabled&&import.meta.env.VITE_P07_PREDICTIONS==='true';
  const centralAdminTools=canManage&&centralAdminCategory&&<div data-r26-legacy-category={centralAdminCategory}><React.Suspense fallback={<section className="panel form-panel" role="status">در حال آماده‌سازی ابزارهای مدیریت…</section>}><Series2SlidesManager key={centralAdminCategory} embedded category={centralAdminCategory}/></React.Suspense></div>;
 const registrationForm=<form className="panel form-panel" onSubmit={submitReg}>{!sessionLoggedIn&&<div className="info-note" role="note">برای ثبت‌نام در مسابقات، ابتدا وارد حساب کاربری خود شوید. <button type="button" className="text-button" onClick={()=>go('login')}>ورود به حساب کاربری</button></div>}{sessionLoggedIn&&!profileReady&&<div className="form-footnote" role="status">{authNotice||'در حال دریافت پروفایل…'} <button type="button" className="text-button" onClick={()=>void refreshProfile()}>تلاش دوباره</button></div>}{!tournamentPageId&&<label>انتخاب مسابقه<select required value={regTournament} onChange={e=>{const next=tournaments.find(t=>t.id===e.target.value);setRegTournament(e.target.value);setRegRules(false);setRegImage('');setRegImageFile(null);setRegTeamName('');setRegTeammates([]);setRegParticipation(next?.participation==='team'?'team':'individual')}}><option value="">انتخاب کن</option>{publishedTournaments.filter(t=>registrationAvailable(t)).map(t=><option key={t.id} value={t.id}>{t.title} — {t.series}</option>)}</select></label>}{selected&&<div className="rules-inline"><strong><ClipboardList size={17}/> قوانین {persianDisplayText(selected.title)}</strong><p>{persianDisplayText(selected.rules.trim())||'قوانین تکمیلی برای این مسابقه ثبت نشده است.'}</p></div>}{selected?.participation==='both'&&<label>نوع ثبت‌نام<select value={regParticipation} onChange={e=>{setRegParticipation(e.target.value as 'individual'|'team');setRegTeamName('');setRegTeammates([])}}><option value="individual">انفرادی</option><option value="team">تیمی</option></select></label>}<label>نام بازیکن اصلی<input required value={regName} onChange={e=>{registrationNameDirty.current=true;setRegName(e.target.value)}} maxLength={60}/></label><label>Plato ID بازیکن اصلی<input required value={regId} onChange={e=>{registrationPlatoIdDirty.current=true;setRegId(e.target.value)}} maxLength={80}/></label>{selected&&(selected.participation==='team'||(selected.participation==='both'&&regParticipation==='team'))&&<section className="builder-section"><h3>اطلاعات تیم</h3>{selected.teamEntry==='preformed'?<><label>نام تیم<input required value={regTeamName} onChange={e=>setRegTeamName(e.target.value)} maxLength={80} placeholder="نام گروه یا تیم"/></label><p className="form-footnote">این مسابقه {selected.teamSize} نفره است؛ بازیکن اصلی به‌همراه {Math.max(0,Number.parseInt(selected.teamSize,10)-1)} هم‌تیمی ثبت می‌شود.</p>{Array.from({length:Math.max(0,Math.min(49,Number.parseInt(selected.teamSize,10)-1)||0)},(_,i)=><div className="form-grid" key={i}><label>نام هم‌تیمی {i+1}<input required value={regTeammates[i]?.name||''} onChange={e=>setRegTeammates(old=>{const next=[...old];next[i]={...(next[i]||{name:'',platoId:''}),name:e.target.value};return next})} maxLength={60}/></label><label>Plato ID هم‌تیمی {i+1}<input required value={regTeammates[i]?.platoId||''} onChange={e=>setRegTeammates(old=>{const next=[...old];next[i]={...(next[i]||{name:'',platoId:''}),platoId:e.target.value};return next})} maxLength={80}/></label></div>)}</>:<div className="info-note"><Users size={16}/> اعضای تیم پس از ثبت‌نام توسط مدیر مسابقه تعیین می‌شوند؛ در این مرحله فقط اطلاعات سرگروه دریافت می‌شود.</div>}</section>}{selected?.requireProfileScreenshot===true&&<label className="file-label">تصویر کامل پروفایل Plato (الزامی)<input type="file" accept="image/*" onChange={e=>{const file=e.target.files?.[0]||null;setRegImage(file?.name||'');setRegImageFile(file)}} required/><small>مدیر این مسابقه بارگذاری تصویر خصوصی پروفایل Plato شامل آمار بردها و سطح بازیکن را الزامی کرده است؛ حداکثر ۸ مگابایت.</small></label>}<label className="check-row"><input type="checkbox" checked={regRules} onChange={e=>setRegRules(e.target.checked)} required/><span>{selected?.rules?.trim()?'قوانین همین مسابقه را خوانده‌ام و می‌پذیرم.':'اطلاعات ثبت‌نام را بررسی کرده‌ام؛ قوانین تکمیلی ثبت نشده است.'}</span></label>{sessionLoggedIn&&<button className="gold-button full-button" type="submit" disabled={authBusy||!profileReady||!selected}>{authBusy?"در حال ارسال…":"ارسال درخواست ثبت‌نام"} <ChevronLeft size={18}/></button>}<p className="form-footnote">پس از ارسال، وضعیت درخواست را از بخش مسابقات من پیگیری کن.</p></form>;
 if(tournamentPageId&&shownTab==='register')return <div className="app-shell"><PublicSiteHeader current="tournaments" profileAvatar={avatar}/><main><MaintenanceGate owner={canManage}/><PublicTournamentExperience key={tournamentPageId} tournamentId={tournamentPageId} registration={<><h2>ثبت‌نام مسابقه</h2>{notice&&<p role="status">{notice}</p>}{selected?registrationForm:<p role="status">در حال دریافت فرم ثبت‌نام…</p>}</>}/></main><PublicSiteFooter/></div>;
 return <div className="app-shell">
  {shownTab==='profile'?<PublicSiteHeader current="account" showSlogan profileAvatar={avatar} onManage={authenticated&&!roleLoading&&(canManage||role==='مدیر مسابقات')?()=>go('admin'):undefined}/>:<header className="site-header"><div className="header-inner"><div className="header-brand-stack"><Brand onClick={()=>go('home')}/>{sessionLoggedIn&&<button type="button" className="header-account" onClick={()=>go('profile')} aria-label={`پروفایل ${profile.name}`}>{avatar?<img src={avatar} alt=""/>:<span className="header-account-fallback"><User size={15}/></span>}<span>{profile.name||'بازیکن'}</span></button>}</div><nav className="desktop-nav">{nav.map(n=><button key={n[0]} className={tab===n[0]?'nav-link active':'nav-link'} onClick={()=>go(n[0])}>{n[1]}</button>)}</nav><div className="header-actions">{authenticated&&!roleLoading&&role==='مالک کل'&&<button className="admin-link" onClick={()=>go('admin')} title="ورود به پنل مالک"><ShieldCheck size={16}/> پنل مالک</button>}{authenticated&&!roleLoading&&role==='مدیر مسابقات'&&<button className="admin-link manager-link" onClick={()=>go('admin')} title="ورود به پنل مدیر مسابقه"><ClipboardList size={16}/> پنل مدیر مسابقه</button>}{sessionLoggedIn&&<NotificationBell key={userId} onOpenRegistrations={()=>go('profile')}/>}{sessionLoggedIn&&<button type="button" className="mobile-header-account" onClick={()=>go('profile')} aria-label="حساب کاربری">{avatar?<img src={avatar} alt=""/>:<User size={20} aria-hidden="true"/>}</button>}{sessionLoggedIn?<button className="gold-button small" onClick={()=>go('profile')}>حساب من <User size={16}/></button>:<><button className="outline-button header-auth-button" onClick={()=>go('login')}>ورود</button><button className="gold-button small" onClick={()=>go('signup')}>ثبت‌نام</button></>}<button type="button" className="mobile-menu-button" onClick={()=>setMobileMenu(v=>!v)} aria-label="منو" aria-expanded={mobileMenu} aria-controls="internal-site-navigation">{mobileMenu?<X size={20} aria-hidden="true"/>:<Menu size={20} aria-hidden="true"/>}<span>منو</span></button></div></div><nav id="internal-site-navigation" className="mobile-nav" aria-label="منوی اصلی" hidden={!mobileMenu}>{nav.map(n=><button key={n[0]} onClick={()=>go(n[0])}>{n[1]}</button>)}<button onClick={()=>go('about')}>درباره ما</button>{sessionLoggedIn?<button onClick={()=>go('profile')}>حساب بازیکن</button>:<><button onClick={()=>go('login')}>ورود</button><button onClick={()=>go('signup')}>ثبت‌نام</button></>}{(currentAdminRole==='owner'||currentAdminRole==='manager')&&<button onClick={()=>go('admin')}>پنل مدیریت</button>}</nav></header>}
  {preview&&<div className="preview-banner"><Eye size={16}/> پیش‌نمایش از دید بازیکن — حالت فقط مشاهده <button onClick={()=>{setPreview(false);go('admin')}}>بازگشت به مدیریت</button></div>}
  <main>
  <MaintenanceGate owner={canManage}/>
  {shownTab==='home'&&<div className="page">
   <section className="hero"><div className="hero-copy"><h1>بازی کن.<br/><span>رقابت کن.</span><br/>قهرمان شو.</h1><p className="hero-description">به دنیای PLATO LAND خوش آمدی؛ پلتفرمی برای مسابقات بازی‌های مختلف، با قوانین و ثبت‌نام اختصاصی هر تورنمنت.</p><div className="hero-actions"><button className="gold-button" onClick={()=>go('tournaments')}>مشاهده مسابقات <ChevronLeft size={18}/></button></div></div><div className="hero-art"><div className="art-orbit orbit-one"/><div className="art-orbit orbit-two"/><div className="art-glow"/><div className="crest"><Crown size={104}/><div className="crest-rule"/><span>PLATO LAND</span><small>GAME · COMPETE · WIN</small></div><span className="floating-star star-a">✦</span><span className="floating-star star-b">✧</span><span className="floating-star star-c">✦</span><div className="art-caption"><Trophy size={17}/><span>هر بازی، یک فرصت تازه</span></div></div></section>
   <NewsCenter featuredOnly/>
   {siteAnnouncement?.enabled&&announcementVideoUrl&&<section className="site-announcement-card" aria-label="اطلاعیه ویدیویی PLATO LAND"><div className="site-announcement-copy"><span className="section-kicker">اطلاعیه ویژه</span><h2>{siteAnnouncement.title}</h2><p>برای تماشای تیزر و اطلاع از جزئیات مسابقه، ویدیو را باز کن.</p><button type="button" className="gold-button" onClick={()=>setAnnouncementModalOpen(true)}><PlayCircle size={18}/> تماشای ویدیو</button></div><button type="button" className="site-announcement-preview" onClick={()=>setAnnouncementModalOpen(true)} aria-label="پخش ویدیوی اطلاعیه"><video src={announcementVideoUrl} preload="metadata" muted playsInline/><span><Play size={30}/></span></button></section>}
   {announcementModalOpen&&announcementVideoUrl&&<div className="announcement-modal-backdrop" role="presentation" onClick={()=>setAnnouncementModalOpen(false)}><section className="announcement-modal" role="dialog" aria-modal="true" aria-label={siteAnnouncement?.title||'ویدیوی اطلاع‌رسانی'} onClick={e=>e.stopPropagation()}><div className="announcement-modal-head"><strong>{siteAnnouncement?.title||'اطلاعیه PLATO LAND'}</strong><button type="button" onClick={()=>setAnnouncementModalOpen(false)} aria-label="بستن ویدیو"><X size={22}/></button></div><video src={announcementVideoUrl} controls autoPlay playsInline preload="metadata"/></section></div>}
   <section className="stats-strip"><div><span className="stat-icon"><Trophy/></span><span><strong>{active.length} مسابقه فعال</strong><small>مسابقات منتشرشده</small></span></div><div><span className="stat-icon"><Users/></span><span><strong>دیتابیس مشترک</strong><small>ثبت‌نام‌های واقعی</small></span></div><div><span className="stat-icon"><Medal/></span><span><strong>چندبازی</strong><small>تخته‌نرد، فوتبال و بیشتر</small></span></div></section>
   <section className="section-block"><div className="section-heading"><div><span className="section-kicker">وارد میدان شو</span><h2>مسابقات فعال</h2><p>فقط رقابت‌هایی که در حال برگزاری هستند در این بخش نمایش داده می‌شوند.</p></div><button className="text-link" onClick={()=>go('tournaments')}>همهٔ مسابقات <ChevronLeft size={17}/></button></div>{active.length?active.map(t=><TournamentCard key={t.id} t={t} register={()=>{setRegTournament(t.id);go('register')}} details={()=>setDetailsTournament(t)}/>):<div className="panel empty-state"><Trophy size={28}/><strong>مسابقات فعال</strong><span>به‌زودی شاهد رقابت‌های جدیدی خواهیم بود.</span></div>}</section>
   <RecentChampions/>
   <section className="bottom-cta"><div className="cta-icon"><Crown size={31}/></div><div><span className="section-kicker">نوبت توست</span><h2>به جامعهٔ PLATO LAND بپیوند</h2><p>مسابقه‌ات را پیدا کن، قوانین را بخوان و وارد رقابت شو.</p></div>{invite?<button className="gold-button" onClick={()=>window.open(invite,'_blank','noopener,noreferrer')}>عضویت در گروه PLATO LAND <ChevronLeft size={18}/></button>:canManage&&<button className="gold-button" onClick={()=>go('admin')}>تنظیم لینک گروه <ChevronLeft size={18}/></button>}</section>
   <section className="download-panel panel"><div><Download/><h2>دانلود رسمی Plato</h2><p>اپلیکیشن را از فروشگاه رسمی دستگاهت دریافت کن.</p></div><a className="outline-button" href="https://apps.apple.com/app/plato-games-to-play-together/id1054747306" target="_blank" rel="noreferrer">دانلود برای آیفون <ExternalLink size={15}/></a><a className="outline-button" href="https://play.google.com/store/apps/details?id=com.plato.android" target="_blank" rel="noreferrer">دانلود برای اندروید <ExternalLink size={15}/></a></section>
  </div>}
  {shownTab==='news'&&<div className="page inner-page"><NewsCenter owner={canManage}/></div>}
  {shownTab==='about'&&<SitePages slug="about" owner={canManage}/>}
  {shownTab==='guide'&&<SitePages slug="guide" owner={canManage}/>}
  {shownTab==='tournaments'&&<div className="page inner-page"><PageHeading title="مسابقات PLATO LAND" desc="ابتدا بازی موردنظر را انتخاب کن؛ سپس مسابقات همان بازی را ببین."/><GameCatalog selectedGame={selectedGame} onSelect={game=>{setSelectedGame(game);setCompetitionSection('active');setSearch('');}} activeCounts={Object.fromEntries(active.map(t=>[t.game,(active.filter(x=>x.game===t.game)).length]))}/>{selectedGame&&<><div className="search-box"><Search size={17}/><input value={search} onChange={e=>setSearch(e.target.value)} placeholder="جست‌وجوی نام مسابقه"/></div>{tournamentsError&&<div className="auth-inline-error" role="alert">{tournamentsError} <button type="button" className="outline-button" onClick={()=>setTournamentRefresh(value=>value+1)}>تلاش دوباره</button></div>}<div className="competition-section-cards" role="tablist" aria-label="دسته‌بندی مسابقات"><button type="button" role="tab" aria-selected={competitionSection==='active'} className={competitionSection==='active'?'active':''} onClick={()=>setCompetitionSection('active')}><Trophy size={22}/><strong>مسابقات فعال</strong><span>{activeForSelected.length.toLocaleString('fa-IR')}</span></button><button type="button" role="tab" aria-selected={competitionSection==='upcoming'} className={competitionSection==='upcoming'?'active':''} onClick={()=>setCompetitionSection('upcoming')}><Calendar size={22}/><strong>مسابقات آینده</strong><span>{upcomingForSelected.length.toLocaleString('fa-IR')}</span></button><button type="button" role="tab" aria-selected={competitionSection==='archive'} className={competitionSection==='archive'?'active':''} onClick={()=>setCompetitionSection('archive')}><Medal size={22}/><strong>آرشیو مسابقات پایان‌یافته</strong><span>{archiveForSelected.length.toLocaleString('fa-IR')}</span></button></div>{competitionSection==='active'&&<section className="section-block"><div className="section-heading"><div><span className="section-kicker">در جریان</span><h2>مسابقات فعال</h2></div></div>{tournamentsLoading&&!tournamentsLoaded?<div aria-busy="true" style={{minHeight:180}}/>:activeForSelected.length?activeForSelected.map(t=><TournamentCard key={t.id} t={t} register={()=>{setRegTournament(t.id);go('register')}} details={()=>setDetailsTournament(t)}/>):<div className="panel empty-state"><Trophy/><strong>مسابقه فعالی وجود ندارد</strong><span>به‌زودی شاهد رقابت‌های جدیدی خواهیم بود.</span></div>}</section>}{competitionSection==='upcoming'&&<section className="section-block"><div className="section-heading"><div><span className="section-kicker">به‌زودی</span><h2>مسابقات آینده و در حال ثبت‌نام</h2></div></div>{tournamentsLoading&&!tournamentsLoaded?<div aria-busy="true" style={{minHeight:180}}/>:upcomingForSelected.length?upcomingForSelected.map(t=><TournamentCard key={t.id} t={t} register={()=>{setRegTournament(t.id);go('register')}} details={()=>setDetailsTournament(t)}/>):<div className="panel empty-state"><Calendar/><strong>مسابقه آینده‌ای برای نمایش وجود ندارد</strong><span>برنامه مسابقات آینده پس از انتشار در این بخش قرار می‌گیرد.</span></div>}</section>}{competitionSection==='archive'&&<section className="section-block"><div className="section-heading"><div><span className="section-kicker">سوابق</span><h2>بایگانی مسابقات پایان‌یافته</h2></div><label className="archive-year-filter">سال شمسی<select value={archiveYear} onChange={e=>setArchiveYear(e.target.value)}><option value="all">همه سال‌ها</option>{archiveYears.map(year=><option key={year} value={year}>{year}</option>)}</select></label></div>{tournamentsLoading&&!tournamentsLoaded?<div aria-busy="true" style={{minHeight:180}}/>:archiveForSelected.length?archiveForSelected.map(t=><TournamentCard key={t.id} t={t} register={()=>{setRegTournament(t.id);go('register')}} details={()=>setDetailsTournament(t)}/>):<div className="panel empty-state"><Medal/><strong>هنوز مسابقه پایان‌یافته‌ای ثبت نشده است</strong></div>}</section>}</>}</div>}
  {shownTab==='register'&&<div className="page inner-page narrow-page"><PageHeading title="ثبت‌نام مسابقه" desc="قوانین مسابقه را بخوان و اطلاعات بازیکن یا اعضای تیم را وارد کن."/>{registrationForm}</div>}
  {shownTab==='profile'&&<div className="page inner-page narrow-page account-profile-page"><a className="public-back-link" href="/">بازگشت به صفحه اصلی ←</a><PageHeading title="حساب و پروفایل بازیکن" desc=""/><div className="profile-action-links"><ScannerAccountEntry userId={sessionResolved?userId:null}/>{REWARDS_PLAYER_PUBLIC_ENABLED&&<button type="button" className="gold-button" onClick={()=>go('rewards')}>باشگاه بازیکنان</button>}</div><form className="panel form-panel" onSubmit={saveProfile}><div className="profile-preview">{avatar?<img src={avatar} alt="عکس پروفایل"/>:<div className="player-avatar big"><User/></div>}<div><strong>{profile.loggedIn?profile.name:'پروفایل بازیکن'}</strong><span>{profile.loggedIn?profile.platoId:'هنوز وارد نشده‌ای'}</span></div></div><label>نام نمایشی<input value={accountName} readOnly/><small>نام نمایشی پس از ایجاد حساب فقط توسط مالک سایت قابل تغییر است.</small></label><label>Plato ID<input value={accountId} onChange={e=>setAccountId(e.target.value)} required maxLength={80}/></label><div className="profile-avatar-upload" aria-busy={avatarBusy}><label htmlFor="profile-avatar-input">عکس شخصی پروفایل</label><label className="profile-avatar-picker" htmlFor="profile-avatar-input"><span>{avatarBusy?'در حال پردازش…':'انتخاب عکس'}</span><input id="profile-avatar-input" type="file" accept={AVATAR_ACCEPT} onClick={e=>{e.currentTarget.value=''}} onChange={e=>{void uploadAvatar(e.currentTarget.files?.[0])}} disabled={avatarBusy||authBusy}/></label>{visibleAvatarFeedback&&<div className="profile-avatar-feedback" data-phase={visibleAvatarFeedback.phase}>{visibleAvatarFeedback.preview&&<img src={visibleAvatarFeedback.preview} alt="پیش‌نمایش عکس انتخاب‌شده"/>}<div className="profile-avatar-feedback-text"><bdi className="profile-avatar-file-name">{visibleAvatarFeedback.name}</bdi><p role={visibleAvatarFeedback.phase==='error'?'alert':'status'} aria-live={visibleAvatarFeedback.phase==='error'?'assertive':'polite'}>{visibleAvatarFeedback.message}</p></div></div>}<small>حداکثر ۱۰ مگابایت؛ عکس خودکار تا ۵۰۰ کیلوبایت فشرده و پس از تأیید ذخیره جایگزین می‌شود. نسخهٔ کوچک عکس برای کاربران واردشده در باشگاه و در کارت قهرمانان قابل مشاهده است.</small></div><button className="gold-button full-button" type="submit" disabled={authBusy||avatarBusy}><Save size={16}/> {authBusy?'در حال ذخیره…':'ذخیرهٔ پروفایل'}</button>{profile.loggedIn&&<button type="button" className="outline-button" onClick={logout}><LogOut size={16}/> خروج</button>}</form><PlayerTournamentHub key={userId||'no-account'}/></div>}
  {tab==='admin-users'&&!preview&&<div className="page inner-page"><PageHeading kicker="مدیریت سایت" title="کاربران سایت" desc="فهرست حساب‌های ساخته‌شده در PLATO LAND؛ مستقل از ثبت‌نام در مسابقات."/><div className="admin-tools"><button type="button" className="outline-button" onClick={()=>{go('admin');setAdminSection('users');const url=new URL(window.location.href);url.searchParams.set('section','users');window.history.replaceState({page:'admin',adminSection:'users'},'',url)}}><ChevronLeft size={16}/> بازگشت به پنل مدیریت</button><button type="button" className="outline-button" onClick={()=>setSiteUsersRefresh(v=>v+1)} disabled={siteUsersLoading||!!deletingSiteUser}><RefreshCw size={15}/> بروزرسانی فهرست</button></div>{!canManage?<div className="panel empty-state"><Lock/><strong>دسترسی مدیریت تأیید نشد</strong></div>:<section className="panel admin-panel site-users-panel"><div className="admin-toolbar"><div><h2>فهرست کاربران</h2><p>{siteUsersAvailable?siteUsers.length.toLocaleString('fa-IR')+' حساب ثبت‌شده':siteUsersError?'تعداد حساب‌ها در دسترس نیست':'در حال دریافت تعداد حساب‌ها…'}</p></div></div><div className="search-box"><Search size={17}/><input value={siteUserSearch} onChange={e=>setSiteUserSearch(e.target.value)} placeholder="جست‌وجوی نام، Plato ID یا ایمیل"/></div>{siteUsersError&&<p className="auth-inline-error" role="alert">{siteUsersError}</p>}{siteUsersAvailable&&siteUsersLoading&&<p role="status">در حال بروزرسانی فهرست…</p>}{!siteUsersAvailable?(siteUsersError?null:<p className="empty-state" role="status">در حال دریافت فهرست کاربران…</p>):visibleSiteUsers.filter((u:any)=>`${u.display_name||''} ${u.plato_id||''} ${u.email||''}`.toLowerCase().includes(siteUserSearch.toLowerCase())).length?visibleSiteUsers.filter((u:any)=>`${u.display_name||''} ${u.plato_id||''} ${u.email||''}`.toLowerCase().includes(siteUserSearch.toLowerCase())).map((u:any)=><div className="registration-row site-user-row" key={u.user_id}><div className="player-data"><strong>{u.display_name||'نام ثبت نشده'}</strong><span>Plato ID: {u.plato_id||'ثبت نشده'}</span><small>{u.email||'ایمیل در دسترس نیست'} · عضویت: {u.created_at?formatIranDate(u.created_at):'—'}</small></div><small className="site-user-last-seen">آخرین ورود: {u.last_sign_in_at?formatIranDateTime(u.last_sign_in_at):'هنوز ثبت نشده'}</small>{canManage&&<button type="button" className="reject-button site-user-delete" disabled={siteUsersLoading||!!siteUsersError||deletingSiteUser===u.user_id||!!deletingSiteUser} onClick={()=>void deleteSiteUser(u)}>{deletingSiteUser===u.user_id?'در حال حذف…':<><Trash2 size={14}/> حذف حساب</>}</button>}</div>):<p className="empty-state">کاربری با این مشخصات پیدا نشد.</p>}</section>}</div>}
  {tab==='admin'&&!preview&&<div className="page inner-page r26-owner-layout" data-r26-section={adminSection}>{!canManage&&<PageHeading kicker="مدیریت مسابقات" title={canManage?'پنل مالک':'پنل مدیر مسابقه'} desc={canManage?'مدیریت و کنترل بخش‌های سایت':'مدیریت فقط مسابقات واگذارشده به شما'}/>}{canManage&&adminSection!=='overview'&&<div className="admin-detail-toolbar" style={{position:'sticky',top:'clamp(64px, 8vh, 82px)',zIndex:9,display:'flex',flexWrap:'wrap',alignItems:'center',gap:12,margin:'0 0 18px',padding:12,border:'1px solid rgba(202,168,91,.28)',borderRadius:14,background:'rgba(17,18,20,.96)',boxShadow:'0 10px 24px rgba(0,0,0,.32)',backdropFilter:'blur(14px)'}}><button type="button" className="outline-button" onClick={returnToAdminDashboard}><ChevronLeft size={17}/> بازگشت به داشبورد</button><h1 style={{margin:0,color:'#f1d58e',fontSize:'clamp(16px, 2.4vw, 23px)',lineHeight:1.45}}>{adminSectionTitle}</h1></div>} {currentAdminRole==='denied'?<div className="panel form-panel auth-gate"><div className="auth-lock"><Lock size={34}/></div><h2>{roleLoading?'در حال بررسی نقش حساب…':'دسترسی مدیریت تأیید نشد'}</h2><p>{roleLoading?'در حال بررسی نقش شما در دیتابیس هستیم.':'این حساب مجوز مدیریت ندارد.'}</p></div>:<> {canManage?<>{adminSection==='overview'?<AdminR26Dashboard name={profile.name} onNavigate={navigateAdminSection} onPreview={()=>{setPreview(true);go('home')}} onExit={()=>{setPreview(false);setEditing('');go('profile')}} stats={[{label:'مسابقات منتشرشده',value:tournamentsLoaded&&!tournamentsError?tournaments.filter(t=>t.published).length:null},{label:'ثبت‌نام باز',value:tournamentsLoaded&&!tournamentsError?tournaments.filter(registrationAvailable).length:null},{label:'درخواست‌های ثبت‌نام',value:registrationCount},{label:'کاربران سایت',value:profileCount}]}/>:<AdminR26SectionLinks section={adminSection} onNavigate={navigateAdminSection} adaptiveAdminEnabled={adaptiveAdminEnabled}/>}</>:<nav className="admin-section-nav" aria-label="بخش‌های مجاز مدیریت مسابقه"><button type="button" className={adminSection==='requests'?'active':''} onClick={()=>navigateAdminSection('requests')}><ClipboardList size={17}/><span>درخواست‌ها</span></button><button type="button" className={adminSection==='schedule'?'active':''} onClick={()=>navigateAdminSection('schedule')}><CalendarClock size={17}/><span>برنامه و زمان‌بندی</span></button><button type="button" className={adminSection==='results'?'active':''} onClick={()=>navigateAdminSection('results')}><Trophy size={17}/><span>نتایج و جدول</span></button></nav>}{!canManage&&<div className="info-note"><ShieldCheck size={17}/> مدیر مسابقات اجازهٔ ساخت، ویرایش یا حذف مسابقه و تغییر تنظیمات سراسری را ندارد؛ دسترسی او به مسابقات واگذارشده محدود است و این محدودیت در پایگاه داده نیز اعمال می‌شود.</div>}
  {canManage&&adminSection==='tournaments'&&<div className="r26-module-stack">
    {adaptiveAdminEnabled&&<section className="panel admin-panel r26-primary-entry"><div className="r26-entry-title"><Trophy size={22}/><h2>مدیریت مسابقات</h2></div><a className="gold-button full-button" href="/adaptive-tournament-admin">ورود به مدیریت مسابقات جدید و جاری</a></section>}
    <AdminDisclosure title={adaptiveAdminEnabled?'آرشیو و ابزارهای قدیمی':'ابزارهای مسابقات'} defaultOpen={!adaptiveAdminEnabled} key="competition-archive">
      {adaptiveAdminEnabled&&<div className="r26-link-grid">{[['requests','ثبت‌نام و بازیکنان'],['schedule','زمان‌بندی'],['results','قرعه و نتایج']].map(([id,label])=><button type="button" className="outline-button" key={id} onClick={()=>navigateAdminSection(id)}>{label}</button>)}</div>}
      {centralAdminTools}
      {canManage&&adminSection==='tournaments'&&<div className="admin-layout">{canManage?<form className="panel form-panel" onSubmit={saveTournament}><div className="admin-toolbar"><div><h2>{editing?'ویرایش مسابقه':import.meta.env.VITE_P05_ADAPTIVE_ADMIN==='true'?'فرم قدیمی ساخت مسابقه':'ساخت مسابقهٔ جدید'}</h2><p>مسابقات از پایگاه دادهٔ مشترک بارگذاری و در همان‌جا ذخیره می‌شوند.</p></div><Plus size={22}/></div><label>نام بازی<input required value={form.game} onChange={e=>setForm({...form,game:e.target.value})} placeholder="مثلاً تخته‌نرد، فوتبال، منچ"/></label><label>عنوان مسابقه<input required value={form.title} onChange={e=>setForm({...form,title:e.target.value})}/></label><label>سری / دوره<input value={form.series} onChange={e=>setForm({...form,series:e.target.value})} placeholder="مثلاً سری اول"/></label><label>توضیحات<input value={form.description} onChange={e=>setForm({...form,description:e.target.value})}/></label>
  <section className="builder-section"><h3>نحوه شرکت در مسابقه</h3><p>برای هر مسابقه جداگانه انتخاب کن.</p><label>نوع شرکت<select value={form.participation} onChange={e=>setForm({...form,participation:e.target.value,capacityUnit:e.target.value==='team'?'teams':'players'})}><option value="individual">انفرادی</option><option value="team">تیمی</option><option value="both">انفرادی یا تیمی (انتخاب بازیکن)</option></select></label>{form.participation!=='individual'&&<><div className="form-grid"><label>تعداد اعضای هر تیم<input type="number" min="2" max="50" value={form.teamSize} onChange={e=>setForm({...form,teamSize:e.target.value})}/></label><label>روش تشکیل تیم<select value={form.teamEntry} onChange={e=>setForm({...form,teamEntry:e.target.value})}><option value="preformed">ثبت‌نام تیم آماده با سرگروه</option><option value="solo_assignment" disabled>ثبت‌نام انفرادی و تیم‌بندی توسط مدیر (به‌زودی)</option></select></label></div></>}</section>
  <label>قوانین کامل مسابقه<textarea required rows={5} value={form.rules} onChange={e=>setForm({...form,rules:e.target.value})}/></label><section className="builder-section"><h3>مدرک پروفایل Plato هنگام ثبت‌نام</h3><p>اگر این گزینه فعال باشد، بازیکن باید تصویر کامل پروفایل Plato را بارگذاری کند؛ در غیر این صورت فیلد تصویر در فرم ثبت‌نام نمایش داده نمی‌شود.</p><label className="check-row"><input type="checkbox" checked={form.requireProfileScreenshot} onChange={e=>setForm({...form,requireProfileScreenshot:e.target.checked})}/><span>بارگذاری تصویر پروفایل Plato برای این مسابقه الزامی باشد</span></label></section>
  <section className="builder-section"><h3>ساختار مراحل مسابقه</h3><label>فرمت مسابقات<select value={form.progression} onChange={e=>setForm({...form,progression:e.target.value,publicSeeding:e.target.value==='knockout_only'?false:form.publicSeeding})}><option value="groups_knockout">مرحله گروهی و سپس حذفی</option><option value="groups_only">فقط گروهی</option><option value="knockout_only">فقط حذفی</option></select></label>{form.progression!=='knockout_only'&&<label>تعداد صعودکنندگان از هر گروه<input type="number" min="1" max="32" value={form.qualifiersPerGroup} onChange={e=>setForm({...form,qualifiersPerGroup:e.target.value})}/></label>}</section>
  <section className={`builder-section ${form.progression==='knockout_only'?'builder-section-disabled':''}`}><h3>سیدبندی و قرعه‌کشی</h3>{form.progression==='knockout_only'&&<p className="seeding-disabled-note">در مسابقهٔ حذفی، سیدبندی انجام نمی‌شود؛ تعیین حریف‌ها فقط از طریق قرعه‌کشی خواهد بود.</p>}<fieldset className="seeding-controls" disabled={form.progression==='knockout_only'}><label>معیار اصلی سیدبندی<select value={form.seedingMetric} onChange={e=>setForm({...form,seedingMetric:e.target.value})}><option value="wins">تعداد برد</option><option value="win_rate">درصد برد</option><option value="level">سطح بازیکن</option><option value="rating">امتیاز یا ریتینگ</option><option value="points">امتیاز مسابقات</option><option value="manual">رتبه‌بندی دستی توسط مدیر</option></select></label><label>ترتیب رتبه‌بندی<select value={form.seedingOrder} onChange={e=>setForm({...form,seedingOrder:e.target.value})}><option value="desc">از بیشترین به کمترین</option><option value="asc">از کمترین به بیشترین</option></select></label><label>معیارهای بعدی برای تساوی (هر مورد در یک خط)<textarea rows={3} value={form.tieBreakers} onChange={e=>setForm({...form,tieBreakers:e.target.value})} placeholder="مثلاً تعداد برد، سطح بازیکن، نتیجه رودررو"/></label></fieldset></section>
  <section className="builder-section"><h3>نمایش عمومی اطلاعات مسابقه</h3><p>مشخص کن بازیکنان کدام خروجی‌ها را ببینند.</p><label className="check-row"><input type="checkbox" checked={form.progression!=='knockout_only'&&form.publicSeeding} disabled={form.progression==='knockout_only'} onChange={e=>setForm({...form,publicSeeding:e.target.checked})}/><span>نمایش سیدبندی و سبدها</span></label><label className="check-row"><input type="checkbox" checked={form.publicDraw} onChange={e=>setForm({...form,publicDraw:e.target.checked})}/><span>نمایش قرعه‌کشی و گروه‌بندی</span></label><label className="check-row"><input type="checkbox" checked={form.publicTables} onChange={e=>setForm({...form,publicTables:e.target.checked})}/><span>نمایش جدول و نتایج گروهی</span></label><label className="check-row"><input type="checkbox" checked={form.publicBracket} onChange={e=>setForm({...form,publicBracket:e.target.checked})}/><span>نمایش نمودار مرحله حذفی</span></label></section>
  <div className="form-grid"><label>ظرفیت (خالی = نامحدود)<input type="number" min="1" value={form.capacity} onChange={e=>setForm({...form,capacity:e.target.value})}/></label><label>واحد ظرفیت<select value={form.capacityUnit} onChange={e=>setForm({...form,capacityUnit:e.target.value})}><option value="players">بازیکن</option><option value="teams">تیم</option></select></label></div><label className="check-row"><input type="checkbox" checked={form.reserveEnabled} onChange={e=>setForm({...form,reserveEnabled:e.target.checked})}/><span>فعال‌سازی صف ذخیره برای همین مسابقه</span></label>{form.reserveEnabled&&<label>بستن ثبت‌نام ذخیره چند روز پیش از شروع؟<input type="number" min="0" max="30" value={form.reserveCloseDaysBefore} onChange={e=>setForm({...form,reserveCloseDaysBefore:e.target.value})}/><small>۰ یعنی تا زمان شروع مسابقه؛ ۱ یعنی یک روز قبل. این تنظیم فقط برای همین مسابقه است.</small></label>}<label>جوایز<input value={form.prize} onChange={e=>setForm({...form,prize:e.target.value})}/></label><label>تاریخ شروع مسابقه (شمسی)<JalaliDateInput value={form.date} onChange={date=>setForm({...form,date})}/></label><label>ساعت شروع مسابقه (ایران)<input type="time" dir="ltr" style={{width:'100%',minWidth:0,maxWidth:'100%',boxSizing:'border-box',fontSize:16}} value={form.startTime} onChange={e=>setForm({...form,startTime:e.target.value})}/></label>
<label>شروع ثبت‌نام (تاریخ شمسی)<input type="text" dir="ltr" inputMode="text" placeholder="۱۴۰۵/۰۸/۱۰" value={form.registrationStartDateInput} onChange={e=>setForm({...form,registrationStartDateInput:e.target.value})}/></label><label>ساعت شروع ثبت‌نام (ایران)<input type="time" dir="ltr" style={{width:'100%',minWidth:0,maxWidth:'100%',boxSizing:'border-box',fontSize:16}} value={form.registrationStartTimeInput} onChange={e=>setForm({...form,registrationStartTimeInput:e.target.value})}/></label>
<label>پایان ثبت‌نام (تاریخ شمسی)<input type="text" dir="ltr" inputMode="text" placeholder="۱۴۰۵/۰۸/۱۵" value={form.registrationEndDateInput} onChange={e=>setForm({...form,registrationEndDateInput:e.target.value})}/></label><label>ساعت پایان ثبت‌نام (ایران)<input type="time" dir="ltr" style={{width:'100%',minWidth:0,maxWidth:'100%',boxSizing:'border-box',fontSize:16}} value={form.registrationEndTimeInput} onChange={e=>setForm({...form,registrationEndTimeInput:e.target.value})}/></label><label className="check-row"><input type="checkbox" checked={form.registrationEnabled} onChange={e=>setForm({...form,registrationEnabled:e.target.checked})}/><span>باز بودن ثبت‌نام (طبق زمان‌بندی تعیین‌شده)</span></label><label>وضعیت مسابقه<select value={form.status} onChange={e=>setForm({...form,status:e.target.value as Status})}><option>پیش‌نویس</option><option value="بسته">آینده</option><option>در حال برگزاری</option><option>پایان‌یافته</option><option>لغو شده</option></select></label><label className="check-row"><input type="checkbox" checked={form.published} onChange={e=>setForm({...form,published:e.target.checked})}/><span>انتشار برای بازیکنان</span></label><button className="gold-button full-button" type="submit"><Save size={16}/>{editing?'ذخیرهٔ ویرایش':'ایجاد مسابقه'}</button>{editing&&<button type="button" className="outline-button" onClick={()=>{setEditing('');setForm(blankTournament())}}>لغو ویرایش</button>}</form>:<div className="panel form-panel"><div className="auth-lock"><Lock size={30}/></div><h2>دسترسی مالک لازم است</h2><p>مدیر مسابقات اجازهٔ ایجاد یا ویرایش یا حذف مسابقه و تغییر تنظیمات حیاتی را ندارد. این بخش فقط برای مالک کل نمایش داده می‌شود.</p></div>}
  <section className="panel admin-panel"><div className="admin-toolbar"><div><h2>مسابقات تعریف‌شده</h2><p>{tournaments.length} مسابقه · {tournaments.filter(t=>t.published).length} منتشرشده</p></div></div>{tournaments.length?tournaments.map(t=><div className="admin-tournament" key={t.id}><div><strong>{t.title}</strong><span>{t.game} · {t.series} · {t.status==='بسته'?'آینده':t.status} · {registrationAvailable(t)?'ثبت‌نام باز':'ثبت‌نام بسته'}</span><small>{t.published?'منتشرشده':'پیش‌نویس'}</small></div>{t.platformSettings?.p05_managed===true?<a className="outline-button" href={import.meta.env.VITE_P05_ADAPTIVE_ADMIN==='true'?'/adaptive-tournament-admin':'https://platoland.ir/adaptive-tournament-admin'}>مدیریت در موتور جامع</a>:<div className="admin-actions"><button disabled={!canManage} onClick={()=>editTournament(t)}><Pencil size={14}/> ویرایش</button><button disabled={!canManage} className="danger-action" onClick={()=>deleteTournament(t.id)}><Trash2 size={14}/> حذف</button><button disabled={!canManage} onClick={()=>togglePublish(t.id)}>{t.published?'لغو انتشار':'انتشار'}</button></div>}</div>):<div className="empty-state"><Trophy/><strong>فهرست مسابقات خالی است</strong></div>}
  <CompetitionVisuals tournaments={tournaments.filter(t=>import.meta.env.VITE_P05_ADAPTIVE_ADMIN!=='true'||t.platformSettings?.p05_managed!==true)} registrations={registrations} registrationAvailable={registrationAvailable} registrationClosed={t=>t.published&&t.status==='بسته'&&(!t.registrationEnabled||!!t.registrationEndsAt&&Date.parse(t.registrationEndsAt)<=Date.now())}/></section></div>}
    </AdminDisclosure>
  </div>}
  {canManage&&adminSection!=='tournaments'&&adminSection!=='predictions'&&adminSection!=='content'&&centralAdminTools}
  {import.meta.env.VITE_P06_PUBLICATION==='true'&&canManage&&adminSection==='telegram'&&<React.Suspense fallback={<p role="status">در حال آماده‌سازی مرکز تلگرام…</p>}><TelegramCenter/></React.Suspense>}

  {canManage&&adminSection==='rewards'&&userId&&<div data-admin-module="rewards"><RewardsH19 key={userId} userId={userId}/></div>}
  {canManage&&adminSection==='prize-center'&&userId&&<div data-admin-module="prize-center"><RewardsPrizeCenter key={userId}/></div>}
  {canManage&&adminSection==='temporary'&&<div data-admin-module="temporary"><React.Suspense fallback={<section className="panel form-panel" role="status">در حال آماده‌سازی مسیر پشتیبان…</section>}><Series2SlidesManager embedded/></React.Suspense></div>}
  {canManage&&adminSection==='news'&&<div data-admin-module="news"><NewsCenter owner={true}/></div>}{canManage&&adminSection==='pages'&&<div data-admin-module="pages"><div className="site-pages-admin-grid"><SitePages slug="about" owner={true}/><SitePages slug="guide" owner={true}/></div></div>}{canManage&&adminSection==='games'&&<div data-admin-module="games"><GameCatalog owner showEditor/></div>}{canManage&&adminSection==='workspace'&&<div data-admin-module="workspace"><OwnerWorkspace/></div>}{canManage&&adminSection==='exports'&&<div data-admin-module="exports"><OwnerExports/></div>}{canManage&&adminSection==='maintenance'&&<div data-admin-module="maintenance"><MaintenanceManager/></div>}{canManage&&adminSection==='audit'&&<div data-admin-module="audit"><OwnerAuditLog/></div>}{canManage&&adminSection==='health'&&<div data-admin-module="health"><OwnerSiteHealth/></div>}{canManage&&adminSection==='help'&&<div data-admin-module="help"><OwnerHelpCenter/></div>}{canManage&&adminSection==='bulk'&&<div data-admin-module="bulk"><OwnerBulkOperations legacyOnly={import.meta.env.VITE_P05_ADAPTIVE_ADMIN==='true'}/></div>}{canManage&&adminSection==='content'&&<div data-admin-module="content"><section className="panel admin-panel announcement-admin"><div className="admin-toolbar"><div><span className="section-kicker">مدیریت محتوای صفحهٔ اصلی</span><h2>ویدیوی اطلاع‌رسانی مسابقه</h2><p>ویدیو فقط پس از ورود کاربران در صفحهٔ اصلی نمایش داده می‌شود.</p></div><Video size={23}/></div><form className="form-panel announcement-form" onSubmit={saveSiteAnnouncement}><label>عنوان ویدیو<input value={announcementTitle} onChange={e=>setAnnouncementTitle(e.target.value)} maxLength={120} required placeholder="مثلاً لیگ جدید PLATO LAND به‌زودی"/></label><label className="file-label">انتخاب فایل ویدیو<input id="site-announcement-video" type="file" accept="video/mp4,video/webm,video/quicktime" onChange={e=>setAnnouncementFile(e.target.files?.[0]||null)}/><small>MP4، WebM یا MOV · حداکثر ۵۰ مگابایت{announcementFile?(' · '+announcementFile.name+' · '+(announcementFile.size/1024/1024).toFixed(1)+' مگابایت'):''}</small></label>{siteAnnouncement?.video_path&&<p className="form-footnote">ویدیوی فعلی {announcementEnabled?'فعال است':'غیرفعال است'}. برای جایگزینی، فایل جدید انتخاب کن؛ فایل قبلی پس از ذخیره جایگزین می‌شود.</p>}<label className="check-row"><input type="checkbox" checked={announcementEnabled} onChange={e=>setAnnouncementEnabled(e.target.checked)}/><span>نمایش ویدیو در صفحهٔ اول کاربران</span></label>{announcementError&&<p className="auth-inline-error" role="alert">{announcementError}</p>}<button className="gold-button full-button" type="submit" disabled={announcementBusy}>{announcementBusy?'در حال ذخیره و آپلود…':<><Save size={16}/> ذخیره و انتشار ویدیو</>}</button>{siteAnnouncement?.video_path&&<button className="outline-button full-button" type="button" disabled={announcementBusy} onClick={()=>void deleteSiteAnnouncement()}><Trash2 size={15}/> حذف ویدیو از صفحهٔ اصلی</button>}</form></section></div>}
  
  {canManage&&adminSection==='users'&&<button type="button" className="panel admin-panel site-users-entry" onClick={()=>go('admin-users')}><span className="site-users-entry-icon"><Users size={22}/></span><span className="site-users-entry-copy"><strong>کاربران سایت</strong><small>مشاهدهٔ فهرست حساب‌ها، نام‌ها و Plato ID کاربران</small></span><span className="site-users-entry-count">مشاهدهٔ فهرست</span><ChevronLeft size={19}/></button>}{canManage&&adminSection==='managers'&&<section className="panel admin-panel"><div className="admin-toolbar"><div><h2>مدیران اختصاصی مسابقه</h2><p>برای هر مسابقه، مدیران مجاز را از فهرست کاربران سایت انتخاب کن. این دسترسی فقط به همان مسابقه محدود است.</p></div><ShieldCheck size={22}/></div><label>انتخاب مسابقه<select value={managerTournamentId} onChange={e=>setManagerTournamentId(e.target.value)}><option value="">یک مسابقه انتخاب کن</option>{tournaments.map(t=><option key={t.id} value={t.id}>{t.title} — {t.series||t.game}</option>)}</select></label>{managerTournamentId&&<>{managerBusy?<p>در حال دریافت کاربران و دسترسی‌ها…</p>:<><div className="settings-section"><strong>کاربران سایت</strong>{managerUsers.length?managerUsers.map((u:any)=>{
 const selected=managerAssignments.some((a:any)=>a.user_id===u.user_id);
 const permissionOptions=[['registrations','ثبت‌نام و مدارک'],['groups','گروه‌بندی و قرعه‌کشی'],['schedule','برنامه و زمان‌بندی'],['results','ثبت و مدیریت نتایج'],['registration_remove','حذف بازیکن از همین مسابقه']];
 return <div className="manager-assignment-card" key={u.user_id}>
  <label className="check-row"><input type="checkbox" checked={selected} onChange={e=>{
   if(e.target.checked){
    if(managerAssignments.length>=2){setManagerError('برای هر مسابقه حداکثر دو مدیر می‌توان تعیین کرد.');return;}
    setManagerError('');
    setManagerAssignments(old=>[...old,{user_id:u.user_id,permissions_configured:true}]);
    setManagerPermissions(old=>({...old,[u.user_id]:old[u.user_id]||['registrations','groups','schedule','results']}));
   }else{setManagerAssignments(old=>old.filter((a:any)=>a.user_id!==u.user_id));}
  }}/><span>{u.display_name||'بدون نام'} · {u.plato_id||'بدون Plato ID'} · {u.email||'بدون ایمیل'}</span></label>
  {selected&&<div className="manager-permission-options"><small>دسترسی‌های این مدیر در همین مسابقه</small>{permissionOptions.map(([key,label])=><label className="check-row permission-row" key={key}><input type="checkbox" checked={(managerPermissions[u.user_id]||[]).includes(key)} disabled={key==='registration_remove'&&!(managerPermissions[u.user_id]||[]).includes('registrations')} onChange={e=>setManagerPermissions(old=>({...old,[u.user_id]:e.target.checked?[...(old[u.user_id]||[]),key]:(old[u.user_id]||[]).filter((x:string)=>x!==key&&(key!=='registrations'||x!=='registration_remove'))}))}/><span>{label}</span></label>)}</div>}
 </div>;
}):<p>کاربری برای انتخاب پیدا نشد.</p>}</div><button type="button" className="gold-button full-button" disabled={managerBusy} onClick={()=>void saveTournamentManagers()}><Save size={16}/> ذخیره مدیران این مسابقه ({managerAssignments.length})</button></>}</>}{managerError&&<p className="auth-inline-error" role="alert">{managerError}</p>}</section>}
  {canManage&&adminSection==='predictions'&&<div className="r26-module-stack">{adaptivePredictionEnabled?<><section className="panel admin-panel r26-primary-entry"><div className="r26-entry-title"><Sparkles size={22}/><h2>پیش‌بینی مسابقات</h2></div><a className="gold-button full-button" href="/adaptive-tournament-admin?from=predictions">پیش‌بینی مسابقات موتور جامع</a></section><AdminDisclosure title="پیش‌بینی‌های قدیمی">{centralAdminTools}</AdminDisclosure></>:centralAdminTools}</div>}
  {canManage&&adminSection==='content'&&<AdminDisclosure title="رسانه و پوستر مسابقات قبلی">{centralAdminTools}</AdminDisclosure>}
  {import.meta.env.VITE_P05_ADAPTIVE_ADMIN==='true'&&authenticated&&!roleLoading&&!canManage&&role==='مدیر مسابقات'&&<p><a className="outline-button" href="/adaptive-tournament-admin?from=requests">مدیریت مسابقات جدید</a></p>}
{authenticated&&!roleLoading&&(canManage||role==='مدیر مسابقات')&&adminSection==='requests'&&<div data-admin-module="requests"><TournamentManagerDashboard owner={canManage} legacyOnly={import.meta.env.VITE_P05_ADAPTIVE_ADMIN==='true'}/></div>}
  {authenticated&&!roleLoading&&(canManage||role==='مدیر مسابقات')&&adminSection==='schedule'&&<div data-admin-module="schedule"><TournamentManagerOperations section="schedule" owner={canManage} legacyOnly={import.meta.env.VITE_P05_ADAPTIVE_ADMIN==='true'}/></div>}
  {authenticated&&!roleLoading&&(canManage||role==='مدیر مسابقات')&&adminSection==='results'&&<div data-admin-module="results"><TournamentManagerOperations section="results" owner={canManage} legacyOnly={import.meta.env.VITE_P05_ADAPTIVE_ADMIN==='true'}/><TournamentKnockoutManager legacyOnly={import.meta.env.VITE_P05_ADAPTIVE_ADMIN==='true'} active={adminSection==='results'} registrationRevision={JSON.stringify(tournaments.map(t=>[t.id,t.published,t.status,t.registrationEnabled,t.registrationEndsAt]))}/></div>}

  {canManage&&adminSection==='players'&&<AdminDisclosure title="محرومیت‌های مسیر قبلی"><div data-admin-module="players"><div className="settings-section ban-management"><h2>محرومیت‌های ثبت‌نام عمومی سایت (مسیر قبلی)</h2><p className="form-footnote">محرومیت‌ها در پایگاه داده ذخیره می‌شوند و هنگام ثبت‌نام، Plato ID تمام اعضای تیم نیز بررسی می‌شود؛ فقط مالک سایت به این فهرست دسترسی دارد.</p><form className="form-panel" onSubmit={async e=>{e.preventDefault();const id=banId.trim();const reason=banReason.trim();if(!id||!reason){setNotice('Plato ID و دلیل محرومیت الزامی است.');return}if(!isValidPlatoId(id)){setNotice('Plato ID باید فقط با حروف انگلیسی، عدد، خط تیره یا زیرخط وارد شود.');return}if(banEnd&&banEnd<banStart){setNotice('تاریخ پایان نمی‌تواند قبل از تاریخ شروع باشد.');return}if(banScope==='selected'&&!banTournament){setNotice('برای محرومیت محدود، مسابقه را انتخاب کن.');return}try{const {data:{user},error:userError}=await supabase!.auth.getUser();if(userError)throw userError;if(!user)throw new Error('نشست مالک معتبر نیست.');const {data,error}=await supabase!.from('player_bans').insert({plato_id:id,reason,starts_at:iranDateBoundary(banStart,'00:00:00'),ends_at:banEnd?iranDateBoundary(banEnd,'23:59:59'):null,active:true,tournament_id:banScope==='all'?null:banTournament,created_by:user.id}).select('id,plato_id,reason,starts_at,ends_at,active,tournament_id').single();if(error)throw error;setBans(old=>[{id:data.id,platoId:data.plato_id,reason:data.reason,startDate:iranDateInputValue(data.starts_at),endDate:data.ends_at?iranDateInputValue(data.ends_at):'',scope:data.tournament_id?'selected':'all',tournamentIds:data.tournament_id?[data.tournament_id]:[]},...old]);setBanId('');setBanReason('');setBanEnd('');setNotice('محرومیت در پایگاه داده ذخیره شد و برای تمام اعضای تیم نیز بررسی می‌شود.');}catch(err:any){setNotice('ذخیره محرومیت ناموفق بود: '+(err?.message||'خطای ناشناخته'));}}}><label>Plato ID بازیکن<input value={banId} onChange={e=>setBanId(e.target.value)} placeholder="مثلاً Player123" required/></label><label>دلیل محرومیت<input value={banReason} onChange={e=>setBanReason(e.target.value)} placeholder="مثلاً انصراف پس از شروع مسابقات" required/></label><div className="form-grid"><label>شروع محرومیت<JalaliDateInput value={banStart} onChange={setBanStart} required/></label><label>پایان محرومیت (اختیاری)<JalaliDateInput value={banEnd} onChange={setBanEnd}/></label></div><label>محدوده محرومیت<select value={banScope} onChange={e=>setBanScope(e.target.value)}><option value="all">تمام مسابقات</option><option value="selected">فقط مسابقهٔ انتخاب‌شده در فرم ثبت‌نام</option></select></label>{banScope==='selected'&&<label>مسابقهٔ مشمول محرومیت<select value={banTournament} onChange={e=>setBanTournament(e.target.value)} required><option value="">انتخاب مسابقه</option>{tournaments.map(t=><option key={t.id} value={t.id}>{t.title}</option>)}</select></label>}<button className="gold-button full-button" type="submit">افزودن به فهرست محرومیت</button></form>{bans.length===0?<p className="empty-state">هنوز محرومیتی ثبت نشده است.</p>:bans.map(b=><div className="registration-row" key={b.id}><div className="player-data"><strong>{b.platoId}</strong><span>{b.reason}</span><small>{b.startDate?formatIranDate(b.startDate):'—'} تا {b.endDate?formatIranDate(b.endDate):'بدون تاریخ پایان'} · {b.scope==='all'?'تمام مسابقات':'محدودهٔ انتخابی'}</small></div><button className="outline-button" type="button" onClick={async()=>{try{const {error}=await supabase!.from('player_bans').delete().eq('id',b.id);if(error)throw error;setBans(old=>old.filter(x=>x.id!==b.id));setNotice('محرومیت از پایگاه داده حذف شد.');}catch(err:any){setNotice('حذف محرومیت ناموفق بود: '+(err?.message||'خطای ناشناخته'));}}}>لغو محرومیت</button></div>)}</div></div></AdminDisclosure>}
  {canManage&&adminSection==='tools'&&<div data-admin-module="tools"><div className="settings-section"><h2><Settings size={18}/> تنظیمات سایت</h2><label>لینک دعوت گروه PLATO LAND<input value={invite} onChange={e=>setInvite(e.target.value)} placeholder="لینک دعوت معتبر Plato را وارد کن"/></label><p className="form-footnote">لینک دعوت در پایگاه داده مشترک ذخیره می‌شود و در همهٔ دستگاه‌ها نمایش داده خواهد شد.</p><button type="button" className="gold-button" onClick={()=>void saveGroupInvite()} disabled={inviteSaving}>{inviteSaving?'در حال ذخیره…':'ذخیره لینک دعوت'}</button></div></div>}
  {(!canManage||adminSection!=='overview')&&<button className="outline-button" onClick={()=>{setPreview(false);setEditing('');go('profile')}}><LogOut size={16}/> خروج از مدیریت</button>}</>}</div>}
  </main>{detailsTournament&&<TournamentDetails t={detailsTournament} onClose={()=>setDetailsTournament(null)} onRegister={()=>{setRegTournament(detailsTournament.id);setDetailsTournament(null);go("register");}}/>}{shownTab==='profile'?<PublicSiteFooter/>:<footer className="site-footer"><div className="footer-main"><Brand onClick={()=>go('home')}/><p>جایی برای بازی، رقابت و ساختن داستان‌های قهرمانی.</p><div className="footer-links">{nav.map(n=><button key={n[0]} onClick={()=>go(n[0])}>{n[1]}</button>)}<button onClick={()=>go('about')}>درباره ما</button></div></div><div className="footer-bottom"><span>© 2026 PLATO LAND. تمامی حقوق محفوظ است.</span></div></footer>}{notice&&<div className="toast" role="status">{notice}<button onClick={()=>setNotice('')}><X size={15}/></button></div>}
 </div>
}
function PageHeading({title,desc,kicker}:{title:string;desc:string;kicker?:string}){return <div className="page-heading">{kicker&&<span className="section-kicker">{kicker}</span>}<h1>{title}</h1><p>{desc}</p></div>}
function TournamentDetails({t,onClose,onRegister}:{t:Tournament;onClose:()=>void;onRegister:()=>void}){
 const [section,setSection]=useState<'overview'|'rules'|'schedule'|'participants'|'results'>('overview');
 return <div className="tournament-details-backdrop" role="presentation" onClick={onClose}><section className="tournament-details-modal" role="dialog" aria-modal="true" aria-label={'جزئیات مسابقه '+persianDisplayText(t.title)} onClick={e=>e.stopPropagation()}>
  <div className="tournament-details-head"><div><span className="section-kicker">{t.game} · {publicTournamentStatus(t)}</span><h2>{persianDisplayText(t.title)}</h2>{t.series&&<small>{t.series}</small>}</div><button type="button" className="icon-button" onClick={onClose} aria-label="بستن"><X size={22}/></button></div>
  <div className="tournament-details-facts"><div><span>ظرفیت</span><strong>{t.capacity||'اعلام نشده'} {t.capacityUnit==='teams'?'تیم':'بازیکن'}</strong></div><div><span>جایزه</span><strong>{persianDisplayText(t.prize||'')||'اعلام نشده'}</strong></div><div><span>تاریخ شروع</span><strong>{t.startsAt?formatIranDateTime(t.startsAt):t.date?formatIranDate(t.date):'اعلام نشده'}</strong></div></div>
  <div className="tournament-details-tabs" role="tablist"><button type="button" role="tab" aria-selected={section==='overview'} className={section==='overview'?'active':''} onClick={()=>setSection('overview')}>معرفی مسابقه</button><button type="button" role="tab" aria-selected={section==='rules'} className={section==='rules'?'active':''} onClick={()=>setSection('rules')}>قوانین</button><button type="button" role="tab" aria-selected={section==='schedule'} className={section==='schedule'?'active':''} onClick={()=>setSection('schedule')}>زمان‌بندی</button><button type="button" role="tab" aria-selected={section==='participants'} className={section==='participants'?'active':''} onClick={()=>setSection('participants')}>شرکت‌کنندگان</button><button type="button" role="tab" aria-selected={section==='results'} className={section==='results'?'active':''} onClick={()=>setSection('results')}>نتایج و مرحلهٔ حذفی</button></div>
  <div className="tournament-details-content">{section==='overview'?<><h3>درباره مسابقه</h3><p>{persianDisplayText(t.description||'')||'توضیحات تکمیلی این مسابقه هنوز اعلام نشده است.'}</p><p>نوع رقابت: {t.participation==='team'?'تیمی':'انفرادی'}</p></>:section==='rules'?<><h3>قوانین مسابقه</h3><p className="tournament-detail-rules">{persianDisplayText(t.rules||'')||'قوانین این مسابقه هنوز ثبت نشده است.'}</p></>:section==='schedule'?<><h3>زمان‌بندی مسابقه</h3>{t.registrationStartsAt&&<p>شروع ثبت‌نام: {formatIranDateTime(t.registrationStartsAt)}</p>}{t.registrationEndsAt&&<p>پایان ثبت‌نام: {formatIranDateTime(t.registrationEndsAt)}</p>}{t.startsAt?<p>شروع مسابقه: {formatIranDateTime(t.startsAt)}</p>:t.date?<p>تاریخ مسابقه: {formatIranDate(t.date)}</p>:null}{!t.registrationStartsAt&&!t.registrationEndsAt&&!t.startsAt&&!t.date&&<p>برنامه زمان‌بندی هنوز اعلام نشده است.</p>}</>:section==='participants'?<PublicParticipants tournamentId={t.id} capacityUnit={t.capacityUnit}/>:section==='results'?<><PublicResults tournamentId={t.id}/>{t.publicBracket&&<PublicTournamentKnockout tournamentId={t.id} title={persianDisplayText(t.title)}/>}</>:null}</div>
  <div className="tournament-details-actions"><button type="button" className="outline-button" onClick={onClose}>بستن</button><button type="button" className="gold-button" disabled={!registrationAvailable(t)} onClick={onRegister}>{registrationAvailable(t)?'ثبت‌نام در مسابقه':'ثبت‌نام در حال حاضر بسته است'}</button></div>
 </section></div>;
}
function TournamentCard({t,register,details}:{t:Tournament;register:()=>void;details:()=>void}){
 const [registeredCount,setRegisteredCount]=useState<number|null>(null);
 useEffect(()=>{setRegisteredCount(null);if(!supabase)return;let alive=true;const loadCount=async()=>{const {data,error}=await supabase!.from('registrations').select('slot_count').eq('tournament_id',t.id).in('status',['approved','registered']).eq('is_reserve',false);if(!alive)return;if(!error)setRegisteredCount((data||[]).reduce((sum:any,row:any)=>sum+Math.max(1,Number(row.slot_count)||1),0));};void loadCount();const channel=supabase.channel('tournament-count-'+t.id).on('postgres_changes',{event:'*',schema:'public',table:'registrations',filter:'tournament_id=eq.'+t.id},()=>void loadCount()).subscribe();return()=>{alive=false;void supabase?.removeChannel(channel);};},[t.id]);
 return <article className="tournament-card"><div className="tournament-art"><div className="tournament-art-circle"><Crown size={62}/></div><span className="live-badge">{publicTournamentStatus(t)}</span><span className="tournament-edition">{t.series}</span></div><div className="tournament-content"><div className="tournament-meta"><span><Gamepad2 size={15}/>{t.game}</span><span><Calendar size={15}/>{t.date?formatIranDate(t.date):t.series||'تاریخ اعلام نشده'}</span></div><h3>{persianDisplayText(t.title)}</h3><p>{persianDisplayText(t.description||'')||'جزئیات این مسابقه توسط مدیر اعلام می‌شود.'}</p><div className="rules-inline"><strong>قوانین مسابقه</strong><p>{persianDisplayText(t.rules||'')}</p></div><div className="tournament-facts"><div><span>ثبت‌نام‌شده / ظرفیت</span><strong>{registeredCount===null?(t.capacity||'اعلام نشده'):(t.capacity?registeredCount.toLocaleString('fa-IR')+' / '+t.capacity:registeredCount.toLocaleString('fa-IR'))}</strong></div><div><span>جایزه</span><strong>{persianDisplayText(t.prize||'')||'اعلام نشده'}</strong></div></div>{t.registrationStartsAt&&<p>شروع ثبت‌نام: {formatIranJalaliDateInput(t.registrationStartsAt)}، ساعت {formatIranClockInput(t.registrationStartsAt)} ایران</p>}<div className="tournament-actions"><button type="button" className="outline-button" onClick={details}>جزئیات مسابقه</button><button className="gold-button" disabled={!registrationAvailable(t)} onClick={register}>{registrationAvailable(t)?'ثبت‌نام در این مسابقه':'ثبت‌نام غیرفعال'} <ChevronLeft size={17}/></button></div></div></article>}
export default App;

