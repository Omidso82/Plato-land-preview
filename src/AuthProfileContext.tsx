import React, {createContext, useContext, useEffect, useMemo, useRef, useState} from 'react';
import {beginPositionRefresh} from './navigationPosition';
import {supabase} from './supabase';
import {readWithDeadline} from './readPerformance';
import {readAvatarMedia} from './profileAvatarMedia.js';
import {profileFromAuthUser, profileFromDbRow, profileLoadErrorMessage} from './authProfileState.js';

export type SharedProfile = {name:string; platoId:string; avatar:string; loggedIn:boolean};
export type SessionStatus = 'checking'|'signed-in'|'signed-out'|'error';
type SharedAuth = {
 profile:SharedProfile; setProfile:React.Dispatch<React.SetStateAction<SharedProfile>>; profileReady:boolean; setProfileReady:React.Dispatch<React.SetStateAction<boolean>>; profileUserId:string|null;
 sessionStatus:SessionStatus; sessionResolved:boolean; userId:string|null; accountEmail:string; refreshProfile:()=>Promise<void>;
 authenticated:boolean; setAuthenticated:React.Dispatch<React.SetStateAction<boolean>>;
 role:'مالک کل'|'مدیر مسابقات'; setRole:React.Dispatch<React.SetStateAction<'مالک کل'|'مدیر مسابقات'>>;
 roleLoading:boolean; setRoleLoading:React.Dispatch<React.SetStateAction<boolean>>;
 recovering:boolean; setRecovering:React.Dispatch<React.SetStateAction<boolean>>;
 authNotice:string; setAuthNotice:React.Dispatch<React.SetStateAction<string>>;
};
const empty:SharedProfile={name:'',platoId:'',avatar:'',loggedIn:false};
const SharedAuthContext=createContext<SharedAuth|null>(null);

async function resolveAvatar(value:string,userId:string,accessToken:string){
 if(!value||!supabase)return '';
 if(value.startsWith('plato-land/accounts/'+userId+'/avatars/')){
  const blob=await readAvatarMedia(window.location.origin,true,value,userId,accessToken||'');return blob?URL.createObjectURL(blob):''
 }
 let path=value;
 if(value.startsWith('http://')||value.startsWith('https://')){
  const marker=['/storage/v1/object/public/avatars/','/storage/v1/object/sign/avatars/','/storage/v1/object/authenticated/avatars/'].map(x=>value.indexOf(x)).find(i=>i>=0);
  if(marker===undefined)return '';
  const match=value.slice(marker).match(/\/avatars\/([^?]+)/);if(!match)return '';
  try{path=decodeURIComponent(match[1])}catch{path=match[1]}
 }
 if(!path.startsWith(userId+'/'))return '';
 const {data,error}=await supabase.storage.from('avatars').createSignedUrl(path,3600);
 return error||!data?.signedUrl?'':data.signedUrl;
}

