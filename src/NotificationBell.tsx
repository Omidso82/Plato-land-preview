import React, { useCallback, useEffect, useState, useRef } from 'react';
import { supabase } from './supabase';
import { startBoundedRead,isFreshRead } from './readPerformance';
import { formatIranDateTime } from './iranDate';
import { Bell, CheckCheck, ExternalLink } from 'lucide-react';

type Notification={id:string;user_id:string;tournament_id:string|null;notification_type:string;title:string;body:string;read_at:string|null;created_at:string};
export default function NotificationBell({onOpenRegistrations}:{onOpenRegistrations?:()=>void}){
 const [items,setItems]=useState<Notification[]>([]);
 const [open,setOpen]=useState(false);
 const [loading,setLoading]=useState(true);
 const [error,setError]=useState('');
 const unread=items.filter(item=>!item.read_at).length;
 const [accountId,setAccountId]=useState<string|null>(null);
 const pending=useRef<null|{cancel:()=>void}>(null);
 const queued=useRef(false);
 const lastRead=useRef(0);
 const mounted=useRef(false);
 const readNotifications=useRef<()=>void>(()=>{});
 const load=useCallback((fromRealtime=false)=>{
  if(!supabase||!accountId)return;
  if(pending.current){if(fromRealtime)queued.current=true;return}
  if(!fromRealtime&&isFreshRead(lastRead.current,Date.now(),10_000))return;
  const read=startBoundedRead(signal=>supabase!.from('user_notifications').select('id,user_id,tournament_id,notification_type,title,body,read_at,created_at').eq('user_id',accountId).order('created_at',{ascending:false}).limit(30).abortSignal(signal));
  pending.current=read;
  void read.promise.then(({data,error:queryError})=>{
   if(!mounted.current||pending.current!==read)return;
   if(queryError)throw queryError;
   setItems((data||[]) as Notification[]);setError('');lastRead.current=Date.now();
  }).catch((e:any)=>{if(mounted.current&&pending.current===read)setError(e?.message||'دریافت اعلان‌ها ناموفق بود.')})
  .finally(()=>{
   if(pending.current!==read)return;
   pending.current=null;
   if(mounted.current){setLoading(false);if(queued.current){queued.current=false;readNotifications.current()}}
  });
 },[accountId]);
 const identityPending=useRef<null|{cancel:()=>void}>(null);
 const identityActive=useRef(false);
 const resolveAccount=useCallback(()=>{
  if(!supabase){setLoading(false);return}
  if(!identityActive.current||identityPending.current)return;
  setError('');setLoading(true);
  // One verified identity read shared between list and subscription; retry only after failure.
  const read=startBoundedRead(()=>supabase!.auth.getUser());
  identityPending.current=read;
  void read.promise.then(({data,error:authError})=>{
   if(!identityActive.current||identityPending.current!==read)return;
   if(authError)throw authError;
   setAccountId(data.user?.id??null);if(!data.user)setLoading(false);
  }).catch((e:any)=>{if(identityActive.current&&identityPending.current===read){setError(e?.message||'دریافت حساب ناموفق بود.');setLoading(false)}})
  .finally(()=>{if(identityPending.current===read)identityPending.current=null});
 },[]);
 useEffect(()=>{
  identityActive.current=true;resolveAccount();
  return()=>{identityActive.current=false;const read=identityPending.current;identityPending.current=null;read?.cancel()};
 },[resolveAccount]);
 useEffect(()=>{
  if(!supabase||!accountId)return;
  mounted.current=true;readNotifications.current=()=>load(true);
  const channel=supabase.channel('player-notifications-'+accountId).on('postgres_changes',{event:'*',schema:'public',table:'user_notifications',filter:'user_id=eq.'+accountId},()=>{if(mounted.current)load(true)}).subscribe();
  load();
  return()=>{mounted.current=false;queued.current=false;const read=pending.current;pending.current=null;read?.cancel();void supabase?.removeChannel(channel)};
 },[accountId,load]);
 async function markRead(item:Notification){
  if(!supabase||!accountId||item.read_at)return;
  const timestamp=new Date().toISOString();
  const {error:updateError}=await supabase.from('user_notifications').update({read_at:timestamp}).eq('id',item.id).eq('user_id',accountId);
  if(!updateError)setItems(old=>old.map(x=>x.id===item.id?{...x,read_at:timestamp}:x));
 }
 async function markAllRead(){
  if(!supabase||!accountId||unread===0)return;
  const ids=items.filter(x=>!x.read_at).map(x=>x.id);const timestamp=new Date().toISOString();
  const {error:updateError}=await supabase.from('user_notifications').update({read_at:timestamp}).in('id',ids).eq('user_id',accountId);
  if(!updateError)setItems(old=>old.map(x=>({...x,read_at:x.read_at||timestamp})));
 }
 return <div className="notification-bell-wrap"><button type="button" className="notification-bell" onClick={()=>{setOpen(v=>!v);if(!open){if(accountId)load();else resolveAccount();}}} aria-label="اعلان‌ها"><Bell size={18}/>{unread>0&&<span>{unread>9?'۹+':unread.toLocaleString('fa-IR')}</span>}</button>{open&&<><button className="notification-dismiss" aria-label="بستن اعلان‌ها" onClick={()=>setOpen(false)}/><section className="notification-popover" aria-label="اعلان‌های حساب"><div className="notification-popover-head"><strong>اعلان‌های من</strong><button type="button" onClick={()=>void markAllRead()} disabled={!unread}><CheckCheck size={14}/> خواندن همه</button></div>{loading?<p className="form-footnote">در حال دریافت…</p>:error?<p className="auth-inline-error">{error}</p>:items.length===0?<p className="form-footnote">اعلان جدیدی نداری.</p>:<div className="notification-list">{items.map(item=><button type="button" key={item.id} className={'notification-item'+(!item.read_at?' unread':'')} onClick={()=>{void markRead(item);onOpenRegistrations?.();setOpen(false);}}><strong>{item.title}</strong><span>{item.body}</span><small>{formatIranDateTime(item.created_at)}</small>{item.tournament_id&&<em><ExternalLink size={12}/> پیگیری ثبت‌نام</em>}</button>)}</div>}</section></>}</div>;
}
