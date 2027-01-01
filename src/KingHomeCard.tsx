import React,{useEffect,useState} from 'react';
import {Crown} from 'lucide-react';
import {supabase} from './supabase';
import {readWithDeadline} from './readPerformance';
import {formatIranDate} from './iranDate';
type Summary={visible:boolean;status:'draft'|'open'|'playing'|'complete';match_day:string|null;opening_capacity:number;opening_count:number;can_join:boolean;enabled:boolean;day:string;daily_capacity:number;tomorrow_count:number;king_name:string|null};
const fmt=(n:number)=>n.toLocaleString('fa-IR');
export default function KingHomeCard(){
 const [state,setState]=useState<Summary|null>(null),[error,setError]=useState(false);
 useEffect(()=>{const client=supabase;if(!client)return;let alive=true,seq=0;async function refresh(){if(document.hidden)return;const id=++seq;try{const {data,error}=await readWithDeadline(signal=>client!.rpc('plato_king_public_summary').abortSignal(signal));if(error)throw error;if(alive&&id===seq){setState(data as Summary|null);setError(false)}}catch{if(alive&&id===seq){setState(null);setError(true)}}}
 void refresh();const timer=window.setInterval(refresh,30000);window.addEventListener('focus',refresh);document.addEventListener('visibilitychange',refresh);return()=>{alive=false;window.clearInterval(timer);window.removeEventListener('focus',refresh);document.removeEventListener('visibilitychange',refresh)}},[]);
 if(!state?.visible&&!error)return null;
 const opening=!!state&&state.status!=='complete';
 const status=!state?'وضعیت در دسترس نیست':opening?state.status==='playing'?'افتتاحیه در حال برگزاری':state.can_join?'ثبت‌نام افتتاحیه باز است':state.match_day&&state.match_day<=state.day?'در انتظار قرعه‌کشی':'ثبت‌نام هنوز باز نیست':state.enabled?'رقابت روزانه فعال':'رقابت روزانه متوقف';
 return <article className="arena-tile" aria-label="پادشاه پلاتولند"><Crown size={34} aria-hidden="true"/><h2>پادشاه پلاتولند</h2><p>{status}</p>
 {state&&(opening?<>{state.match_day&&<small>{formatIranDate(state.match_day+'T12:00:00Z')}</small>}<small>ثبت‌نام: {fmt(state.opening_count)} از {fmt(state.opening_capacity)} نفر</small></>:<><strong>{state.king_name||'هنوز پادشاه تعیین نشده'}</strong><small>مدعیان فردا: {fmt(state.tomorrow_count)} از {fmt(state.daily_capacity)} نفر</small></>)}
 <a className="gold-button" href="/account/?page=rewards#king-crown">{state?.can_join?'ثبت‌نام افتتاحیه':'ورود به رقابت'}</a></article>;
}
