import React,{useEffect,useState} from 'react';
import Series3Gallery from './Series3Gallery';
import {supabase} from './supabase';
import {readWithDeadline} from './readPerformance';
import type {PublicTournamentEntry} from './PublicTournamentDirectory';
import {tournamentLifecycleState} from './engineNavigation';

type TournamentRow={
 id:string;title:string;game_type:string|null;series_name:string|null;description:string|null;rules:string|null;prize_details:unknown;
 status:string;registration_open:boolean;registration_starts_at:string|null;registration_ends_at:string|null;
 starts_at:string|null;capacity:number|null;
};
function publicPrizeText(value:unknown){
 if(typeof value==='string')return value.trim();
 if(!value||typeof value!=='object'||Array.isArray(value))return '';
 const prize=value as Record<string,unknown>;
 for(const key of ['text','display'])if(typeof prize[key]==='string'&&prize[key].trim())return prize[key].trim();
 return '';
}
function persianDateTime(value:string|null){
 if(!value)return '';
 const date=new Date(value);
 if(Number.isNaN(date.getTime()))return '';
 return new Intl.DateTimeFormat('fa-IR-u-ca-persian',{timeZone:'Asia/Tehran',dateStyle:'medium',timeStyle:'short'}).format(date);
}
function lifecycleEntry(row:TournamentRow, now:number):PublicTournamentEntry|null{
 const status=String(row.status||'').toLowerCase();
 if(!['published','ongoing','completed','cancelled'].includes(status))return null;
 const game=(row.game_type||'').trim();
 const series=(row.series_name||'').trim().toLowerCase().replace(/[يى]/g,'ی').replace(/‌/g,' ').replace(/\s+/g,' ');
 if((series==='سری اول'||series==='series 1'||series==='series one')&&/(تخته.?نرد|backgammon)/i.test(game))return null;
 const starts=row.registration_starts_at?Date.parse(row.registration_starts_at):null;
 const ends=row.registration_ends_at?Date.parse(row.registration_ends_at):null;
 const eventStart=row.starts_at?Date.parse(row.starts_at):null;
 const state=tournamentLifecycleState(status,row.registration_open===true,starts,ends,eventStart,now);
 const format=[row.starts_at?'آغاز مسابقه: '+persianDateTime(row.starts_at):'',row.registration_starts_at?'ثبت‌نام از: '+persianDateTime(row.registration_starts_at):''].filter(Boolean).join(' · ');
 return {id:'tournament-'+row.id,knockoutId:row.id,title:row.title||'مسابقه',game:game||'بازی',state,href:'/?tournament='+encodeURIComponent(row.id),format:format||undefined,description:row.description||'',rules:row.rules||'',prizeDetails:publicPrizeText(row.prize_details)||undefined,registrationStartsAt:row.registration_starts_at||undefined,startsAt:row.starts_at||undefined,capacity:row.capacity};
}

export default function Series3Home() {
 const [series4Active,setSeries4Active]=useState<boolean|null>(null);
 const [lifecycleEntries,setLifecycleEntries]=useState<PublicTournamentEntry[]>([]);
 const [tournamentEntriesPending,setTournamentEntriesPending]=useState(true);
 const [entriesError,setEntriesError]=useState(false),[seriesError,setSeriesError]=useState(false),[retry,setRetry]=useState(0);

 useEffect(()=>{
  const client=supabase;
  if(!client){setTournamentEntriesPending(false);return;}
  let active=true;
  let latestRequest=0;
  async function refresh(){
   const request=++latestRequest;
   try{
    const {data,error}=await readWithDeadline(signal=>client.from('tournaments')
     .select('id,title,game_type,series_name,description,rules,prize_details,status,registration_open,registration_starts_at,registration_ends_at,starts_at,capacity')
     .in('status',['published','ongoing','completed','cancelled'])
     .order('starts_at',{ascending:true,nullsFirst:false}).abortSignal(signal));
    if(error)throw error;
    if(active&&request===latestRequest){
     const now=Date.now();
     setLifecycleEntries(((data||[]) as TournamentRow[]).map(row=>lifecycleEntry(row,now)).filter((entry):entry is PublicTournamentEntry=>entry!==null));
     setTournamentEntriesPending(false);setEntriesError(false);
    }
   }catch{
    if(active&&request===latestRequest){setTournamentEntriesPending(false);setEntriesError(true);}
   }
  }
  void refresh();
  window.addEventListener('focus',refresh);
  const interval=window.setInterval(refresh,30_000);
  return ()=>{
   active=false;
   window.removeEventListener('focus',refresh);
   window.clearInterval(interval);
  };
 },[retry]);

 useEffect(()=>{
  const client=supabase;
  if(!client){setSeries4Active(false);return;}
  let active=true;
  let latestRequest=0;
  async function refresh(){
   const request=++latestRequest;
   try{
    const {data,error}=await readWithDeadline(signal=>client.rpc('plato_public_prediction_series_status',{p_event_key:'series4'}).abortSignal(signal));
    if(error)throw error;
    if(active&&request===latestRequest){setSeries4Active(data?.lifecycle_status==='started');setSeriesError(false);}
   }catch{
    if(active&&request===latestRequest){setSeries4Active(old=>old??false);setSeriesError(true);}
   }
  }
  void refresh();
  window.addEventListener('focus',refresh);
  const interval=window.setInterval(refresh,60_000);
  return ()=>{
   active=false;
   window.removeEventListener('focus',refresh);
   window.clearInterval(interval);
  };
 },[retry]);

 const tournamentEntries=[
  ...lifecycleEntries.filter(entry=>!['series4','tournament-series4'].includes(entry.id)),
  ...(series4Active?[{id:'series4',title:'سری چهارم تخته‌نرد',game:'تخته‌نرد',state:'active' as const,href:'/series4/'}]:[])
 ];
 return <>{(entriesError||seriesError)&&<div className="info-note" role="alert">دریافت بخشی از اطلاعات مسابقات ناموفق بود. <button type="button" className="text-button" onClick={()=>setRetry(x=>x+1)}>تلاش مجدد</button></div>}<Series3Gallery showTournamentEntry tournamentEntriesPending={series4Active===null||tournamentEntriesPending} tournamentEntries={tournamentEntries}/></>;
}
