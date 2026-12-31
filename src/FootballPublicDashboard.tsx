import {useState,type CSSProperties,type ReactNode} from 'react';
import {entrantLabel,footballGroupLabel,matchLabels,EVENT_STATUS,type PublishedMatch,type PublishedTournament} from './publishedTournament';
import type {PublicEntrant,TournamentSlot} from './tournamentReadModel';
import PublicKnockoutDiagram from './PublicKnockoutDiagram';
import {publicBracketForDiagram} from './publicTournamentReadAdapter';
import './footballPublicDashboard.css';

const fa=(n:number|null|undefined)=>n==null?'—':n.toLocaleString('fa-IR');
const groupName=(id:string)=>footballGroupLabel('football',id);
const panel:CSSProperties={width:'100%',maxWidth:1050,boxSizing:'border-box',margin:'18px auto',padding:14,border:'1px solid #8c6a34',borderRadius:15,background:'linear-gradient(145deg,rgba(36,29,18,.97),rgba(15,16,18,.98))',color:'#f4ead2',minWidth:0};
const card:CSSProperties={border:'1px solid #59472a',borderRadius:11,padding:11,background:'rgba(12,13,15,.86)',minWidth:0,boxSizing:'border-box'};
const stages=[['R16','یک‌هشتم نهایی'],['R8','یک‌چهارم نهایی'],['R4','نیمه‌نهایی'],['third_place','رده‌بندی'],['final','فینال']] as const;
const stageOf=(stage:string)=>({round16:'R16',quarter:'R8',semi:'R4',THIRD:'third_place',R2:'final'} as Record<string,string>)[stage]||stage;
const dayKey=(match:PublishedMatch)=>match.scheduledAt?new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Tehran',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(match.scheduledAt)):match.scheduledDate||'';
const dateLabel=(date:string)=>date?new Date(date+'T12:00:00').toLocaleDateString('fa-IR',{dateStyle:'long',timeZone:'Asia/Tehran'}):'تاریخ تعیین نشده';
const timeLabel=(match:PublishedMatch)=>match.scheduledAt?new Date(match.scheduledAt).toLocaleString('fa-IR',{timeZone:'Asia/Tehran',dateStyle:'short',timeStyle:'short'}):dateLabel(match.scheduledDate||'');
const slotLabel=(slot:TournamentSlot,fallback:string)=>slot.kind==='group_rank'?'نفر '+fa(slot.rank)+' گروه '+groupName(slot.groupId):slot.kind==='bye'?'صعود مستقیم':fallback;

