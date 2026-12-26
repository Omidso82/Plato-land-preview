import {enginePublicationLink,publicationBack,publicPredictionLink,publicDirectoryBack,publicationRegistrationLink} from './engineNavigation';
import { fetchTournamentApi } from './tournamentApi';
import { useEffect, useState } from 'react';
import { entrantLabel, EVENT_STATUS, matchLabels, matchWhen, stageLabel, publicPublicationInArchive,
  type PublishedMatch, type PublishedTournament, type PublishedSeedEntry } from './publishedTournament';
import { publicBracketForDiagram } from './publicTournamentReadAdapter';
import PublicKnockoutDiagram from './PublicKnockoutDiagram';
import PublicSiteHeader,{PublicSiteFooter} from './PublicSiteHeader';
import TemporaryPageHeader from './TemporaryPageHeader';
import FootballPublicDashboard from './FootballPublicDashboard';
import {readTournamentExperience,statusLabel,tehranDate,type Experience} from './PublicTournamentExperience';
import {persianDisplayText} from './persianDisplayText';
import './tournamentPublication.css';
import type {PublicEntrant} from './tournamentReadModel';

type Listing = Pick<PublishedTournament,'id'|'title'|'archived'|'status'|'team'>;
const fa = (value:number) => Number(value).toLocaleString('fa-IR');

function MatchList({ matches }: { matches:PublishedMatch[] }) {
  if(!matches.length)return null;
  return <ul className="p06-matches">{matches.map(match=>{
    const [a,b]=matchLabels(match);
    const result=match.result;
    const winner=result?.winnerPublicId?match.slots.find(slot=>slot.entrant?.publicId===result.winnerPublicId)?.entrant:undefined;
    return <li key={match.matchId}>
      <p>{stageLabel(match.stage)} {match.groupId&&<bdi>{match.groupId}</bdi>}{match.stage==='group'&&match.round!=null&&<> · دور {fa(match.round)}</>} · {matchWhen(match)}</p>
      <div className="p06-pair">
        <span><span className="p06-match-identity"><bdi>{a}</bdi>{match.slots[0].entrant?.platoId&&<bdi className="p06-plato-id" dir="ltr">{match.slots[0].entrant.platoId}</bdi>}</span>{result&&<strong aria-label={'امتیاز '+a}>{result.scores[0]===null?'—':fa(result.scores[0])}</strong>}</span>
        <span><span className="p06-match-identity"><bdi>{b}</bdi>{match.slots[1].entrant?.platoId&&<bdi className="p06-plato-id" dir="ltr">{match.slots[1].entrant.platoId}</bdi>}</span>{result&&<strong aria-label={'امتیاز '+b}>{result.scores[1]===null?'—':fa(result.scores[1])}</strong>}</span>
      </div>
      {winner&&<small>برنده · <bdi>{entrantLabel(winner)}</bdi></small>}
      {result?.decision?.method==='tiebreak'&&result.decision.scores&&<p>تساوی‌شکن · <bdi>{result.decision.scores.map(fa).join(' : ')}</bdi></p>}
      {result?.legs?.length>0&&<details><summary>نتایج اعضای تیم</summary><ul>{result.legs.map((leg,index)=><li key={index}>
        <bdi>{leg.first}</bdi> {leg.scores?fa(leg.scores[0]):''} · <bdi>{leg.second}</bdi> {leg.scores?fa(leg.scores[1]):''}
        {leg.forfeitWinner!==undefined&&<small>عدم حضور · <bdi>{leg.forfeitWinner===0?leg.second:leg.first}</bdi></small>}
      </li>)}</ul></details>}
    </li>;
  })}</ul>;
}

