import React, { useCallback, useEffect, useState } from 'react';
import { supabase } from './supabase';
import { formatIranDate, formatIranDateTime } from './iranDate';
import { CalendarDays, Trophy, Users, Swords, RefreshCw, Clock3 } from 'lucide-react';
import {useAuthProfile} from './AuthProfileContext';

type Row = { id:string; player_id:string; tournament_id:string; status:string; registration_type:string; is_reserve:boolean; display_name:string|null; plato_id:string|null; team_name:string|null; created_at:string };
type Tournament = { id:string; title:string; game_type:string; series_name:string|null; description:string|null; rules:string|null; status:string; registration_open:boolean; starts_at:string|null; platform_settings:any };
type MatchRow={id:string;tournament_id:string;round_name:string|null;player_one_id:string|null;player_two_id:string|null;player_one_score:number|null;player_two_score:number|null;winner_id:string|null;scheduled_at:string|null;status:string};
type Player = { id:string; name:string; platoId:string; wins?:number; level?:number };
type Snapshot = { players?:Player[]; groups?:{name:string;players:Player[]}[]; drawReady?:boolean; scores?:Record<string,{played:number;won:number;lost:number;points:number}>; knockoutRounds?:{name:string;matches:{id:string;player1:Player|null;player2:Player|null;winnerId:string|null}[]}[] };

const statusText:Record<string,string>={pending:'در انتظار بررسی',approved:'تأیید شده',registered:'تأیید شده',rejected:'رد شده',withdrawn:'انصراف داده'};

