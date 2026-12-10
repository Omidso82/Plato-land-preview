import React,{useEffect,useMemo,useState} from 'react';
import TemporaryPageHeader from './TemporaryPageHeader';
import {supabase} from './supabase';
import {trackDataRead} from './publicReadCache';
import {series4KnockoutStages} from './series4Knockout';

type Player={plato_id:string};
type Group={name:string;players:Player[]};
type Fixture={match_id:string;match_date:string;round_no:number;group_name:string;match_no:number;player_a_plato_id:string;player_b_plato_id:string;result_status:'pending'|'completed'|'double_no_show';score_a:number|null;score_b:number|null;updated_at?:string};
type Slot={plato_id:string;group:string;rank:number;label:string};
type Match={id:string;a:Slot;b:Slot};
type SavedBracket={mode?:string;resolvedSlots?:Record<string,string>;firstRound:Match[];laterRounds:Array<Array<{id:string;fromA:string;fromB:string}>>;thirdPlace?:{id:string;fromA:string;fromB:string}};
type Score={match_id:string;score_a:number;score_b:number};
type PublicData={active:boolean;groups:Group[];fixtures:Fixture[];bracket:SavedBracket|null;scores:Score[];schedule:{dates:Record<string,string>}|null};
type Standing={plato_id:string;played:number;wins:number;losses:number;points:number;setsFor:number;setsAgainst:number;diff:number;rank?:number};
const fa=(n:number)=>n.toLocaleString('fa-IR');
const panel:React.CSSProperties={maxWidth:1050,margin:'18px auto',padding:14,border:'1px solid #8c6a34',borderRadius:15,background:'linear-gradient(145deg,rgba(36,29,18,.97),rgba(15,16,18,.98))',color:'#f4ead2'};
const card:React.CSSProperties={border:'1px solid #59472a',borderRadius:11,padding:11,background:'rgba(12,13,15,.86)',minWidth:0};
const muted:React.CSSProperties={color:'#bfb39b',fontSize:11,lineHeight:1.8};
const gold='#e4c77e';
const groupsOrder='ABCDEFGH'.split('');
const stages=[['R16','یک‌هشتم نهایی'],['R8','یک‌چهارم نهایی'],['R4','نیمه‌نهایی'],['R2','فینال']] as const;
const publicKey='series4-active-dashboard-v1';

function calculateStandings(group:string,players:Player[],fixtures:Fixture[]):Standing[]{
 const map=new Map(players.map(p=>[p.plato_id,{plato_id:p.plato_id,played:0,wins:0,losses:0,points:0,setsFor:0,setsAgainst:0,diff:0}]));
 const get=(id:string)=>{if(!map.has(id))map.set(id,{plato_id:id,played:0,wins:0,losses:0,points:0,setsFor:0,setsAgainst:0,diff:0});return map.get(id)!};
 for(const f of fixtures.filter(x=>x.group_name===group)){
  const a=get(f.player_a_plato_id),b=get(f.player_b_plato_id);
  if(f.result_status!=='pending'){a.played++;b.played++;}
  if(f.result_status==='completed'&&f.score_a!==null&&f.score_b!==null){
   a.setsFor+=f.score_a;a.setsAgainst+=f.score_b;b.setsFor+=f.score_b;b.setsAgainst+=f.score_a;
   if(f.score_a>f.score_b){a.wins++;a.points+=3;b.losses++;}else{b.wins++;b.points+=3;a.losses++;}
  }
 }
 const ranked=[...map.values()].map(x=>({...x,diff:x.setsFor-x.setsAgainst})).sort((a,b)=>b.points-a.points||b.diff-a.diff||b.setsFor-a.setsFor);
 const result:Standing[]=[];
 for(let start=0;start<ranked.length;){
  let end=start+1;
  while(end<ranked.length&&ranked[start].points===ranked[end].points&&ranked[start].diff===ranked[end].diff&&ranked[start].setsFor===ranked[end].setsFor)end++;
  const tied=ranked.slice(start,end);
  if(tied.length===2){
   const direct=fixtures.find(f=>f.group_name===group&&f.result_status==='completed'&&
    ((f.player_a_plato_id===tied[0].plato_id&&f.player_b_plato_id===tied[1].plato_id)||(f.player_b_plato_id===tied[0].plato_id&&f.player_a_plato_id===tied[1].plato_id)));
   if(direct&&direct.score_a!==null&&direct.score_b!==null){
    const winner=direct.score_a>direct.score_b?direct.player_a_plato_id:direct.player_b_plato_id;
    if(winner===tied[1].plato_id)tied.reverse();
    result.push({...tied[0],rank:start+1},{...tied[1],rank:start+2});start=end;continue;
   }
  }
  result.push(...tied.map(x=>({...x,rank:start+1})));start=end;
 }
 return result;
}

