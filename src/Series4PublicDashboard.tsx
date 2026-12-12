import React,{useEffect,useMemo,useRef,useState} from 'react';
import TemporaryPageHeader from './TemporaryPageHeader';
import {supabase} from './supabase';
import {trackDataRead} from './publicReadCache';

type Player={plato_id:string};
type Group={name:string;players:Player[]};
type Fixture={match_id:string;match_date:string;round_no:number;group_name:string;match_no:number;player_a_plato_id:string;player_b_plato_id:string;result_status:'pending'|'completed'|'double_no_show';score_a:number|null;score_b:number|null;updated_at?:string};
type Slot={plato_id:string;group:string;rank:number;label:string};
type Match={id:string;a:Slot;b:Slot};
type Progression={id:string;fromA:string;fromB:string};
type SavedBracket={mode?:string;resolvedSlots?:Record<string,string>;firstRound:Match[];laterRounds:Progression[][];thirdPlace?:Progression};
type Score={match_id:string;score_a:number;score_b:number};
export type PublicData={active:boolean;groups:Group[];fixtures:Fixture[];bracket:SavedBracket|null;scores:Score[];schedule:{dates:Record<string,string>}|null};
type Standing={plato_id:string;played:number;wins:number;losses:number;points:number;setsFor:number;setsAgainst:number;diff:number;rank?:number};

const fa=(n:number)=>n.toLocaleString('fa-IR');
const groupsOrder='ABCDEFGH'.split('');
const stageLabel:Record<string,string>={R16:'یک‌هشتم نهایی',R8:'یک‌چهارم نهایی',R4:'نیمه‌نهایی',THIRD:'رده‌بندی',R2:'فینال'};
const panel:React.CSSProperties={width:'100%',maxWidth:1050,boxSizing:'border-box',margin:'18px auto',padding:14,border:'1px solid #8c6a34',borderRadius:15,background:'linear-gradient(145deg,rgba(36,29,18,.97),rgba(15,16,18,.98))',color:'#f4ead2',minWidth:0};
const card:React.CSSProperties={border:'1px solid #59472a',borderRadius:11,padding:11,background:'rgba(12,13,15,.86)',minWidth:0,boxSizing:'border-box'};
const muted:React.CSSProperties={color:'#bfb39b',fontSize:11,lineHeight:1.8};
const gold='#e4c77e';
const publicKey='series4-active-dashboard-v2';

function calculateStandings(group:string,players:Player[],fixtures:Fixture[]):Standing[]{
 const empty=(plato_id:string):Standing=>({plato_id,played:0,wins:0,losses:0,points:0,setsFor:0,setsAgainst:0,diff:0});
 const map=new Map<string,Standing>(players.map(p=>[p.plato_id,empty(p.plato_id)]));
 const get=(id:string)=>{if(!map.has(id))map.set(id,empty(id));return map.get(id)!};
 for(const f of fixtures.filter(x=>x.group_name===group)){
  const a=get(f.player_a_plato_id),b=get(f.player_b_plato_id);
  if(f.result_status!=='pending'){a.played++;b.played++;}
  if(f.result_status==='completed'&&f.score_a!==null&&f.score_b!==null){
   a.setsFor+=f.score_a;a.setsAgainst+=f.score_b;b.setsFor+=f.score_b;b.setsAgainst+=f.score_a;
   if(f.score_a>f.score_b){a.wins++;a.points+=3;b.losses++;}else{b.wins++;b.points+=3;a.losses++;}
  }
 }
 const ranked=[...map.values()].map(x=>({...x,diff:x.setsFor-x.setsAgainst})).sort((a,b)=>b.points-a.points||b.diff-a.diff||b.setsFor-a.setsFor||a.plato_id.localeCompare(b.plato_id,'en'));
 const result:Standing[]=[];
 for(let start=0;start<ranked.length;){
  let end=start+1;
  while(end<ranked.length&&ranked[start].points===ranked[end].points&&ranked[start].diff===ranked[end].diff&&ranked[start].setsFor===ranked[end].setsFor)end++;
  const tied=ranked.slice(start,end);
  if(tied.length===2){
   const direct=fixtures.find(f=>f.group_name===group&&f.result_status==='completed'&&f.score_a!==null&&f.score_b!==null&&
    ((f.player_a_plato_id===tied[0].plato_id&&f.player_b_plato_id===tied[1].plato_id)||(f.player_b_plato_id===tied[0].plato_id&&f.player_a_plato_id===tied[1].plato_id)));
   if(direct){const winner=direct.score_a!>direct.score_b!?direct.player_a_plato_id:direct.player_b_plato_id;if(winner===tied[1].plato_id)tied.reverse();result.push({...tied[0],rank:start+1},{...tied[1],rank:start+2});start=end;continue;}
  }
  result.push(...tied.map(x=>({...x,rank:start+1})));start=end;
 }
 return result;
}

