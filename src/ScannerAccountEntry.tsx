import React, {useEffect, useState} from 'react';
import {supabase} from './supabase';

/** Navigation only; the scanner and RLS enforce actual authorization. */
export default function ScannerAccountEntry({userId}:{userId:string|null}){
 const [approvedUserId,setApprovedUserId]=useState<string|null>(null);
 useEffect(()=>{
  let active=true, generation=0;
  setApprovedUserId(null);
  if(!userId||!supabase)return;
  const client=supabase;
  const refresh=async()=>{
   const request=++generation;
   try{
    const {data:auth,error:authError}=await client.auth.getUser();
    if(authError||auth.user?.id!==userId||!auth.user.email_confirmed_at){
     if(active&&request===generation)setApprovedUserId(null);
     return;
    }
    const {data,error}=await client.from('plato_id_scanner_access').select('status').eq('user_id',userId).maybeSingle();
    if(active&&request===generation)setApprovedUserId(!error&&data?.status==='approved'?userId:null);
   }catch{
    if(active&&request===generation)setApprovedUserId(null);
   }
  };
  const visible=()=>{if(document.visibilityState==='visible')void refresh();};
  void refresh();
  window.addEventListener('focus',visible);
  document.addEventListener('visibilitychange',visible);
  const timer=window.setInterval(visible,30_000);
  return()=>{active=false;generation++;window.clearInterval(timer);window.removeEventListener('focus',visible);document.removeEventListener('visibilitychange',visible);};
 },[userId]);
 if(!userId||approvedUserId!==userId)return null;
 return <a className="gold-button" href="/?page=id-scanner">مدیریت آیدی‌های فعال</a>;
}
