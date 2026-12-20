import React,{useEffect,useState} from 'react';
import {scoreOption} from './exactScore';
import {supabase} from './supabase';
import {formatTehranJalali} from './predictionDateTime';
import TemporaryPageHeader from './TemporaryPageHeader';
import {trackDataRead} from './publicReadCache';
import {projectSeries4Knockout} from './series4KnockoutProjection';
type Question={exactScore?:{players:[string,string];displayPlayers?:[string,string];target:number;maxScore?:number};id:string;label:string;type?:'text'|'select'|'number';options?:string[];displayOptions?:string[];required?:boolean;match?:{matchId?:string;stage?:string}};
type Pair={a:string;b:string};
function displayQuestion(q:Question,pairs:Record<string,Pair>,series4:boolean,slots:Record<string,string>) {
 if(q.exactScore){
  const names=q.exactScore.displayPlayers||q.exactScore.players;
  return {label:series4&&q.match?.stage?`${q.match.stage} · ${names[0]} مقابل ${names[1]}`:q.label+' · نتیجه دقیق را انتخاب کنید',names};
 }
 const pair=q.match?.matchId?pairs[q.match.matchId]:undefined;
 const options=q.options||[];
 if(series4&&pair&&/^R4-[12]$/.test(q.match?.matchId||'')&&options.length===2&&options.every(id=>/^[A-H][12]$/.test(id))){
  const names=options.map(id=>Object.hasOwn(slots,id)?slots[id]:undefined);
  const a=names[0],b=names[1];
  if(a&&b&&a!==b&&[pair.a,pair.b].includes(a)&&[pair.a,pair.b].includes(b)){
   return {label:`${q.match?.stage||'نیمه‌نهایی'} · ${a} مقابل ${b}`,names:[a,b]};
  }
 }
 if(series4&&q.displayOptions?.length){
  return {label:q.match?.stage&&q.displayOptions.length===2?`${q.match.stage} · ${q.displayOptions[0]} مقابل ${q.displayOptions[1]}`:q.label,names:q.displayOptions};
 }
 if(!pair||options.length!==2)return {label:q.label,names:options};
 const [oldA,oldB]=options;
 const names=series4
  ? options.map(old=>[pair.a,pair.b].find(id=>id.trim().toLowerCase()===old.trim().toLowerCase())||old)
  : [pair.a||oldA,pair.b||oldB];
 const suffix=oldA+' مقابل '+oldB;
 return {label:q.label.endsWith(suffix)?q.label.slice(0,-suffix.length)+names[0]+' مقابل '+names[1]:q.label,names};
}
type Campaign={id:string;title:string;description:string;campaign_type:string;status:string;is_open:boolean;opens_at:string|null;closes_at:string|null;questions:Question[];prize_rules:any;public_config:any;};
export default function PublicPredictions({series=3}:{series?:number}={}){
 const seriesNumber=Number.isInteger(series)&&series>0?series:3;
 const series4=seriesNumber===4;
 const eventKey='series'+seriesNumber;
 const seriesLabel=seriesNumber===3?'سری سوم':seriesNumber===4?'سری چهارم':`سری ${seriesNumber.toLocaleString('fa-IR')}`;
 const [archived,setArchived]=useState<boolean|null>(null);
 const [retry,setRetry]=useState(0);
 const [statusError,setStatusError]=useState('');
 useEffect(()=>{let live=true;async function refresh(){if(!supabase){setStatusError('سرویس پیش‌بینی در دسترس نیست.');L(false);return;}try{const r=await trackDataRead(()=>supabase!.rpc('plato_public_prediction_series_status',{p_event_key:eventKey}));if(!live)return;if(r.error||!r.data){setStatusError('دریافت وضعیت پیش‌بینی‌ها ناموفق بود.');L(false);return;}setStatusError('');setArchived(String(r.data.lifecycle_status)==='archived');}catch{if(live){setStatusError('دریافت وضعیت پیش‌بینی‌ها ناموفق بود.');L(false)}}}void refresh();window.addEventListener('focus',refresh);return()=>{live=false;window.removeEventListener('focus',refresh)}},[eventKey,retry]);
 const [scores,setScores]=useState<Record<string,[string,string]>>({});
 const [series4Slots,setSeries4Slots]=useState<Record<string,string>>({});
 const [pairs,SP]=useState<Record<string,Pair>>({});
 const [rows,S]=useState<Campaign[]>([]),[loading,L]=useState(true),[error,E]=useState(''),[feedbackKind,setFeedbackKind]=useState<'success'|'error'>('error'),[values,V]=useState<Record<string,{plato_id:string;answers:Record<string,string>}>>({}),[busy,B]=useState(''),[now,setNow]=useState(()=>Date.now());
 useEffect(()=>{
  if(!series4||loading||!/^#campaign-[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(window.location.hash))return;
  document.getElementById(window.location.hash.slice(1))?.scrollIntoView();
 },[series4,loading,rows]);

 useEffect(()=>{let live=true;(async()=>{if(!supabase){E('سرویس در دسترس نیست.');L(false);return;}if(archived===null)return;const r=await trackDataRead(()=>archived?supabase!.rpc('plato_public_prediction_archive',{p_event_key:eventKey}):series4?supabase!.rpc('series4_public_prediction_campaigns'):supabase!.rpc('plato_public_prediction_campaigns',{p_event_key:eventKey}));if(!live)return;if(r.error)E('دریافت پیش‌بینی‌ها ناموفق بود.');else S((r.data||[]) as Campaign[]);L(false)})();return()=>{live=false}},[eventKey,series4,archived,retry]);
 useEffect(()=>{
  let live=true;
  if(supabase&&seriesNumber===4&&!archived){
   void (async()=>{
    try{
     const {data,error}=await trackDataRead(()=>supabase!.rpc('plato_temp_public_series4_active'));
     if(!live||error||data?.active!==true||!data.bracket)return;
     const result:Record<string,Pair>={};
     for(const match of projectSeries4Knockout(data.bracket,data.scores||[],data.fixtures||[])){
      if(match.a&&match.b)result[match.id]={a:match.a,b:match.b};
     }
     setSeries4Slots(data.bracket.resolvedSlots||{});
     SP(result);
    }catch{
     // The public campaign already supplies its display labels as a fallback.
    }
   })();
  }
  return()=>{live=false};
 },[seriesNumber,archived]);
 useEffect(()=>{let live=true;(async()=>{if(!supabase||seriesNumber!==3)return;const {data,error}=await trackDataRead(()=>supabase!.from('plato_land_series3_public_bracket').select('bracket_snapshot').eq('event_key','series3').maybeSingle());if(!live||error||!data?.bracket_snapshot)return;const snap=data.bracket_snapshot;const out:Record<string,Pair>={};for(const match of (snap.round32||[])){const side=(slot:any)=>slot?.source==='third'&&slot?.group?String(slot.label||''):'';out[match.id]={a:side(match.a),b:side(match.b)};}SP(out);})();return()=>{live=false}},[seriesNumber]);
 // Keep schedule boundaries reactive while the page remains open; server-side checks remain authoritative.
 useEffect(()=>{const timer=window.setInterval(()=>setNow(Date.now()),1000);return()=>window.clearInterval(timer)},[]);
 function update(id:string,fn:(v:{plato_id:string;answers:Record<string,string>})=>{plato_id:string;answers:Record<string,string>}){V(p=>({ ...p,[id]:fn(p[id]||{plato_id:'',answers:{}})}))}
 async function functionFailureMessage(error:unknown){
  const failure=error as {message?:unknown;context?:Response&{message?:unknown}};
  try{const response=failure?.context;if(response&&typeof response.clone==='function'){const payload=await response.clone().json() as {error?:unknown};if(typeof payload?.error==='string'&&payload.error.trim())return payload.error.trim();}}catch{}
  const detail=[failure?.message,failure?.context?.message].filter(x=>typeof x==='string').join(' ');
  if(/failed to send.*edge function|failed to fetch|networkerror|load failed|cors/i.test(detail))return 'ارتباط با سرویس ثبت پیش‌بینی برقرار نشد. اتصال را بررسی کنید و دوباره تلاش کنید.';
  return 'ثبت پیش‌بینی انجام نشد. لطفاً کمی بعد دوباره تلاش کنید.';
 }
 async function submit(c:Campaign){if(archived!==false)return;const v=values[c.id]||{plato_id:'',answers:{}};if(!v.plato_id.trim()){setFeedbackKind('error');E('Plato ID را وارد کن.');return;}if(c.questions.some(q=>q.exactScore&&(!v.answers[q.id]||!q.options?.includes(v.answers[q.id])))){setFeedbackKind('error');E('نتیجه دقیق معتبر وارد کنید.');return;}B(c.id);E('');try{const answers=Object.fromEntries((c.questions||[]).map(q=>[q.id,v.answers[q.id]||'']));const result=await supabase!.functions.invoke('plato-land-predictions-submit',{body:{campaign_id:c.id,plato_id:v.plato_id,response:answers}});if(result.error)throw result.error;setScores(old=>Object.fromEntries(Object.entries(old).filter(([key])=>!key.startsWith(c.id+':'))));update(c.id,()=>({plato_id:'',answers:{}}));setFeedbackKind('success');E('پیش‌بینی شما با موفقیت ثبت شد.');}catch(failure){setFeedbackKind('error');E(await functionFailureMessage(failure));}finally{B('')}}
 const field:React.CSSProperties={width:'100%',padding:11,background:'#0c0d0f',border:'1px solid #66532f',borderRadius:8,color:'#f7edda',boxSizing:'border-box'};const backHref=archived?(seriesNumber===3?'/series3/#series3-archive':seriesNumber===4?'/series4-archive/':`/series${seriesNumber}-archive/`):(seriesNumber===3?'/series3':seriesNumber===4?'/series4-registration/':`/series${seriesNumber}/`);
 return <main dir="rtl" style={{minHeight:'100vh',background:'#0c0d0f',color:'#f5e8c9',padding:20,fontFamily:'inherit'}}><div style={{maxWidth:900,margin:'auto'}}><TemporaryPageHeader backHref={backHref} backLabel={"بازگشت به "+seriesLabel}/><h1>{archived?"آرشیو ":""}پیش‌بینی‌های {seriesLabel}</h1>{statusError&&<p role="alert">{statusError} <button type="button" onClick={()=>setRetry(value=>value+1)}>تلاش دوباره</button></p>}{error&&<p role={feedbackKind==='success'?'status':'alert'} aria-live="polite" style={{color:feedbackKind==='success'?'#a8d49a':'#ffaaa0',padding:10,borderRadius:8,background:feedbackKind==='success'?'#102017':'#241515'}}>{error}</p>}{loading?<div aria-busy="true" aria-label="در حال دریافت اطلاعات" style={{minHeight:180}}/>:rows.length===0?<p>{archived?'پیش‌بینی بایگانی‌شده‌ای موجود نیست.':'در حال حاضر پیش‌بینی فعالی منتشر نشده است.'}</p>:rows.map(c=>{const v=values[c.id]||{plato_id:'',answers:{}};const resultPublished=c.public_config?.result?.status==='published';const open=archived===false&&(!resultPublished||(seriesNumber!==4&&!c.questions?.some(q=>q.exactScore)))&&c.status==='published'&&c.is_open&&(!c.opens_at||now>=Date.parse(c.opens_at))&&(!c.closes_at||now<Date.parse(c.closes_at));return <article key={c.id} id={series4?'campaign-'+c.id:undefined} style={{margin:'14px 0',padding:18,border:'1px solid #8e6e37',borderRadius:14,background:'#171819'}}><h2>{resultPublished&&seriesNumber!==4&&!c.questions?.some(q=>q.exactScore)?`🏆 قهرمان پیش‌بینی ${c.questions?.[0]?.match?.stage && c.questions[0].match.stage!=='مرحله گروهی'?c.questions[0].match.stage:c.title.includes('روز دوم')?'روز دوم مرحله گروهی':c.title.includes('روز اول')?'روز اول مرحله گروهی':c.title.includes('روز آخر')?'روز آخر مرحله گروهی':'مرحله گروهی'} ${seriesLabel}`:c.title}</h2>{!resultPublished&&<><p>{c.description}</p><p style={{color:open?'#a8d49a':'#e1bd75'}}>{open?'ثبت پیش‌بینی باز است':c.is_open&&c.opens_at&&now<Date.parse(c.opens_at)?'پیش‌بینی هنوز شروع نشده است.':'مهلت شرکت در پیش‌بینی بسته است'}</p>{c.opens_at&&<p>زمان شروع: {formatTehranJalali(c.opens_at)}</p>}{c.closes_at&&<p>مهلت پایان: {formatTehranJalali(c.closes_at)}</p>}{c.prize_rules&&Object.keys(c.prize_rules).length>0&&<p>جایزه: {typeof c.prize_rules.description==='string'?c.prize_rules.description:JSON.stringify(c.prize_rules)}</p>}</>}{resultPublished&&(()=>{const result=c.public_config.result;if(c.questions?.some(q=>q.exactScore)&&result.cancelled_reason==='walkover')return <section role="status"><h3>پیش‌بینی لغو شد (WO)</h3><p>مسابقه برگزار نشده است؛ قرعه‌کشی انجام نمی‌شود و جایزه اعطا نخواهد شد.</p></section>;const totalQuestions=Number(result.total_questions)||((c.questions||[]).length);const wrongCount=Number.isFinite(Number(result.wrong_count))?Number(result.wrong_count):Math.max(0,totalQuestions-Number(result.correct_count||0));return <section aria-label="نتیجه نهایی پیش‌بینی" style={{marginTop:14,padding:14,border:'1px solid #b48b43',borderRadius:11,background:'linear-gradient(120deg,#282013,#171819)'}}><div style={{fontWeight:900,color:'#f0d99f',fontSize:16}}>🏆 نتیجه نهایی پیش‌بینی</div><p style={{margin:'8px 0',color:'#a8d49a',fontWeight:800}}>{!result.winner_plato_ids?.length?'هیچ‌کس نتیجه دقیق را پیش‌بینی نکرد':result.winner_plato_ids.length>1?'نفرات برتر مشترک':'برنده پیش‌بینی'}</p><div style={{display:'flex',gap:8,flexWrap:'wrap'}}>{(result.winner_plato_ids||[]).map((winner:string)=><strong key={winner} dir="ltr" style={{padding:'7px 11px',borderRadius:7,background:'#0c0d0f',border:'1px solid #806638'}}>{winner}</strong>)}</div><div style={{display:'grid',gridTemplateColumns:'repeat(2,minmax(0,1fr))',gap:8,marginTop:12}}><div style={{padding:12,borderRadius:9,background:'#102017',border:'1px solid #315b3d'}}><small style={{color:'#a8d49a'}}>پیش‌بینی صحیح</small><div style={{fontSize:25,fontWeight:900,color:'#a8d49a'}}>{result.correct_count}</div></div><div style={{padding:12,borderRadius:9,background:'#241515',border:'1px solid #633535'}}><small style={{color:'#e6a3a3'}}>پیش‌بینی نادرست</small><div style={{fontSize:25,fontWeight:900,color:'#e6a3a3'}}>{wrongCount}</div></div><div style={{gridColumn:'1 / -1',padding:12,borderRadius:9,background:'#202020',border:'1px solid #484848'}}><small style={{color:'#c8b58c'}}>تعداد شرکت‌کنندگان</small><div style={{fontSize:22,fontWeight:900}}>{result.total_participants} نفر</div></div><div style={{gridColumn:'1 / -1',display:'flex',justifyContent:'space-between',alignItems:'center',gap:8,padding:'10px 12px',borderRadius:9,background:'#0c0d0f',border:'1px solid #806638'}}><small style={{color:'#c8b58c'}}>{!result.winner_plato_ids?.length?'جایزه اعطا نشد':result.winner_plato_ids.length>1&&!result.prize_winner_plato_id?'جایزه (در انتظار قرعه‌کشی)':'جایزه برنده'}</small><strong style={{fontSize:17,color:'#f0d99f'}}>{result.prize_description||'—'}</strong></div></div>{result.winner_plato_ids?.length>1&&result.winner_plato_ids.includes(result.prize_winner_plato_id)&&<div style={{marginTop:12,padding:16,textAlign:'center',border:'1px solid #d5ae55',borderRadius:10,background:'#241e12',color:'#f0d99f'}}><div>👑 برنده نهایی قرعه‌کشی</div><strong dir="ltr" style={{display:'block',fontSize:24,margin:'8px 0'}}>{result.prize_winner_plato_id}</strong><div>🎁 {result.prize_description}</div><small>با توجه به تساوی نفرات برتر، برنده جایزه به قید قرعه مشخص شد.</small></div>}</section>})()}{open&&<form onSubmit={e=>{e.preventDefault();void submit(c)}} style={{display:'grid',gap:12,marginTop:14}}><label style={{display:'grid',gap:6}}>Plato ID<input dir="ltr" autoCapitalize="none" maxLength={80} required style={field} value={v.plato_id} onChange={e=>update(c.id,x=>({...x,plato_id:e.target.value}))}/></label>{(c.questions||[]).map(q=>{const shown=displayQuestion(q,pairs,series4,series4Slots);if(q.exactScore){const config=q.exactScore;const key=c.id+':'+q.id;const score=scores[key]||['',''];const maxScore=config.maxScore||config.target;return <fieldset key={q.id} style={{border:0,padding:0,margin:0,minWidth:0}}><legend style={{marginBottom:10}}>نتیجه دقیق فینال</legend><div dir="ltr" style={{display:'grid',gridTemplateColumns:'repeat(2,minmax(0,1fr))',gap:12}}>{config.players.map((player,i)=><label key={i} style={{display:'grid',gap:8,textAlign:'center',fontWeight:800,overflowWrap:'anywhere'}}>{player}<input aria-label={player} required type="number" inputMode="numeric" min={0} max={maxScore} step={1} style={{...field,textAlign:'center',fontSize:24}} value={score[i]} onChange={e=>{const next:[string,string]=[...score];next[i]=e.target.value;setScores(old=>({...old,[key]:next}));const answer=next.every(x=>x!=='')?scoreOption(config,Number(next[0]),Number(next[1])):null;update(c.id,x=>({...x,answers:{...x.answers,[q.id]:answer&&q.options?.includes(answer)?answer:''}}));}}/></label>)}</div>{score.every(x=>x!=='')&&!v.answers[q.id]&&<p role="alert" style={{color:'#ffaaa0'}}>نتیجه معتبر وارد کنید؛ برنده باید {config.target} تا {maxScore} امتیاز و بازنده صفر تا {config.target-1} امتیاز داشته باشد.</p>}</fieldset>;}return <label key={q.id} style={{display:'grid',gap:6}}>{shown.label}{q.type==='select'?<select required style={field} value={v.answers[q.id]||''} onChange={e=>update(c.id,x=>({...x,answers:{...x.answers,[q.id]:e.target.value}}))}><option value="">انتخاب کن</option>{(q.options||[]).map((o,i)=><option key={o} value={o}>{shown.names[i]||o}</option>)}</select>:<input required type={q.type==='number'?'number':'text'} style={field} value={v.answers[q.id]||''} onChange={e=>update(c.id,x=>({...x,["answers"]:{...x.answers,[q.id]:e.target.value}}))}/>}</label>})}<button disabled={busy===c.id} style={{padding:12,border:0,borderRadius:8,background:'#d8b45d',color:'#151515',fontWeight:800}}>{busy===c.id?'در حال ثبت…':'ثبت پیش‌بینی'}</button></form>}</article>})}</div></main>
}