function stageFromId(id:string){return id.split('-')[0];}
function dateLabel(value?:string){return value?new Date(value+'T12:00:00').toLocaleDateString('fa-IR',{dateStyle:'long'}):'تاریخ تعیین نشده';}

export default function Series4PublicDashboard({fixtureData}:{fixtureData?:PublicData}={}){
 const [data,setData]=useState<PublicData|null>(fixtureData||null),[loading,setLoading]=useState(!fixtureData),[failed,setFailed]=useState(false),[retry,setRetry]=useState(0);
 const [tab,setTab]=useState<'groups'|'schedule'|'bracket'>('groups');
 const [expandedDays,setExpandedDays]=useState<Record<string,boolean>>({});
 const tabRefs=useRef<Partial<Record<typeof tab,HTMLButtonElement>>>({});
 useEffect(()=>{
  if(fixtureData){setData(fixtureData);setFailed(false);setLoading(false);return}
  let live=true;
  async function load(){
   try{
    if(!supabase)throw new Error('Public API unavailable');
    const result=await trackDataRead(()=>supabase!.rpc('plato_temp_public_series4_active'));
    if(result.error||!result.data)throw result.error||new Error('No public event');
    if(live){setData(result.data as PublicData);setFailed(false);}
   }catch{if(live)setFailed(true);}
   finally{if(live)setLoading(false);}
  }
  setLoading(!data);void load();window.addEventListener('focus',load);
  return()=>{live=false;window.removeEventListener('focus',load);};
 },[fixtureData,retry]);

 const fixtures=useMemo(()=>[...(data?.fixtures||[])].sort((a,b)=>a.match_date.localeCompare(b.match_date)||a.group_name.localeCompare(b.group_name)||a.match_no-b.match_no),[data]);
 const standings=useMemo(()=>data?groupsOrder.map(group=>({group,players:calculateStandings(group,data.groups.find(g=>g.name===group)?.players||[],fixtures)})):[],[data,fixtures]);
 const groupDates=useMemo(()=>[...new Set(fixtures.map(x=>x.match_date))].sort(),[fixtures]);
 const groupStageComplete=fixtures.length===48&&fixtures.every(x=>x.result_status!=='pending');
 const qualifierBySlot=useMemo(()=>{
  const map=new Map<string,string>();
  if(!groupStageComplete)return map;
  for(const {group,players} of standings)for(const player of players)if(player.rank===1||player.rank===2)map.set(group+player.rank,player.plato_id);
  return map;
 },[groupStageComplete,standings]);
 const resolvedQualifiers=data?.bracket?.resolvedSlots;
 const slots=useMemo(()=>{
  const map=new Map<string,string>();
  if(resolvedQualifiers){for(const [key,value] of Object.entries(resolvedQualifiers))map.set(key,value);}
  else for(const [key,value] of qualifierBySlot)map.set(key,value);
  return map;
 },[resolvedQualifiers,qualifierBySlot]);
 const knockout=useMemo(()=>{
  if(!data?.bracket)return [];
  const playersByMatch=new Map<string,[string|null,string|null]>();
  const scores=new Map(data.scores.map(score=>[score.match_id,score]));
  for(const match of data.bracket.firstRound){playersByMatch.set(match.id,[slots.get(match.a.group+match.a.rank)||null,slots.get(match.b.group+match.b.rank)||null]);}
  const winner=(id:string,loser=false):string|null=>{
   const players=playersByMatch.get(id),score=scores.get(id);
   if(!players||!score||!players[0]||!players[1]||score.score_a===score.score_b)return null;
   return players[(score.score_a>score.score_b)!==loser?0:1];
  };
  const rows:{id:string;stage:string;a:string|null;b:string|null;sourceA?:string;sourceB?:string;score?:Score}[]=[];
  for(const match of data.bracket.firstRound){const [a,b]=playersByMatch.get(match.id)!;rows.push({id:match.id,stage:'R16',a,b,score:scores.get(match.id)});}
  for(const round of data.bracket.laterRounds)for(const match of round){const a=winner(match.fromA),b=winner(match.fromB);playersByMatch.set(match.id,[a,b]);rows.push({id:match.id,stage:stageFromId(match.id),a,b,sourceA:match.fromA,sourceB:match.fromB,score:scores.get(match.id)});}
  const third=data.bracket.thirdPlace;
  if(third){const a=winner(third.fromA,true),b=winner(third.fromB,true);rows.push({id:third.id,stage:'THIRD',a,b,sourceA:third.fromA,sourceB:third.fromB,score:scores.get(third.id)});}
  return rows;
 },[data,slots]);
 const tabs:[typeof tab,string][]=[['groups','گروه‌ها و جدول‌ها'],['schedule','برنامه و نتایج'],['bracket','مسیر تا قهرمانی']];
 function slotLabel(matchId:string,side:'a'|'b',player:string|null,source?:string){
  if(player)return player;
  if(matchId.startsWith('R16-')){const first=data?.bracket?.firstRound.find(x=>x.id===matchId);const slot=first?.[side];return slot?`نفر ${slot.rank===1?'اول':slot.rank===2?'دوم':fa(slot.rank)} گروه ${slot.group}`:'جایگاه صعود';}
  if(matchId==='THIRD-1')return `بازندهٔ بازی ${source||'نیمه‌نهایی'}`;
  return `برندهٔ بازی ${source||'مرحلهٔ قبل'}`;
 }
 return <main className="public-site-content series4-public" dir="rtl"><TemporaryPageHeader backHref="/competitions" backLabel="بازگشت به مسابقات"/>
  <section style={panel} aria-labelledby="series4-title">
   <header className="series4-title"><p>PLATO LAND · لیگ رسمی تخته‌نرد</p><h1 id="series4-title">سری چهارم</h1><p>گروه‌ها، جدول‌ها، برنامهٔ مسابقات، نتایج و مسیر قهرمانی</p></header>
   <nav className="series4-tabs" role="tablist" aria-label="بخش‌های مسابقه">{tabs.map(([key,label])=><button key={key} ref={node=>{if(node)tabRefs.current[key]=node;}} type="button" role="tab" aria-selected={tab===key} onClick={()=>setTab(key)}>{label}</button>)}</nav>
   {loading&&<p role="status" style={muted}>در حال دریافت اطلاعات مسابقه…</p>}
   {failed&&<section style={card} role="alert"><p>بارگذاری اطلاعات مسابقه ناموفق بود. اطلاعات خصوصی یا تأییدنشده نمایش داده نمی‌شود.</p><button type="button" onClick={()=>setRetry(x=>x+1)} className="series4-action">تلاش دوباره</button></section>}
   {!loading&&!failed&&data&&<>
    {tab==='groups'&&<div className="series4-section-list">{standings.map(({group,players})=><section key={group} style={card}><h2>{`گروه ${group}`}</h2><p className="series4-table-hint">برای خواندن همهٔ ستون‌ها در نمایشگر باریک، جدول را افقی جابه‌جا کن.</p><div className="series4-table-wrap" role="region" aria-label={`جدول گروه ${group}`} tabIndex={0}><table className="series4-standings"><colgroup><col style={{width:'52px'}}/><col style={{width:'180px'}}/><col style={{width:'64px'}}/><col style={{width:'64px'}}/><col style={{width:'64px'}}/><col style={{width:'74px'}}/><col style={{width:'80px'}}/><col style={{width:'80px'}}/><col style={{width:'74px'}}/></colgroup><thead><tr>{['رتبه','Plato ID','بازی','برد','باخت','امتیاز','ست برده','ست باخته','تفاضل ست'].map(x=><th key={x}>{x}</th>)}</tr></thead><tbody>{players.map((p,i)=><tr key={p.plato_id}><td>{fa(p.rank??i+1)}</td><td dir="ltr"><bdi>{p.plato_id}</bdi></td><td>{fa(p.played)}</td><td>{fa(p.wins)}</td><td>{fa(p.losses)}</td><td>{fa(p.points)}</td><td>{fa(p.setsFor)}</td><td>{fa(p.setsAgainst)}</td><td>{fa(p.diff)}</td></tr>)}</tbody></table></div></section>)}</div>}
    {tab==='schedule'&&<div className="series4-section-list">
     {groupDates.map((date,index)=>{const daily=fixtures.filter(x=>x.match_date===date);return <section key={date} style={card}><button type="button" className="series4-round-heading" style={{width:"100%",background:"transparent",border:0,color:"inherit",textAlign:"right",cursor:"pointer",fontFamily:"inherit"}} aria-expanded={!!expandedDays[date]} aria-controls={`series4-day-${date}`} onClick={()=>setExpandedDays(old=>({...old,[date]:!old[date]}))}><span><strong>روز {fa(index+1)} مرحلهٔ گروهی</strong><br/><span>{dateLabel(date)}</span></span><b>{fa(daily.length)} مسابقه {expandedDays[date]?"▴":"▾"}</b></button><div id={`series4-day-${date}`} hidden={!expandedDays[date]}>{expandedDays[date]&&<div className="series4-fixture-grid">{daily.map(m=><article key={m.match_id} className="series4-fixture"><div><span>گروه {m.group_name} · دور {fa(m.round_no)} · بازی {fa(m.match_no)}</span><time dateTime={m.match_date}>{dateLabel(m.match_date)}</time></div><div className="series4-contestants"><bdi dir="ltr">{m.player_a_plato_id}</bdi><strong>{m.result_status==='completed'?`${fa(m.score_a??0)} : ${fa(m.score_b??0)}`:m.result_status==='double_no_show'?'عدم حضور دوطرفه':'VS'}</strong><bdi dir="ltr">{m.player_b_plato_id}</bdi></div></article>)}</div>}</div></section>})}
     {data.bracket&&(['R16','R8','R4','THIRD','R2'] as const).map(stage=>{const rows=knockout.filter(m=>m.stage===stage);const scheduleDate=data.schedule?.dates?.[stage];return <section key={stage} style={card}><div className="series4-round-heading"><div><h2>{stageLabel[stage]}</h2><span>{dateLabel(scheduleDate)}</span></div><b>{fa(rows.length)} مسابقه</b></div><div className="series4-fixture-grid">{rows.map((m,i)=><article key={m.id} className="series4-fixture"><div><span>بازی {fa(i+1)} · {m.id}</span><time>{scheduleDate?dateLabel(scheduleDate):'برنامه‌ریزی نشده'}</time></div><div className="series4-contestants"><bdi>{slotLabel(m.id,'a',m.a,m.sourceA)}</bdi><strong>{m.score?`${fa(m.score.score_a)} : ${fa(m.score.score_b)}`:'VS'}</strong><bdi>{slotLabel(m.id,'b',m.b,m.sourceB)}</bdi></div></article>)}</div></section>})}
    </div>}
    {tab==='bracket'&&<div className="series4-section-list">{!data.bracket&&<section style={card}><p style={muted}>براکت ذخیره‌شده هنوز برای نمایش در دسترس نیست.</p></section>}{data.bracket&&<>
      {(['R16','R8','R4','THIRD','R2'] as const).map(stage=>{const rows=knockout.filter(m=>m.stage===stage);return <section key={stage} style={card}><div className="series4-round-heading"><div><h2>{stageLabel[stage]}</h2><span>{data.schedule?.dates?.[stage]?dateLabel(data.schedule.dates[stage]):'تاریخ تعیین نشده'}</span></div><b>{fa(rows.length)} مسابقه</b></div><div className="series4-knockout-list">{rows.map((m,i)=><article key={m.id}><span className="series4-match-number">{fa(i+1)}</span><div className="series4-side"><bdi>{slotLabel(m.id,'a',m.a,m.sourceA)}</bdi>{m.sourceA&&<small>از {m.sourceA}</small>}</div><strong className="series4-score">{m.score?`${fa(m.score.score_a)} : ${fa(m.score.score_b)}`:'VS'}</strong><div className="series4-side"><bdi>{slotLabel(m.id,'b',m.b,m.sourceB)}</bdi>{m.sourceB&&<small>از {m.sourceB}</small>}</div></article>)}</div></section>})}
     </>}</div>}
   </>}
  </section>
 </main>;
}