export function AuthProfileProvider({children}:{children:React.ReactNode}){
 const [profile,setProfileState]=useState<SharedProfile>(empty);
 const [sessionStatus,setSessionStatus]=useState<SessionStatus>('checking');
 const [sessionResolved,setSessionResolved]=useState(false);
 const [profileReady,setProfileReady]=useState(false);
 const [profileUserId,setProfileUserId]=useState<string|null>(null);
 const [userId,setUserId]=useState<string|null>(null);
 const [accountEmail,setAccountEmail]=useState('');
 const [authenticated,setAuthenticated]=useState(false);
 const [role,setRole]=useState<'مالک کل'|'مدیر مسابقات'>('مدیر مسابقات');
 const [roleLoading,setRoleLoading]=useState(false);
 const [recovering,setRecovering]=useState(false);
 const [authNotice,setAuthNotice]=useState('');
 const retryProfileRef=useRef<null|(()=>Promise<void>)>(null);
 const activeUser=useRef<string|null>(null);
 const latestToken=useRef('');
 const avatarSource=useRef('');
 const ownedBlobUrls=useRef(new Set<string>());
 const setProfile:SharedAuth['setProfile']=(action)=>setProfileState(old=>{
  const next=typeof action==='function'?(action as (value:SharedProfile)=>SharedProfile)(old):action;
  if(next.avatar.startsWith('blob:'))ownedBlobUrls.current.add(next.avatar);
  if(old.avatar.startsWith('blob:')&&old.avatar!==next.avatar)setTimeout(()=>{URL.revokeObjectURL(old.avatar);ownedBlobUrls.current.delete(old.avatar)},1000);
  return next;
 });

 useEffect(()=>{
  if(!supabase){setSessionStatus('error');setSessionResolved(true);setProfileReady(false);return}
  let live=true;
  let seq=0;let resolvedUser:string|null=null;let finishPosition:((restore?:boolean)=>void)|null=null;
  // A stalled SDK initialization must not masquerade as an invalid account or lock the site.
  const initialTimer=window.setTimeout(()=>{if(!live||seq!==0)return;setSessionStatus('error');setSessionResolved(true);setRoleLoading(false);setAuthenticated(false);setAuthNotice('بررسی نشست طولانی شد. دوباره تلاش کنید.');},15_000);
  const current=(version:number)=>live&&version===seq;
  const resolveSession=async(user:any,accessToken:string|undefined,version:number)=>{
   if(!current(version))return;
   finishPosition?.(false);finishPosition=user?.id&&resolvedUser===user.id?beginPositionRefresh():null;
   if(!user){resolvedUser=null;activeUser.current=null;latestToken.current='';avatarSource.current='';setUserId(null);setAccountEmail('');setProfileUserId(null);setProfileReady(false);setProfile(empty);setAuthenticated(false);setRole('مدیر مسابقات');setRoleLoading(false);setSessionStatus('signed-out');setSessionResolved(true);return}
   const changed=activeUser.current!==user.id;
   activeUser.current=user.id;
   if(accessToken)latestToken.current=accessToken;
   setUserId(user.id);setAccountEmail(user.email||'');setSessionStatus('signed-in');setAuthNotice('');
   // Keep Auth state separate from profile persistence. Metadata is only a display fallback.
   setProfile(profileFromAuthUser(user));setProfileUserId(user.id);setProfileReady(false);
   if(changed){avatarSource.current='';setAuthenticated(false);setRole('مدیر مسابقات');setRoleLoading(true);setSessionResolved(false)}
   try{
    let {data:row,error}=await readWithDeadline(signal=>supabase!.from('profiles').select('display_name,plato_id,avatar_url').eq('id',user.id).abortSignal(signal).maybeSingle());
    if(!current(version))return;
    if(error)throw error;
    if(!row&&user.user_metadata?.display_name&&user.user_metadata?.plato_id){
     setSessionResolved(true);setRoleLoading(false);setAuthNotice('پروفایل در حال آماده‌سازی است؛ تا تأیید ذخیره‌سازی، دسترسی به ثبت‌نام و مدیریت فعال نمی‌شود.');
     const saved=await supabase.from('profiles').upsert({id:user.id,display_name:user.user_metadata.display_name,plato_id:user.user_metadata.plato_id,avatar_url:null,updated_at:new Date().toISOString()},{onConflict:'id'}).select('display_name,plato_id,avatar_url').single();
     if(!current(version))return;if(saved.error)throw saved.error;row=saved.data;
    }
    if(!row){finishPosition?.(false);finishPosition=null;setAuthNotice('حساب وارد شده است، اما پروفایل ذخیره‌شده‌ای برای آن پیدا نشد. اطلاعات نمایشی از متادیتای ثبت‌نام نشان داده می‌شود؛ تا زمان ذخیرهٔ پروفایل، ثبت‌نام مسابقه غیرفعال است.');setRoleLoading(false);setSessionResolved(true);return}
    avatarSource.current=typeof row.avatar_url==='string'?row.avatar_url:'';
    setProfile(profileFromDbRow(row));setProfileUserId(user.id);setProfileReady(true);setAuthNotice('');setRoleLoading(true);
    setSessionResolved(true);
    if(avatarSource.current){
     const source=avatarSource.current;const token=accessToken||latestToken.current;
      void resolveAvatar(source,user.id,token).then(async firstUrl=>{
       const url=!firstUrl&&latestToken.current!==token?await resolveAvatar(source,user.id,latestToken.current):firstUrl;
      if(!current(version)||avatarSource.current!==source){if(url.startsWith('blob:'))URL.revokeObjectURL(url);return}
      setProfile(old=>old.loggedIn?{...old,avatar:url}:old);
      }).catch(()=>{if(current(version)&&avatarSource.current===source)setProfile(old=>old.loggedIn?{...old,avatar:''}:old)});
    }
    void readWithDeadline(signal=>supabase!.rpc('current_user_role').abortSignal(signal)).then(({data,error:roleError}:any)=>{
     if(!current(version))return;
     if(roleError){setRole('مدیر مسابقات');setAuthenticated(false);setAuthNotice('پروفایل بارگذاری شد، اما خواندن نقش مدیریت از دیتابیس ناموفق بود.');}
     else if(data==='owner'||data==='مالک کل'){setRole('مالک کل');setAuthenticated(true)}
     else if(data==='tournament_admin'||data==='admin'||data==='مدیر مسابقات'){setRole('مدیر مسابقات');setAuthenticated(true)}
     else{setRole('مدیر مسابقات');setAuthenticated(false)}
     setRoleLoading(false);resolvedUser=roleError?null:user.id;finishPosition?.(!roleError);finishPosition=null;
    },()=>{if(current(version)){finishPosition?.(false);finishPosition=null;setRole('مدیر مسابقات');setAuthenticated(false);setRoleLoading(false);setAuthNotice('پروفایل بارگذاری شد، اما خواندن نقش مدیریت ناموفق بود.')}});
   }catch(error:any){if(current(version)){finishPosition?.(false);finishPosition=null;setAuthNotice(profileLoadErrorMessage(error));setProfileReady(false);setAuthenticated(false);setRole('مدیر مسابقات');setRoleLoading(false);setSessionResolved(true)}}
  };
  retryProfileRef.current=async()=>{
   if(!supabase)return;
   const version=++seq;
   let result;try{result=await readWithDeadline(()=>supabase!.auth.getSession());}catch(error){if(current(version)){setAuthNotice(profileLoadErrorMessage(error));setAuthenticated(false);setRoleLoading(false);setSessionResolved(true);if(!activeUser.current)setSessionStatus('error');}return}
   if(!current(version))return;const {data:{session},error}=result;
   if(error){setAuthNotice(profileLoadErrorMessage(error));setAuthenticated(false);setRoleLoading(false);setSessionResolved(true);if(!activeUser.current)setSessionStatus('error');return}
   void resolveSession(session?.user,session?.access_token,version);
  };
  const {data:{subscription}}=supabase.auth.onAuthStateChange((event,session)=>{
   window.clearTimeout(initialTimer);
   if(event==='PASSWORD_RECOVERY'&&session?.user)setRecovering(true);
   if(event==='SIGNED_OUT')setRecovering(false);
   if(event==='TOKEN_REFRESHED'&&session?.user?.id===activeUser.current){latestToken.current=session.access_token||latestToken.current;return}
   const version=++seq;
   if(session?.user&&activeUser.current!==session.user.id){activeUser.current=session.user.id;setProfile(profileFromAuthUser(session.user));setProfileUserId(session.user.id);setProfileReady(false);setAccountEmail(session.user.email||'');setUserId(session.user.id);setAuthenticated(false);setRole('مدیر مسابقات');setRoleLoading(true);setSessionResolved(false);setSessionStatus('signed-in')}
   if(!session?.user&&event==='SIGNED_OUT'){activeUser.current=null;setProfile(empty);setProfileUserId(null);setProfileReady(false);setAccountEmail('');setUserId(null);setAuthenticated(false);setRole('مدیر مسابقات');setRoleLoading(false);setSessionResolved(false);setSessionStatus('checking')}
   setTimeout(()=>{if(current(version))void resolveSession(session?.user,session?.access_token,version)},0);
  });
  return()=>{live=false;window.clearTimeout(initialTimer);retryProfileRef.current=null;finishPosition?.(false);subscription.unsubscribe();for(const url of ownedBlobUrls.current)URL.revokeObjectURL(url);ownedBlobUrls.current.clear()};
 },[]);
 const refreshProfile=async()=>{await retryProfileRef.current?.()};
 const value=useMemo(()=>({profile,setProfile,profileReady,setProfileReady,profileUserId,sessionStatus,sessionResolved,userId,accountEmail,refreshProfile,authenticated,setAuthenticated,role,setRole,roleLoading,setRoleLoading,recovering,setRecovering,authNotice,setAuthNotice}),[profile,profileReady,profileUserId,sessionStatus,sessionResolved,userId,accountEmail,authenticated,role,roleLoading,recovering,authNotice]);
 return <SharedAuthContext.Provider value={value}>{children}</SharedAuthContext.Provider>;
}
export function useAuthProfile(){const value=useContext(SharedAuthContext);if(!value)throw new Error('useAuthProfile must be used within AuthProfileProvider');return value;}

// Independent optional modules may be mounted by legacy/fixture views without a provider.
export function useOptionalAuthProfile(){return useContext(SharedAuthContext);}