export default function PlayerTournamentHub({view='competitions'}:{view?:'competitions'|'schedule'}){
 const {userId,profile}=useAuthProfile();
 const [items,setItems]=useState<{registration:Row;tournament:Tournament;snapshot:Snapshot|null;members:any[]}[]>([]);
 const [matches,setMatches]=useState<MatchRow[]>([]);
 const [scheduleError,setScheduleError]=useState('');
 const [loading,setLoading]=useState(true);
 const [error,setError]=useState('');
 const load=useCallback(async()=>{
  if(!supabase){setError('اتصال به سرور برقرار نیست.');setLoading(false);return;}
  setLoading(true);setError('');
  try{
   const {data:{user},error:authError}=await supabase.auth.getUser();if(authError)throw authError;if(!user)throw new Error('برای دیدن مسابقات وارد حساب خود شو.');
   const {data:regs,error:regError}=await supabase.from('registrations').select('id,player_id,tournament_id,status,registration_type,is_reserve,display_name,plato_id,team_name,created_at').eq('player_id',user.id).order('created_at',{ascending:false});
   if(regError)throw regError;
   const rows=(regs||[]) as Row[];
   if(!rows.length){setItems([]);setMatches([]);setScheduleError('');return;}
   const ids=[...new Set(rows.map(r=>r.tournament_id))];
   const [{data:ts,error:tsError},{data:members,error:membersError},{data:snapshots,error:snapshotError}]=await Promise.all([
    supabase.from('tournaments').select('id,title,game_type,series_name,description,rules,status,registration_open,starts_at,platform_settings').in('id',ids),
    supabase.from('registration_members').select('registration_id,display_name,plato_id,is_captain').in('registration_id',rows.map(r=>r.id)),
    supabase.from('competition_snapshots').select('tournament_id,snapshot').in('tournament_id',ids)
   ]);
   if(tsError)throw tsError;if(membersError)throw membersError;if(snapshotError)throw snapshotError;
   const {data:matchRows,error:matchError}=await supabase.from('matches').select('id,tournament_id,round_name,player_one_id,player_two_id,player_one_score,player_two_score,winner_id,scheduled_at,status').in('tournament_id',ids).order('scheduled_at',{ascending:true,nullsFirst:false});
   setScheduleError(matchError?'برنامهٔ بازی‌ها با مجوز فعلی حساب در دسترس نیست.':'');
   setMatches(matchError?[]:(matchRows||[]) as MatchRow[]);
   const tmap=new Map((ts||[]).map((t:any)=>[t.id,t as Tournament]));
   const smap=new Map((snapshots||[]).map((s:any)=>[s.tournament_id,s.snapshot as Snapshot]));
   const mmap=new Map<string,any[]>();(members||[]).forEach((m:any)=>mmap.set(m.registration_id,[...(mmap.get(m.registration_id)||[]),m]));
   setItems(rows.flatMap(registration=>{const tournament=tmap.get(registration.tournament_id);if(!tournament)return[];return[{registration,tournament,snapshot:smap.get(tournament.id)||null,members:mmap.get(registration.id)||[]}]}));
  }catch(e:any){setError(e?.message||'دریافت مسابقات ثبت‌نام‌شده ناموفق بود.');}
  finally{setLoading(false);}
 },[]);
 useEffect(()=>{void load();},[load]);
 useEffect(()=>{
  if(!supabase)return;
  let channel:any;
  supabase.auth.getUser().then(({data})=>{if(data.user)channel=supabase.channel('player-tournament-hub-'+data.user.id)
   .on('postgres_changes',{event:'*',schema:'public',table:'registrations',filter:'player_id=eq.'+data.user.id},()=>void load())
   .on('postgres_changes',{event:'*',schema:'public',table:'competition_snapshots'},()=>void load())
   .subscribe();});
  return()=>{if(channel)supabase?.removeChannel(channel)};
 },[load]);
 return <section className="player-tournament-hub panel">
  <div className="player-hub-heading"><div><span className="section-kicker">{view==='schedule'?'برنامهٔ بازی‌ها':'مسابقات من'}</span><h2>{view==='schedule'?'برنامه و نتایج بازی‌های من':'مسابقات و وضعیت رقابت‌ها'}</h2><p>{view==='schedule'?'بازی‌های ثبت‌شده برای شناسهٔ پایدار حساب فعلی.':'مسابقاتی که با این حساب ثبت‌نام کرده‌ای، همراه با وضعیت تأیید و صعود.'}</p></div><button type="button" className="outline-button" onClick={()=>void load()} disabled={loading}><RefreshCw size={15}/> بروزرسانی</button></div>
  {loading?<p className="empty-state">در حال دریافت اطلاعات از سرور…</p>:error?<p className="auth-inline-error" role="alert">{error}</p>:!items.length?<p className="empty-state">هنوز ثبت‌نامی برای این حساب پیدا نشد.</p>:view==='schedule'&&scheduleError?<p className="info-note" role="status">{scheduleError}</p>:items.map(({registration:r,tournament:t,snapshot,members})=>{
   const approved=['approved','registered'].includes(r.status);
   const settings=t.platform_settings||{};
   const myName=r.registration_type==='team'?(r.team_name||r.display_name||'تیم'):r.display_name||'بازیکن';
   const myEntryId=r.id;
   const group=(snapshot?.groups||[]).find(g=>g.players?.some(p=>p.id===myEntryId));
   const myMatches=(snapshot?.knockoutRounds||[]).flatMap(round=>(round.matches||[]).map(match=>({round:round.name,match}))).filter(x=>x.match.player1?.id===myEntryId||x.match.player2?.id===myEntryId);
   const nextMatch=myMatches.find(x=>!x.match.winnerId)||myMatches[0];
   const opponent=nextMatch?(nextMatch.match.player1?.id===myEntryId?nextMatch.match.player2:nextMatch.match.player1):null;
   const publicSeeding=settings.publicSeeding!==false&&settings.progression!=='knockout_only';
   const publicDraw=settings.publicDraw!==false;
   const publicBracket=settings.publicBracket!==false;
   const publicTables=settings.publicTables!==false;
   const playerMatches=matches.filter(match=>match.tournament_id===t.id&&(match.player_one_id===r.player_id||match.player_two_id===r.player_id));
   if(view==='schedule')return <section className="player-schedule-tournament" key={r.id}><h3>{t.title}</h3>{playerMatches.length?playerMatches.map(match=>{const isFirst=match.player_one_id===r.player_id;const ownScore=isFirst?match.player_one_score:match.player_two_score;const opponentScore=isFirst?match.player_two_score:match.player_one_score;const outcome=match.status==='completed'&&match.winner_id?(match.winner_id===r.player_id?'برد':'باخت'):'در انتظار انجام';return <article className="player-schedule-match" key={match.id}><div><strong>{match.round_name||'مسابقه'}</strong><span>{match.scheduled_at?formatIranDateTime(match.scheduled_at):'زمان هنوز اعلام نشده'}</span></div><span>{match.status==='completed'&&ownScore!==null&&opponentScore!==null?`${ownScore} – ${opponentScore} · ${outcome}`:outcome}</span></article>}):<p>برنامه‌ای برای این مسابقه ثبت نشده است.</p>}</section>;
   const seedMetric=settings.seedingMetric||'wins';const seedList=[...(snapshot?.players||[])].sort((a,b)=>{const av=seedMetric==='level'?(a.level||0):(a.wins||0);const bv=seedMetric==='level'?(b.level||0):(b.wins||0);return (settings.seedingOrder==='asc'?1:-1)*(av-bv)||a.platoId.localeCompare(b.platoId);});
   const seedIndex=seedList.findIndex(p=>p.id===myEntryId);
   return <article className="player-tournament-card" key={r.id}>
    <div className="player-tournament-top"><div><span className="section-kicker">{t.game_type||'مسابقه'}{t.series_name?' · '+t.series_name:''}</span><h3>{t.title}</h3><p>{myName} · Plato ID: {r.player_id===userId?profile.platoId||r.plato_id||'—':r.plato_id||'—'}</p></div><span className={'player-reg-status '+(approved?'is-approved':'')}>{statusText[r.status]||r.status}{r.is_reserve?' · ذخیره':''}</span></div>
    {r.created_at&&<p className="player-tournament-date"><Clock3 size={15}/> زمان ثبت درخواست: {formatIranDateTime(r.created_at)}</p>}
    {t.starts_at&&<p className="player-tournament-date"><CalendarDays size={15}/> شروع مسابقه: {formatIranDate(t.starts_at)}</p>}
    {r.registration_type==='team'&&members.length>0&&<div className="player-team-members"><strong>اعضای تیم</strong>{members.map((m:any)=><span key={m.plato_id}>{m.display_name} · {m.plato_id}{m.is_captain?' (سرگروه)':''}</span>)}</div>}
    {approved&&!r.is_reserve?<div className="player-competition-details">
     {publicSeeding&&<div className="player-detail-block"><h4><Trophy size={16}/> سیدبندی</h4>{seedIndex>=0?<><p>رتبهٔ شما در سیدبندی: <strong>{seedIndex+1}</strong></p><div className="player-seed-list">{seedList.map((player,index)=><div key={player.id} className={player.id===myEntryId?'is-mine':''}><b>{index+1}</b><span>{player.name}</span><small>{player.platoId}</small></div>)}</div></>:<p>سیدبندی هنوز توسط مدیر مسابقه ثبت نشده است.</p>}</div>}
     {settings.progression!=='knockout_only'&&publicDraw&&<div className="player-detail-block"><h4><Users size={16}/> گروه‌بندی</h4>{group?<><p>شما در <strong>گروه {group.name}</strong> قرار گرفته‌ای.</p><div className="player-seed-list">{group.players.map(player=><div key={player.id} className={player.id===myEntryId?'is-mine':''}><span>{player.name}</span><small>{player.platoId}</small></div>)}</div></>:<p>قرعه‌کشی گروهی هنوز ثبت نشده است.</p>}</div>}
     {settings.progression==='knockout_only'&&publicBracket&&<div className="player-detail-block"><h4><Swords size={16}/> مرحلهٔ حذفی و حریف</h4>{nextMatch?<><p>{nextMatch.round||'مرحلهٔ حذفی'} · {opponent?<>حریف شما: <strong>{opponent.name}</strong> (Plato ID: {opponent.platoId})</>: 'در این دور استراحت داری یا حریف هنوز مشخص نشده است.'}</p><div className="player-bracket-list">{(snapshot?.knockoutRounds||[]).map((round,ri)=><div key={round.name+'-'+ri}><strong>{round.name}</strong>{round.matches.map((match,mi)=><p key={match.id} className={match.player1?.id===myEntryId||match.player2?.id===myEntryId?'is-mine':''}>بازی {mi+1}: {match.player1?.name||'در انتظار صعود'} <span>—</span> {match.player2?.name||'در انتظار صعود'}{match.winnerId&&<small> · برنده مشخص شده</small>}</p>)}</div>)}</div></>:<p>قرعه و حریف‌ها هنوز توسط مدیر مسابقه منتشر نشده‌اند.</p>}</div>}
     {settings.progression!=='knockout_only'&&publicTables&&group&&<div className="player-detail-block"><h4><Trophy size={16}/> وضعیت جدول گروه</h4>{(snapshot?.scores?.[myEntryId])?<p>برد: {snapshot.scores[myEntryId].won} · امتیاز: {snapshot.scores[myEntryId].points}</p>:<p>هنوز نتیجه‌ای برای شما ثبت نشده است.</p>}</div>}
     {settings.progression!=='knockout_only'&&publicBracket&&settings.progression!=='groups_only'&&<div className="player-detail-block"><h4><Swords size={16}/> مسیر حذفی</h4>{myMatches.length?<p>{nextMatch?.round||'مرحلهٔ حذفی'} · {opponent?'حریف: '+opponent.name:'در انتظار تعیین حریف'}</p>:<p>پس از پایان مرحلهٔ گروهی و ثبت صعودکنندگان، مسیر حذفی نمایش داده می‌شود.</p>}</div>}
     {!snapshot?.drawReady&&<p className="player-hub-note"><Clock3 size={15}/> قرعه‌کشی و جدول هنوز برای بازیکنان منتشر نشده است.</p>}
    </div>:<p className="player-hub-note">{r.is_reserve?'این ثبت‌نام در صف ذخیره قرار دارد.':'پس از تأیید مدیر، جزئیات رقابت در همین بخش نمایش داده می‌شود.'}</p>}
    {t.rules&&<details className="player-tournament-rules"><summary>مشاهدهٔ قوانین مسابقه</summary><p>{t.rules}</p></details>}
   </article>
  })}
 </section>;
}
