import React from 'react';
import { Trophy, Users, Swords, CalendarDays, Clock3 } from 'lucide-react';
import { EVENT_STATUS, footballGroupLabel, matchLabels, publicationPage, stageLabel } from './publishedTournament';
import { formatIranDateTime } from './iranDate';
import { personalMatchState, projectPlayerTournament, type PublicationState } from './playerTournamentProjection';
import type { PublishedMatch } from './publishedTournament';
import './playerTournamentHub.css';

const fa=(n:number)=>n.toLocaleString('fa-IR');
function MatchCard({match,side}:{match:PublishedMatch;side:0|1}){
 const other=side===0?1:0, entrant=match.slots[other].entrant;
 const scores=match.result?.scores;
 return <div className="player-managed-match">
   <div className="player-managed-line"><strong>{stageLabel(match.stage)}</strong><small>{personalMatchState(match,side)}</small></div>
   <div className="player-managed-line"><div className="player-managed-identity"><strong>{matchLabels(match)[other]}</strong>{entrant?.platoId&&<small dir="ltr">{entrant.platoId}</small>}</div>
   {scores&&scores[side]!=null&&scores[other]!=null&&<b className="player-managed-score" dir="ltr">{fa(scores[side])} – {fa(scores[other])}</b>}</div>
   {match.scheduledAt?<small><CalendarDays size={13}/> {formatIranDateTime(match.scheduledAt)}</small>:match.scheduledDate?<small>{match.scheduledDate}</small>:<small>زمان جداگانه تعیین نشده</small>}
 </div>;
}
export default function PlayerManagedTournament({state,platoId,game}:{state?:PublicationState;platoId:string|null;game:string}){
 if(!state||state.kind==='unavailable')return <p className="player-hub-note" role="status">دریافت اطلاعات منتشرشده فعلاً ممکن نیست؛ دوباره به‌روزرسانی کنید.</p>;
 if(state.kind==='unpublished')return <p className="player-hub-note"><Clock3 size={15}/> هنوز نسخهٔ عمومی این مسابقه منتشر نشده است.</p>;
 const e=state.event,p=projectPlayerTournament(e,platoId);
 const label=(id:string)=>footballGroupLabel(e.gameCode||game,id);
 const publicLink=<a className="outline-button player-managed-public-link" href={publicationPage(e.id)}>مشاهدهٔ جدول کامل و برنامهٔ مسابقه</a>;
 if(!p.matched)return <div className="player-competition-details"><p className="player-hub-note">نسخهٔ عمومی منتشر شده است؛ شناسهٔ ثبت‌نام در جزئیات منتشرشده قابل تطبیق نیست.</p>{publicLink}</div>;
 const stats=p.standing;
 const values=stats?([['رتبه',stats.rank],['بازی',stats.played],['برد',stats.wins],['باخت',stats.losses],['امتیاز',stats.points],['تفاضل',stats.scoreDifference]] as const).filter(([,n])=>typeof n==='number'):[];
 return <div className="player-competition-details player-managed-details">
   <div className="player-managed-line"><span>وضعیت مسابقه</span><strong>{EVENT_STATUS[e.status]||'منتشرشده'}</strong></div>
   {p.seed&&<div className="player-detail-block"><h4><Trophy size={16}/> سیدبندی</h4><p>رتبهٔ شما: <strong>{fa(p.seed.rank)}</strong> · سید <strong>{fa(p.seed.pot)}</strong></p>{p.seed.gamesPlayed!=null&&p.seed.gamesWon!=null&&<p>بازی: {fa(p.seed.gamesPlayed)} · برد: {fa(p.seed.gamesWon)}</p>}</div>}
   {p.group&&<div className="player-detail-block"><h4><Users size={16}/> گروه {label(p.group.id)}</h4><div className="player-managed-roster">{p.group.entrants.map((entrant,i)=><div className={'player-managed-identity '+(p.mine(entrant)?'is-mine':'')} key={entrant.publicId||i}><strong>{entrant.displayName||'بازیکن'}</strong>{entrant.platoId&&<small dir="ltr">{entrant.platoId}</small>}</div>)}</div>{values.length>0&&<div className="player-managed-stats">{values.map(([name,n])=><div key={name}><small>{name}</small><strong>{fa(n as number)}</strong></div>)}</div>}{p.groupQualified&&<p className="player-hub-note">صعود شما ثبت شده است.</p>}</div>}
   {p.groupMatches.length>0&&<div className="player-detail-block"><h4><CalendarDays size={16}/> بازی‌های گروهی من</h4><div className="player-managed-match-list">{p.groupMatches.map(m=><MatchCard key={m.match.matchId} {...m}/>)}</div></div>}
   {(e.bracket||e.knockoutMatches?.length)&&<div className="player-detail-block"><h4><Swords size={16}/> مسیر حذفی من</h4>{p.knockout.length?<div className="player-managed-match-list">{p.knockout.map(m=><MatchCard key={m.match.matchId} {...m}/>)}</div>:<p>{e.groupFinalized?'مسابقهٔ حذفی به نام شما در جدول منتشرشده وجود ندارد.':'در انتظار تعیین حریف‌های مرحلهٔ حذفی'}</p>}</div>}
   {p.placement!=null&&<div className="player-detail-block"><h4><Trophy size={16}/> مقام نهایی</h4><p>رتبهٔ {fa(p.placement)}</p></div>}
   {publicLink}
 </div>;
}