function PlayerIdentity({entrant}:{entrant:PublicEntrant}) {
  return <span className="p06-match-identity"><bdi>{entrantLabel(entrant)}</bdi>{entrant.platoId&&<bdi className="p06-plato-id" dir="ltr">{entrant.platoId}</bdi>}</span>;
}
const numberOrDash=(value:number|null|undefined)=>value==null?'—':fa(value);
function Seeding({entries}:{entries:PublishedSeedEntry[]}) {
  const pots=[...new Set(entries.map(entry=>entry.pot))].sort((a,b)=>a-b);
  return <section id="p06-seeding"><h2>سیدبندی بازیکنان</h2><p>بر اساس درصد برد فوتبال پیش از قرعه‌کشی</p>
    <div className="p06-seed-grid">{pots.map(pot=><article key={pot}><h3>سید {fa(pot)}</h3>
      <table className="p06-seed-table"><thead><tr><th>رتبه</th><th>بازیکن</th><th>بازی</th><th>برد</th><th>درصد برد</th></tr></thead>
      <tbody>{entries.filter(entry=>entry.pot===pot).map(entry=><tr key={entry.entrant.publicId??entry.rank}>
        <td>{fa(entry.rank)}</td><td><PlayerIdentity entrant={entry.entrant}/></td><td>{numberOrDash(entry.gamesPlayed)}</td>
        <td>{numberOrDash(entry.gamesWon)}</td><td>{entry.winRate==null?'—':fa(entry.winRate)+'٪'}</td>
      </tr>)}</tbody></table>
    </article>)}</div>
  </section>;
}
function KnockoutPending({finalized}:{finalized:boolean}) {
  return <section id="p06-knockout"><h2>مراحل حذفی</h2>
    <p>{finalized?'در انتظار قرعه‌کشی رسمی مرحله حذفی.':'پس از نهایی‌شدن صعود دو بازیکن از هر گروه، قرعه‌کشی حذفی انجام می‌شود.'}</p>
    <ol className="p06-stage-list">{['یک‌هشتم نهایی','یک‌چهارم نهایی','نیمه‌نهایی','فینال','رده‌بندی'].map(stage=><li key={stage}>{stage}<small>در انتظار تعیین بازی‌ها</small></li>)}</ol>
  </section>;
}