export default function Series4PublicDashboard(){
 const [data,setData]=useState<PublicData|null>(null),[loading,setLoading]=useState(true),[failed,setFailed]=useState(false),[retry,setRetry]=useState(0);
 const [tab,setTab]=useState<'overview'|'groups'|'schedule'|'bracket'>('overview');
 useEffect(()=>{
  let live=true;
  async function load(){
   setLoading(true);
   try{
    if(!supabase)throw new Error('Public API unavailable');
    const result=await trackDataRead(()=>supabase!.rpc('plato_temp_public_series4_active'));
    if(result.error||!result.data)throw result.error||new Error('No public event');
    if(live){setData(result.data as PublicData);setFailed(false);}
   }catch{if(live){setData(null);setFailed(true);}}
   finally{if(live)setLoading(false);}
  }
  void load();window.addEventListener('focus',load);
  return()=>{live=false;window.removeEventListener('focus',load);};
 },[retry]);

 const standings=useMemo(()=>data?groupsOrder.map(group=>({group,players:calculateStandings(group,data.groups.find(g=>g.name===group)?.players||[],data.fixtures)})):[],[data]);
 const qualifierBySlot=useMemo(()=>{
  if(data?.bracket?.resolvedSlots)return new Map(Object.entries(data.bracket.resolvedSlots));
  const map=new Map<string,string>();
  for(const {group,players} of standings){
   const first=players[0],second=players[1];
   const tiedFirst=players[1]&&first&&first.points===players[1].points&&first.diff===players[1].diff&&first.setsFor===players[1].setsFor;
   const tiedSecond=players[2]&&second&&second.points===players[2].points&&second.diff===players[2].diff&&second.setsFor===players[2].setsFor;
   if(first&&!tiedFirst)map.set(group+'1',first.plato_id);
   if(second&&!tiedSecond)map.set(group+'2',second.plato_id);
  }
  return map;
 },[data?.bracket?.resolvedSlots,standings]);
 const knockout=useMemo(()=>{
  if(!data?.bracket)return [];
  const byId=new Map<string,[string|null,string|null]>();
  const scores=new Map(data.scores.map(x=>[x.match_id,x]));
  for(const match of data.bracket.firstRound){byId.set(match.id,[qualifierBySlot.get(match.a.group+match.a.rank)||null,qualifierBySlot.get(match.b.group+match.b.rank)||null]);}
  const winner=(id:string)=>{const players=byId.get(id),score=scores.get(id);if(!players||!score||!players[0]||!players[1]||score.score_a===score.score_b)return null;return score.score_a>score.score_b?players[0]:players[1];};
  const rows:{id:string;stage:string;a:string|null;b:string|null;score?:Score}[]=[];
  for(const match of data.bracket.firstRound){const [a,b]=byId.get(match.id)||[null,null];rows.push({id:match.id,stage:'R16',a,b,score:scores.get(match.id)});}
  for(const round of data.bracket.laterRounds){for(const match of round){const a=winner(match.fromA),b=winner(match.fromB);byId.set(match.id,[a,b]);rows.push({id:match.id,stage:match.id.split('-')[0],a,b,score:scores.get(match.id)});}}
  return rows;
 },[data,qualifierBySlot]);
 const fixtures=[...(data?.fixtures||[])].sort((a,b)=>a.match_date.localeCompare(b.match_date)||a.group_name.localeCompare(b.group_name)||a.match_no-b.match_no);
 const tabs=[['overview','خلاصه'],['groups','گروه‌ها و جدول‌ها'],['schedule','برنامه و نتایج'],['bracket','مسیر تا فینال']] as const;
 const totalDone=fixtures.filter(x=>x.result_status!=='pending').length;
 function displayName(id:string|null,group?:string,rank?:number){return id||((group&&rank)?`نفر ${fa(rank)} گروه ${group}`:'در انتظار صعود');}
 return <main className="public-site-content" dir="rtl"><TemporaryPageHeader backHref="/" backLabel="بازگشت به صفحه اصلی"/>
  <section style={panel} aria-labelledby="series4-title">
   <header style={{textAlign:'center',padding:'10px 0 16px',borderBottom:'1px solid #705b31'}}><p style={{color:gold,fontSize:12,letterSpacing:1,margin:'0 0 4px'}}>PLATO LAND · لیگ رسمی تخته‌نرد</p><h1 id="series4-title" style={{fontSize:'clamp(22px,5vw,32px)',margin:'0 0 8px',color:'#f6e8c5'}}>سری چهارم</h1><p style={{...muted,margin:0}}>گروه‌ها، جدول‌ها، برنامهٔ مسابقات، نتایج و مسیر قهرمانی</p></header>
   <nav role="tablist" aria-label="بخش‌های مسابقه" style={{display:'flex',gap:7,overflowX:'auto',padding:'12px 0'}}>{tabs.map(([key,label])=><button key={key} type="button" role="tab" aria-selected={tab===key} onClick={()=>setTab(key)} style={{whiteSpace:'nowrap',minHeight:42,padding:'8px 12px',border:'1px solid '+(tab===key?'#d4b768':'#514128'),borderRadius:9,background:tab===key?'#302718':'#141516',color:tab===key?gold:'#d5c9b2',fontFamily:'inherit',fontWeight:800}}>{label}</button>)}</nav>
   {loading&&<p role="status" style={muted}>در حال دریافت اطلاعات مسابقه…</p>}
   {failed&&<section style={card} role="alert"><p>بارگذاری اطلاعات مسابقه ناموفق بود. اطلاعات خصوصی یا تأییدنشده نمایش داده نمی‌شود.</p><button type="button" onClick={()=>setRetry(x=>x+1)} style={{background:'#211b12',border:'1px solid #806638',color:gold,borderRadius:8,padding:10,fontFamily:'inherit'}}>تلاش دوباره</button></section>}
   {!loading&&!failed&&data&&<>
    {tab==='overview'&&<div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(min(100%,210px),1fr))',gap:10}}>
     <section style={card}><strong style={{color:gold}}>مرحلهٔ گروهی</strong><p style={muted}>۸ گروه، هر گروه ۴ بازیکن · ۴۸ مسابقه</p><p style={{color:'#f0d99f',fontSize:20,margin:0}}>{fa(totalDone)} از ۴۸</p><span style={muted}>مسابقه تعیین‌تکلیف‌شده</span></section>
     <section style={card}><strong style={{color:gold}}>مرحلهٔ حذفی</strong><p style={muted}>۱۶ صعودکنندهٔ اول و دوم گروه‌ها؛ ۱۵ مسابقه تا فینال</p><p style={{color:'#f0d99f',fontSize:20,margin:0}}>{data.bracket?fa(knockout.length):'—'}</p><span style={muted}>{data.bracket?'مسیر ذخیره‌شده':'قرعه هنوز در پنل مالک ثبت نشده است'}</span></section>
     <section style={card}><strong style={{color:gold}}>گروه‌های مسابقه</strong><div style={{display:'flex',flexWrap:'wrap',gap:6,marginTop:10}}>{groupsOrder.map(g=><span key={g} style={{border:'1px solid #5c4a2d',borderRadius:7,padding:'4px 8px',fontSize:12,color:'#ead7ac'}}>گروه {g}</span>)}</div></section>
    </div>}
    {tab==='groups'&&<div style={{display:'grid',gap:10}}>{standings.map(({group,players})=><section key={group} style={card}><h2 style={{fontSize:16,color:gold,margin:'0 0 8px'}}>گروه {group}</h2><div style={{overflowX:'auto'}}><table style={{width:'100%',minWidth:420,borderCollapse:'collapse'}}><thead><tr>{['رتبه','Plato ID','بازی','برد','امتیاز','ست برده','تفاضل'].map(x=><th key={x} style={{fontSize:11,color:'#e6d3a7',padding:7,borderBottom:'1px solid #67532f',whiteSpace:'nowrap'}}>{x}</th>)}</tr></thead><tbody>{players.map((p,i)=><tr key={p.plato_id}>{[fa(p.rank??i+1),p.plato_id,fa(p.played),fa(p.wins),fa(p.points),fa(p.setsFor),fa(p.diff)].map((v,j)=><td key={j} dir={j===1?'ltr':undefined} style={{padding:7,borderBottom:'1px solid #30291d',textAlign:j===1?'left':'center',fontSize:12,whiteSpace:'nowrap'}}>{v}</td>)}</tr>)}</tbody></table></div></section>)}</div>}
    {tab==='schedule'&&<div style={{display:'grid',gap:8}}>{fixtures.map(m=><article key={m.match_id} style={card}><div style={{display:'flex',justifyContent:'space-between',gap:8,color:'#c9c0b0',fontSize:11,marginBottom:8}}><span>گروه {m.group_name} · دور {fa(m.round_no)} · بازی {fa(m.match_no)}</span><span>{new Date(m.match_date+'T12:00:00').toLocaleDateString('fa-IR')}</span></div><div style={{display:'grid',gridTemplateColumns:'minmax(0,1fr) auto minmax(0,1fr)',gap:7,alignItems:'center'}}><span dir="ltr" style={{textAlign:'center',fontSize:12,overflowWrap:'anywhere'}}>{m.player_a_plato_id}</span><strong style={{color:gold,fontSize:12}}>{m.result_status==='completed'?`${fa(m.score_a??0)} : ${fa(m.score_b??0)}`:m.result_status==='double_no_show'?'عدم حضور دوطرفه':'VS'}</strong><span dir="ltr" style={{textAlign:'center',fontSize:12,overflowWrap:'anywhere'}}>{m.player_b_plato_id}</span></div></article>)}</div>}
    {tab==='bracket'&&<div style={{display:'grid',gap:10}}>{!data.bracket&&<section style={card}><p style={muted}>مسیر ۱۵ مسابقه پس از تأیید یک‌بارهٔ مالک ذخیره می‌شود. سپس جایگاه‌ها با صعودکنندگان واقعی جایگزین خواهند شد.</p></section>}{data.bracket&&stages.map(([stage,label])=>{const matches=knockout.filter(m=>m.stage===stage);return <section key={stage} style={card}><h2 style={{fontSize:15,color:gold,margin:'0 0 9px'}}>{label}</h2>{matches.map((m,i)=><div key={m.id} style={{display:'grid',gridTemplateColumns:'24px minmax(0,1fr) 56px minmax(0,1fr)',gap:7,alignItems:'center',padding:'8px 0',borderTop:'1px solid #30291d',fontSize:12}}><span style={{color:gold}}>{fa(i+1)}</span><strong dir="ltr" style={{textAlign:'center',overflowWrap:'anywhere'}}>{displayName(m.a)}</strong><span style={{textAlign:'center',color:gold,fontWeight:800}}>{m.score?`${fa(m.score.score_a)} : ${fa(m.score.score_b)}`:'—'}</span><strong dir="ltr" style={{textAlign:'center',overflowWrap:'anywhere'}}>{displayName(m.b)}</strong></div>)}</section>})}</div>}
   </>}
  </section>
 </main>;
}