function Identity({entrant,fallback}:{entrant?:PublicEntrant;fallback?:string}){
 return <span className="football-identity"><bdi>{entrant?entrantLabel(entrant):fallback||'در انتظار تعیین'}</bdi>{entrant?.platoId&&<bdi dir="ltr" className="football-id">{entrant.platoId}</bdi>}</span>;
}
function Contestants({match}:{match:PublishedMatch}){
 const labels=matchLabels(match);
 const [a,b]=match.slots;
 const scores=match.result?.scores;
 const score=scores&&scores[0]!=null&&scores[1]!=null?fa(scores[1])+' : '+fa(scores[0]):match.status==='completed'&&!match.result?.winnerPublicId?'عدم حضور دوطرفه':'VS';
 // RTL sides are A on the right, B on the left; score order follows that visual alignment.
 return <><Identity entrant={a.entrant} fallback={slotLabel(a,labels[0])}/><strong className="series4-score" dir="ltr" aria-label={scores&&scores[0]!=null&&scores[1]!=null?labels[0]+': '+fa(scores[0])+'؛ '+labels[1]+': '+fa(scores[1]):undefined}>{score}</strong><Identity entrant={b.entrant} fallback={slotLabel(b,labels[1])}/></>;
}
function Fixture({match,index}:{match:PublishedMatch;index:number}){
 return <article className="series4-fixture"><div><span>{match.groupId?'گروه '+groupName(match.groupId)+' · ':''}{match.round!=null?'دور '+fa(match.round)+' · ':''}بازی {fa(index+1)}</span><time dateTime={match.scheduledAt||match.scheduledDate}>{timeLabel(match)}</time></div><div className="series4-contestants"><Contestants match={match}/></div></article>;
}
const tabs=[['groups','گروه‌ها و جدول‌ها'],['seeding','سیدبندی'],['schedule','برنامه و نتایج'],['bracket','مسیر تا قهرمانی']] as const;
type Tab=typeof tabs[number][0];
export default function FootballPublicDashboard({detail,details,error,prediction}:{detail:PublishedTournament;details?:ReactNode;error?:string;prediction?:ReactNode}){
 const [tab,setTab]=useState<Tab>('groups');
 const [expanded,setExpanded]=useState<Record<string,boolean>>({});
 const groups=detail.groups||[],seed=detail.seeding?.entries||[];
 const fixtures=[...(detail.groupMatches||[])].sort((a,b)=>dayKey(a).localeCompare(dayKey(b))||(a.round??0)-(b.round??0)||(a.groupId||'').localeCompare(b.groupId||'')||a.matchId.localeCompare(b.matchId));
 const buckets=new Map<string,PublishedMatch[]>();
 for(const match of fixtures){const key=dayKey(match)||'round-'+(match.round??0);const list=buckets.get(key)||[];list.push(match);buckets.set(key,list);}
 const knockout=detail.knockoutMatches||[];
 const pots=[...new Set(seed.map(entry=>entry.pot))].sort((a,b)=>a-b);
 function roundCard(key:string,label:string,list:PublishedMatch[],compact:boolean){
  const dates=[...new Set(list.map(dayKey).filter(Boolean))].sort();
  return <section key={key} style={card}><div className="series4-round-heading"><div><h2>{label}</h2><span>{dates.length?dates.map(dateLabel).join('، '):'تاریخ تعیین نشده'}</span></div><b>{list.length?fa(list.length)+' مسابقه':'در انتظار تعیین بازی‌ها'}</b></div>
   {list.length===0?<p className="football-muted">{detail.groupFinalized?'در انتظار قرعه‌کشی رسمی مرحلهٔ حذفی.':'پس از نهایی‌شدن صعود دو بازیکن از هر گروه، قرعه‌کشی حذفی انجام می‌شود.'}</p>:compact?<div className="series4-knockout-list">{list.map((match,i)=><article key={match.matchId}><span className="series4-match-number">{fa(i+1)}</span><Contestants match={match}/></article>)}</div>:<div className="series4-fixture-grid">{list.map((match,i)=><Fixture key={match.matchId} match={match} index={i}/>)}</div>}
  </section>;
 }
 return <section className="football-public-panel" style={panel} aria-labelledby="football-public-title">
  <header className="series4-title"><p>PLATO LAND · لیگ رسمی فوتبال</p><h1 id="football-public-title">{detail.title}</h1><p>{detail.archived?'بایگانی':EVENT_STATUS[detail.status]||detail.status} · گروه‌ها، جدول‌ها، برنامهٔ مسابقات، نتایج و مسیر قهرمانی</p></header>
  {prediction}
  {error&&<p role="alert" className="football-muted">{error}</p>}
  <nav className="series4-tabs football-tabs" role="tablist" aria-label="بخش‌های مسابقه">{tabs.map(([key,label])=><button type="button" key={key} id={'football-tab-'+key} role="tab" aria-selected={tab===key} aria-controls={'football-panel-'+key} onClick={()=>setTab(key)}>{label}</button>)}</nav>
  <div role="tabpanel" id={'football-panel-'+tab} aria-labelledby={'football-tab-'+tab}>
  {tab==='groups'&&<div className="series4-section-list">
   <p className="football-muted">فقط برد و باخت · هر برد ۳ امتیاز · دو نفر از هر گروه صعود می‌کنند.</p>
   {groups.map(group=><section key={group.id} style={card}><h2>گروه {groupName(group.id)}</h2>
    <div className="series4-table-wrap"><table className="series4-standings football-standings"><colgroup><col style={{width:'8%'}}/><col style={{width:'32%'}}/><col style={{width:'10%'}}/><col style={{width:'9%'}}/><col style={{width:'9%'}}/><col style={{width:'11%'}}/><col style={{width:'10%'}}/><col style={{width:'11%'}}/></colgroup><thead><tr>{['رتبه','بازیکن','بازی','برد','باخت','امتیاز','گل زده','تفاضل'].map(label=><th key={label} scope="col">{label}</th>)}</tr></thead><tbody>
     {(group.standings||[]).map(row=><tr key={row.entrant.publicId||row.entrant.platoId}><td>{fa(row.rank)}</td><td><Identity entrant={row.entrant}/>{!detail.groupFinalized&&group.securedQualifiers?.some(entrant=>entrant.publicId===row.entrant.publicId)&&<small className="football-secured-qualification" aria-label="صعود قطعی">✓ صعود قطعی</small>}</td><td>{fa(row.played)}</td><td>{fa(row.wins)}</td><td>{fa(row.losses)}</td><td>{fa(row.points)}</td><td>{fa(row.scoreFor)}</td><td>{fa(row.scoreDifference)}</td></tr>)}
     {!group.standings?.length&&group.entrants.map(entrant=><tr key={entrant.publicId||entrant.platoId}><td>—</td><td><Identity entrant={entrant}/></td>{Array.from({length:6},(_,i)=><td key={i}>—</td>)}</tr>)}
    </tbody></table></div>
    {!!group.qualifiers?.length&&<div className="football-qualifiers"><strong>صعودکنندگان رسمی</strong>{group.qualifiers.map(entrant=><Identity key={entrant.publicId||entrant.platoId} entrant={entrant}/>)}</div>}
   </section>)}
  </div>}
  {tab==='seeding'&&<div className="series4-section-list"><p className="football-muted">سیدبندی رسمی بر اساس درصد برد فوتبال پیش از قرعه‌کشی.</p>{pots.map(pot=><section key={pot} style={card}><h2>سید {fa(pot)}</h2><div className="series4-table-wrap"><table className="series4-standings football-seeds"><colgroup><col style={{width:'12%'}}/><col style={{width:'40%'}}/><col style={{width:'16%'}}/><col style={{width:'16%'}}/><col style={{width:'16%'}}/></colgroup><thead><tr>{['رتبه','بازیکن','بازی','برد','درصد برد'].map(label=><th key={label} scope="col">{label}</th>)}</tr></thead><tbody>{seed.filter(entry=>entry.pot===pot).map(entry=><tr key={entry.rank}><td>{fa(entry.rank)}</td><td><Identity entrant={entry.entrant}/></td><td>{fa(entry.gamesPlayed)}</td><td>{fa(entry.gamesWon)}</td><td>{entry.winRate==null?'—':fa(entry.winRate)+'٪'}</td></tr>)}</tbody></table></div></section>)}</div>}
  {tab==='schedule'&&<div className="series4-section-list">{[...buckets].map(([key,list],index)=><section key={key} style={card}><button type="button" className="series4-round-heading football-day-toggle" aria-expanded={!!expanded[key]} aria-controls={'football-day-'+index} onClick={()=>setExpanded(old=>({...old,[key]:!old[key]}))}><span><strong>{key.startsWith('round-')?'دور '+fa(list[0].round)+' مرحلهٔ گروهی':'روز '+fa(index+1)+' مرحلهٔ گروهی'}</strong><br/>{dateLabel(key.startsWith('round-')?'':key)}</span><b>{fa(list.length)} مسابقه {expanded[key]?'▴':'▾'}</b></button><div id={'football-day-'+index} hidden={!expanded[key]}>{expanded[key]&&<div className="series4-fixture-grid">{list.map((match,i)=><Fixture key={match.matchId} match={match} index={i}/>)}</div>}</div></section>)}{stages.map(([key,label])=>roundCard(key,label,knockout.filter(match=>stageOf(match.stage)===key),false))}</div>}
  {tab==='bracket'&&<div className="series4-section-list">{stages.map(([key,label])=>roundCard(key,label,knockout.filter(match=>stageOf(match.stage)===key),true))}
   {detail.bracket&&<details style={card}><summary>نمایش نمودار حذفی</summary><PublicKnockoutDiagram bracket={publicBracketForDiagram(detail.bracket)}/></details>}
   {!!detail.podium?.length&&<section style={card}><h2>رده‌بندی نهایی</h2>{detail.podium.map(row=><p key={row.placement}>رتبهٔ {fa(row.placement)} · {row.entrants.map(entrantLabel).join('، ')}</p>)}</section>}
  </div>}
  </div>
  {details&&<details className="football-event-details" style={card}><summary>اطلاعات و قوانین مسابقه</summary>{details}</details>}
 </section>;
}
