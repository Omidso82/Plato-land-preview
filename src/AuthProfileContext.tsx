import React, {createContext, useContext, useEffect, useMemo, useRef, useState} from 'react';
import {supabase} from './supabase';

export type SharedProfile = {name:string; platoId:string; avatar:string; loggedIn:boolean};
export type SessionStatus = 'checking'|'signed-in'|'signed-out'|'error';
type SharedAuth = {
 profile:SharedProfile; setProfile:React.Dispatch<React.SetStateAction<SharedProfile>>;
 sessionStatus:SessionStatus; sessionResolved:boolean; userId:string|null; accountEmail:string;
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
  try{const response=await fetch('https://plato-land-media-pages.pages.dev/api/profile-avatar?key='+encodeURIComponent(value),{headers:{Authorization:'Bearer '+accessToken},cache:'no-store'});return response.ok?URL.createObjectURL(await response.blob()):''}catch{return ''}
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

export function AuthProfileProvider({children,isolatedGuestPreview=false}:{children:React.ReactNode;isolatedGuestPreview?:boolean}){
 const [profile,setProfileState]=useState<SharedProfile>(empty);
 const [sessionStatus,setSessionStatus]=useState<SessionStatus>('checking');
 const [sessionResolved,setSessionResolved]=useState(false);
 const [userId,setUserId]=useState<string|null>(null);
 const [accountEmail,setAccountEmail]=useState('');
 const [authenticated,setAuthenticated]=useState(false);
 const [role,setRole]=useState<'مالک کل'|'مدیر مسابقات'>('مدیر مسابقات');
 const [roleLoading,setRoleLoading]=useState(false);
 const [recovering,setRecovering]=useState(false);
 const [authNotice,setAuthNotice]=useState('');
 const generation=useRef(0);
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
  if(isolatedGuestPreview){setSessionStatus('signed-out');setSessionResolved(true);return}
  if(!supabase){setSessionStatus('error');setSessionResolved(true);return}
  let live=true;
  let seq=0;
  const current=(version:number)=>live&&version===seq;
  const resolveSession=async(user:any,accessToken:string|undefined,version:number)=>{
   if(!current(version))return;
   if(!user){activeUser.current=null;latestToken.current='';avatarSource.current='';setUserId(null);setAccountEmail('');setProfile(empty);setAuthenticated(false);setRole('مدیر مسابقات');setRoleLoading(false);setSessionStatus('signed-out');setSessionResolved(true);return}
   const changed=activeUser.current!==user.id;
   activeUser.current=user.id;
   if(accessToken)latestToken.current=accessToken;
   setUserId(user.id);setAccountEmail(user.email||'');setSessionStatus('signed-in');setAuthNotice('');
   if(changed){avatarSource.current='';setProfile(empty);setAuthenticated(false);setRole('مدیر مسابقات');setRoleLoading(true);setSessionResolved(false)}
   try{
    let {data:row,error}=await supabase.from('profiles').select('display_name,plato_id,avatar_url').eq('id',user.id).maybeSingle();
    if(!current(version))return;
    if(error)throw error;
    if(!row&&user.user_metadata?.display_name&&user.user_metadata?.plato_id){
     const saved=await supabase.from('profiles').upsert({id:user.id,display_name:user.user_metadata.display_name,plato_id:user.user_metadata.plato_id,avatar_url:null,updated_at:new Date().toISOString()},{onConflict:'id'}).select('display_name,plato_id,avatar_url').single();
     if(!current(version))return;if(saved.error)throw saved.error;row=saved.data;
    }
    if(!row){setAuthNotice('ورود انجام شد، اما پروفایل پیدا نشد. لطفاً با مدیر سایت تماس بگیر.');setRoleLoading(false);setSessionResolved(true);return}
    avatarSource.current=typeof row.avatar_url==='string'?row.avatar_url:'';
    setProfile({name:row.display_name||'',platoId:row.plato_id||'',avatar:'',loggedIn:true});
    setSessionResolved(true);
    if(avatarSource.current){
     const source=avatarSource.current;const token=accessToken||latestToken.current;
      void resolveAvatar(source,user.id,token).then(async firstUrl=>{
       const url=!firstUrl&&latestToken.current!==token?await resolveAvatar(source,user.id,latestToken.current):firstUrl;
      if(!current(version)||avatarSource.current!==source){if(url.startsWith('blob:'))URL.revokeObjectURL(url);return}
      setProfile(old=>old.loggedIn?{...old,avatar:url}:old);
      }).catch(()=>{if(current(version)&&avatarSource.current===source)setProfile(old=>old.loggedIn?{...old,avatar:''}:old)});
    }
    void supabase.rpc('current_user_role').then(({data,error:roleError}:any)=>{
     if(!current(version))return;
     if(roleError){setRole('مدیر مسابقات');setAuthenticated(false);setAuthNotice('پروفایل بارگذاری شد، اما خواندن نقش مدیریت از دیتابیس ناموفق بود.');}
     else if(data==='owner'||data==='مالک کل'){setRole('مالک کل');setAuthenticated(true)}
     else if(data==='tournament_admin'||data==='admin'||data==='مدیر مسابقات'){setRole('مدیر مسابقات');setAuthenticated(true)}
     else{setRole('مدیر مسابقات');setAuthenticated(false)}
     setRoleLoading(false);
    },()=>{if(current(version)){setRole('مدیر مسابقات');setAuthenticated(false);setRoleLoading(false);setAuthNotice('پروفایل بارگذاری شد، اما خواندن نقش مدیریت ناموفق بود.')}});
   }catch(error:any){if(current(version)){setAuthNotice('خطا در دریافت اطلاعات حساب از سامانه. لطفاً دوباره تلاش کن.');setAuthenticated(false);setRole('مدیر مسابقات');setRoleLoading(false);setSessionResolved(true)}}
  };
  const {data:{subscription}}=supabase.auth.onAuthStateChange((event,session)=>{
   if(event==='PASSWORD_RECOVERY'&&session?.user)setRecovering(true);
   if(event==='SIGNED_OUT')setRecovering(false);
   if(event==='TOKEN_REFRESHED'&&session?.user?.id===activeUser.current){latestToken.current=session.access_token||latestToken.current;return}
   const version=++seq;
   if(session?.user&&activeUser.current!==session.user.id){activeUser.current=session.user.id;setProfile(empty);setAccountEmail(session.user.email||'');setUserId(session.user.id);setAuthenticated(false);setRole('مدیر مسابقات');setRoleLoading(true);setSessionResolved(false);setSessionStatus('signed-in')}
   if(!session?.user&&event==='SIGNED_OUT'){activeUser.current=null;setProfile(empty);setAccountEmail('');setUserId(null);setAuthenticated(false);setRole('مدیر مسابقات');setRoleLoading(false);setSessionResolved(false);setSessionStatus('checking')}
   setTimeout(()=>{if(current(version))void resolveSession(session?.user,session?.access_token,version)},0);
  });
  return()=>{live=false;subscription.unsubscribe();for(const url of ownedBlobUrls.current)URL.revokeObjectURL(url);ownedBlobUrls.current.clear()};
 },[]);
 const value=useMemo(()=>({profile,setProfile,sessionStatus,sessionResolved,userId,accountEmail,authenticated,setAuthenticated,role,setRole,roleLoading,setRoleLoading,recovering,setRecovering,authNotice,setAuthNotice}),[profile,sessionStatus,sessionResolved,userId,accountEmail,authenticated,role,roleLoading,recovering,authNotice]);
 return <SharedAuthContext.Provider value={value}>{children}</SharedAuthContext.Provider>;
}
export function useAuthProfile(){const value=useContext(SharedAuthContext);if(!value)throw new Error('useAuthProfile must be used within AuthProfileProvider');return value;}