export default function TournamentPublicationPage(){
  const params=new URLSearchParams(location.search),id=params.get('id'),origin=params.get('from');
  const [detail,setDetail]=useState<PublishedTournament>(),[listing,setListing]=useState<Listing[]>();
  const [error,setError]=useState(''),[archive,setArchive]=useState(params.get('view')==='archive');
  const [experience,setExperience]=useState<Experience|null|undefined>();
  const [experienceError,setExperienceError]=useState(false),[experienceRetry,setExperienceRetry]=useState(0);
  useEffect(()=>{
    if(!id)return;
    let alive=true,pending=false;
    setExperience(undefined);setExperienceError(false);
    async function refresh(){
      if(pending)return;
      pending=true;
      try{
        const data=await readTournamentExperience(id!);
        if(alive){setExperience(data);setExperienceError(false);}
      }catch{
        if(alive){setExperience(undefined);setExperienceError(true);}
      }finally{pending=false;}
    }
    const visible=()=>{if(!document.hidden)void refresh();};
    void refresh();
    window.addEventListener('focus',visible);
    document.addEventListener('visibilitychange',visible);
    const timer=window.setInterval(visible,15_000);
    return()=>{alive=false;clearInterval(timer);window.removeEventListener('focus',visible);document.removeEventListener('visibilitychange',visible);};
  },[id,experienceRetry]);
  const parent=id?publicationBack(id,origin,detail?.archived||detail?.status==='completed'||detail?.status==='cancelled'):publicDirectoryBack(null,archive?'archive':'active');
  useEffect(()=>{
    const abort=new AbortController();
    let pending=false;
    setDetail(undefined);setListing(undefined);setError('');
    async function refresh(){
      if(pending)return;
      pending=true;
      try{
        const response=await fetchTournamentApi('/api/published-tournaments'+(id?'?id='+encodeURIComponent(id):''),{signal:abort.signal});
        if(!response.ok)throw Error('نسخهٔ عمومی مسابقه در دسترس نیست.');
        const value=await response.json();
        if(!abort.signal.aborted){if(id)setDetail(value);else setListing(value);setError('');}
      }catch(e){if(!abort.signal.aborted)setError(e instanceof Error?e.message:'دریافت اطلاعات ناموفق بود.');}
      finally{pending=false;}
    }
    const visible=()=>{if(!document.hidden)void refresh();};
    void refresh();
    // Refresh only the already-public snapshot; publication permissions remain unchanged.
    const timer=window.setInterval(visible,30_000);
    window.addEventListener('focus',visible);
    return()=>{abort.abort();window.clearInterval(timer);window.removeEventListener('focus',visible);};
  },[id]);
  const hasPublishedSchedule=Boolean(detail?.groups?.length||detail?.bracket||detail?.groupMatches?.length||detail?.knockoutMatches?.length);
  const showDetailsFirst=!hasPublishedSchedule||experience?.registration_available===true;
  const eventDetails=detail&&!detail.archived&&detail.status!=='completed'&&detail.status!=='cancelled'&&<section className="p06-event-details" aria-label="اطلاعات و ثبت‌نام مسابقه">
        {experienceError?<><p role="alert">دریافت اطلاعات ثبت‌نام ناموفق بود.</p><button className="outline-button" type="button" onClick={()=>setExperienceRetry(n=>n+1)}>تلاش دوباره</button></>
          :experience===undefined?<p role="status">در حال دریافت اطلاعات ثبت‌نام…</p>
          :experience===null?<p role="status">اطلاعات تکمیلی این مسابقه در دسترس نیست.</p>
          :<>
            <p className="p06-registration-status" role="status">{statusLabel(experience)}</p>
            {experience.game&&<p>{persianDisplayText(experience.game)}</p>}
            {experience.description&&<p className="p06-event-copy">{persianDisplayText(experience.description)}</p>}
            {experience.registration_starts_at&&<p>شروع ثبت‌نام: {tehranDate.format(new Date(experience.registration_starts_at))}</p>}
            {experience.starts_at&&<p>شروع مسابقه: {tehranDate.format(new Date(experience.starts_at))}</p>}
            <p>ظرفیت: {experience.capacity==null?'نامحدود':fa(experience.capacity)}</p>
            {experience.prize&&<p className="p06-event-copy">جایزه: {persianDisplayText(experience.prize)}</p>}
            {experience.rules&&<details><summary>قوانین مسابقه</summary><p className="p06-event-copy">{persianDisplayText(experience.rules)}</p></details>}
            {experience.registration_available&&experience.status==='published'&&!experience.bracket&&<a className="gold-button p06-registration-link" href={publicationRegistrationLink(detail.id,origin)}>ثبت‌نام مسابقه</a>}
          </>}
      </section>;
  if(detail?.gameCode==='football'&&detail.groupDrawAllowed===false&&detail.groups?.length&&detail.seeding?.entries.length){
    return <><main className="public-site-content series4-public" dir="rtl"><TemporaryPageHeader backHref={parent.href} backLabel={parent.label}/>
      <FootballPublicDashboard detail={detail} details={eventDetails} error={error} prediction={import.meta.env.VITE_P07_PREDICTIONS==="true"?<a href={publicPredictionLink(detail.id,origin)}>پیش‌بینی مسابقه</a>:undefined}/>
    </main><PublicSiteFooter/></>;
  }
  return <><PublicSiteHeader current="tournaments"/><main className="p06-page" dir="rtl">
    <a className="outline-button" href={parent.href}>{parent.label}</a>
    <h1>{detail?.title||'مسابقات منتشرشده'}</h1>
    {detail&&import.meta.env.VITE_P07_PREDICTIONS==="true"&&<a href={publicPredictionLink(detail.id,origin)}>پیش‌بینی مسابقه</a>}
    {error&&<p role="alert">{error}</p>}
    {!detail&&!listing&&!error&&<p role="status">در حال دریافت اطلاعات…</p>}
    {listing&&<>
      <div className="p06-toolbar"><button type="button" className="outline-button" aria-pressed={!archive} onClick={()=>setArchive(false)}>مسابقات</button>
        <button type="button" className="outline-button" aria-pressed={archive} onClick={()=>setArchive(true)}>بایگانی</button></div>
      {listing.filter(event=>publicPublicationInArchive(event)===archive).map(event=><article key={event.id}><h2><a href={enginePublicationLink(event.id,archive?'publication-archive':'publication-active')}>{event.title}</a></h2>
        <p>{event.team?'تیمی':'انفرادی'} · {EVENT_STATUS[event.status]}</p></article>)}
      {!listing.some(event=>event.archived===archive)&&<p>مسابقه‌ای در این بخش منتشر نشده است.</p>}
    </>}
    {detail&&<>
      <p>{detail.team?'تیمی':'انفرادی'} · {detail.format==='groups_knockout'?'گروهی و حذفی':'حذفی مستقیم'} · {detail.archived?'بایگانی':EVENT_STATUS[detail.status]}</p>
      {showDetailsFirst&&eventDetails}
      {!detail.groups?.length&&!detail.bracket&&!detail.groupMatches?.length&&!detail.knockoutMatches?.length&&<p className="p06-no-matches">برنامه و نتایج هنوز در این صفحه منتشر نشده‌اند.</p>}
      {Boolean(detail.seeding?.entries.length)&&<nav className="p06-section-nav" aria-label="بخش‌های مسابقه"><a href="#p06-groups">گروه‌ها و بازی‌ها</a><a href="#p06-seeding">سیدبندی</a><a href="#p06-knockout">مراحل حذفی</a></nav>}
      {detail.groups?.length>0&&<section id="p06-groups"><h2>گروه‌ها، برنامه و نتایج</h2>{detail.groups.map(group=><article key={group.id}>
        <h3>گروه <bdi>{group.id}</bdi></h3>
        {!group.standings?.length&&<p>{group.entrants.map(entrantLabel).join('، ')}</p>}
        {group.standings?.length>0&&<table className={detail.seeding?'p06-football-standings':undefined}><thead><tr><th>رتبه</th><th>بازیکن</th><th>بازی</th>{detail.seeding&&<><th>برد/مساوی/باخت</th><th>تفاضل</th></>}<th>امتیاز</th></tr></thead>
          <tbody>{group.standings.map(row=><tr key={row.entrant.publicId}><td>{detail.seeding&&!row.played?'—':fa(row.rank)}</td><td><PlayerIdentity entrant={row.entrant}/>{!detail.groupFinalized&&group.securedQualifiers?.some(entrant=>entrant.publicId===row.entrant.publicId)&&<small className="p06-secured-qualification" aria-label="صعود قطعی"> ✓ صعود قطعی</small>}</td>
            <td>{fa(row.played??0)}</td>{detail.seeding&&<><td><bdi>{[row.wins,row.draws,row.losses].map(numberOrDash).join('/')}</bdi></td><td>{numberOrDash(row.scoreDifference)}</td></>}<td>{fa(row.points??0)}</td></tr>)}</tbody></table>}
        {group.qualifiers?.length>0&&<p>صعودکنندگان رسمی · {group.qualifiers.map(entrantLabel).join('، ')}</p>}
        <MatchList matches={detail.groupMatches?.filter(match=>match.groupId===group.id)??[]}/>
      </article>)}</section>}
      {detail.podium?.length>0&&<section><h2>رده‌بندی نهایی</h2><ol>{detail.podium.map(row=><li key={row.placement}>
        رتبهٔ {fa(row.placement)} · {row.entrants.map(entrantLabel).join('، ')}</li>)}</ol></section>}
      {!!detail.seeding?.entries.length&&<Seeding entries={detail.seeding.entries}/>}
      {!!detail.seeding?.entries.length&&!detail.bracket&&!detail.knockoutMatches?.length&&<KnockoutPending finalized={detail.groupFinalized===true}/>}
      {detail.bracket&&<span id="p06-knockout"/>}
      {detail.bracket&&<PublicKnockoutDiagram bracket={publicBracketForDiagram(detail.bracket)}/>}
      {detail.knockoutMatches?.length>0&&<section><h2>برنامه و نتایج حذفی</h2><MatchList matches={detail.knockoutMatches}/></section>}
      {!detail.seeding?.entries.length&&<>{detail.roster?.length>0&&<section><h2>{detail.team?'تیم‌ها':'بازیکنان'}</h2><ul className="p06-roster">
        {detail.roster.map(entrant=><li key={entrant.publicId}><strong><bdi>{entrantLabel(entrant)}</bdi></strong>
          {entrant.members?.length>0&&<ul>{entrant.members.map((member,i)=><li key={i}><bdi>{member.name}</bdi> {member.captain?'· کاپیتان':''}</li>)}</ul>}
        </li>)}</ul></section>}</>}
      {!showDetailsFirst&&eventDetails}
    </>}
  </main><PublicSiteFooter/></>;
}


