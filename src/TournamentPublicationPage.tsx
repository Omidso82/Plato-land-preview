import {enginePublicationLink,publicationBack,publicPredictionLink,publicDirectoryBack} from './engineNavigation';
import { fetchTournamentApi } from './tournamentApi';
import { useEffect, useState } from 'react';
import { entrantLabel, EVENT_STATUS, matchLabels, matchWhen, stageLabel,
  type PublishedMatch, type PublishedTournament } from './publishedTournament';
import { publicBracketForDiagram } from './publicTournamentReadAdapter';
import PublicKnockoutDiagram from './PublicKnockoutDiagram';
import PublicSiteHeader,{PublicSiteFooter} from './PublicSiteHeader';
import './tournamentPublication.css';

type Listing = Pick<PublishedTournament,'id'|'title'|'archived'|'status'|'team'>;
const fa = (value:number) => Number(value).toLocaleString('fa-IR');

function MatchList({ matches }: { matches:PublishedMatch[] }) {
  if(!matches.length)return null;
  return <ul className="p06-matches">{matches.map(match=>{
    const [a,b]=matchLabels(match);
    const result=match.result;
    const winner=result?.winnerPublicId?match.slots.find(slot=>slot.entrant?.publicId===result.winnerPublicId)?.entrant:undefined;
    return <li key={match.matchId}>
      <p>{stageLabel(match.stage)} {match.groupId&&<bdi>{match.groupId}</bdi>} · {matchWhen(match)}</p>
      <div className="p06-pair">
        <span><bdi>{a}</bdi>{result&&<strong aria-label={'امتیاز '+a}>{result.scores[0]===null?'—':fa(result.scores[0])}</strong>}</span>
        <span><bdi>{b}</bdi>{result&&<strong aria-label={'امتیاز '+b}>{result.scores[1]===null?'—':fa(result.scores[1])}</strong>}</span>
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

export default function TournamentPublicationPage(){
  const params=new URLSearchParams(location.search),id=params.get('id'),origin=params.get('from');
  const [detail,setDetail]=useState<PublishedTournament>(),[listing,setListing]=useState<Listing[]>();
  const [error,setError]=useState(''),[archive,setArchive]=useState(params.get('view')==='archive');
  const parent=id?publicationBack(id,origin,detail?.archived||detail?.status==='completed'||detail?.status==='cancelled'):publicDirectoryBack(null,archive?'archive':'active');
  useEffect(()=>{
    const abort=new AbortController();
    fetchTournamentApi('/api/published-tournaments'+(id?'?id='+encodeURIComponent(id):''),{signal:abort.signal})
      .then(async response=>{
        if(!response.ok)throw Error('نسخهٔ عمومی مسابقه در دسترس نیست.');
        const value=await response.json();
        if(!abort.signal.aborted){if(id)setDetail(value);else setListing(value)}
      }).catch(e=>{if(!abort.signal.aborted)setError(e.message)});
    return()=>abort.abort();
  },[id]);
  return <><PublicSiteHeader current="tournaments"/><main className="p06-page" dir="rtl">
    <a className="outline-button" href={parent.href}>{parent.label}</a>
    <h1>{detail?.title||'مسابقات منتشرشده'}</h1>
    {detail&&import.meta.env.VITE_P07_PREDICTIONS==="true"&&<a href={publicPredictionLink(detail.id,origin)}>پیش‌بینی مسابقه</a>}
    {error&&<p role="alert">{error}</p>}
    {!detail&&!listing&&!error&&<p role="status">در حال دریافت اطلاعات…</p>}
    {listing&&<>
      <div className="p06-toolbar"><button type="button" className="outline-button" aria-pressed={!archive} onClick={()=>setArchive(false)}>مسابقات</button>
        <button type="button" className="outline-button" aria-pressed={archive} onClick={()=>setArchive(true)}>بایگانی</button></div>
      {listing.filter(event=>event.archived===archive).map(event=><article key={event.id}><h2><a href={enginePublicationLink(event.id,archive?'publication-archive':'publication-active')}>{event.title}</a></h2>
        <p>{event.team?'تیمی':'انفرادی'} · {EVENT_STATUS[event.status]}</p></article>)}
      {!listing.some(event=>event.archived===archive)&&<p>مسابقه‌ای در این بخش منتشر نشده است.</p>}
    </>}
    {detail&&<>
      <p>{detail.team?'تیمی':'انفرادی'} · {detail.format==='groups_knockout'?'گروهی و حذفی':'حذفی مستقیم'} · {detail.archived?'بایگانی':EVENT_STATUS[detail.status]}</p>
      {detail.roster?.length>0&&<section><h2>{detail.team?'تیم‌ها':'بازیکنان'}</h2><ul className="p06-roster">
        {detail.roster.map(entrant=><li key={entrant.publicId}><strong><bdi>{entrantLabel(entrant)}</bdi></strong>
          {entrant.members?.length>0&&<ul>{entrant.members.map((member,i)=><li key={i}><bdi>{member.name}</bdi> {member.captain?'· کاپیتان':''}</li>)}</ul>}
        </li>)}</ul></section>}
      {detail.groups?.length>0&&<section><h2>گروه‌ها، برنامه و نتایج</h2>{detail.groups.map(group=><article key={group.id}>
        <h3>گروه <bdi>{group.id}</bdi></h3>
        <p>{group.entrants.map(entrantLabel).join('، ')}</p>
        {group.standings?.length>0&&<table><thead><tr><th>رتبه</th><th>شرکت‌کننده</th><th>بازی</th><th>امتیاز</th></tr></thead>
          <tbody>{group.standings.map(row=><tr key={row.entrant.publicId}><td>{fa(row.rank)}</td><td><bdi>{entrantLabel(row.entrant)}</bdi></td>
            <td>{fa(row.played??0)}</td><td>{fa(row.points??0)}</td></tr>)}</tbody></table>}
        {group.qualifiers?.length>0&&<p>صعودکنندگان رسمی · {group.qualifiers.map(entrantLabel).join('، ')}</p>}
        <MatchList matches={detail.groupMatches?.filter(match=>match.groupId===group.id)??[]}/>
      </article>)}</section>}
      {detail.podium?.length>0&&<section><h2>رده‌بندی نهایی</h2><ol>{detail.podium.map(row=><li key={row.placement}>
        رتبهٔ {fa(row.placement)} · {row.entrants.map(entrantLabel).join('، ')}</li>)}</ol></section>}
      {detail.bracket&&<PublicKnockoutDiagram bracket={publicBracketForDiagram(detail.bracket)}/>}
      {detail.knockoutMatches?.length>0&&<section><h2>برنامه و نتایج حذفی</h2><MatchList matches={detail.knockoutMatches}/></section>}
    </>}
  </main><PublicSiteFooter/></>;
}
