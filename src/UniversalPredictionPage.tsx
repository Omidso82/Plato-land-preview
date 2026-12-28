import {adaptiveAnnouncementLink,predictionBack} from './engineNavigation';
import { fetchTournamentApi } from './tournamentApi';
import {useEffect,useState,type FormEvent,type ReactNode} from 'react';
import {supabase} from './supabase';
import {matchLabels,type PublishedTournament} from './publishedTournament';
import {acceptsPrediction,equalPrediction,emptyPredictionRewards,parsePredictionRewards,predictionRewardPoints,type PredictionRewards,type PredictionRewardState,type PredictionSpec,type PredictionValue,type PredictionOption} from './universalPrediction';
import type {PredictionCoverage,PredictionPlanItem} from './predictionCoverage';
import {predictionSections,countQuestions,faNumber,formatDeadline,kindLabel,type LayoutEntry,type Fixture,type PredictionSection} from './predictionLayout';
import {formatIranJalaliDateInput,formatIranClockInput,iranJalaliDateTimeToIso} from './iranDate';
import './tournamentPublication.css';
import './predictionPage.css';

type Question={id:string;title:string;status:string;closes_at:string;opens_at?:string|null;is_scheduled?:boolean;spec:PredictionSpec;own_answer:PredictionValue|null;is_open:boolean;official_answer?:PredictionValue};
type PlanItem=PredictionPlanItem & {spec:PredictionSpec;latestClose?:string|null;open?:string|null;draftId?:string};
type Cutoff={key:string;open:string|null;close:string};
type Plan=Omit<PredictionCoverage,'items'> & {items:PlanItem[];key:string;drafts:string[];editable?:PlanItem[];overrides?:Cutoff[]};
type Preview={key:string;answer:PredictionValue;total:number;correct:number};
type Profile={entries:{tournament_id:string;title:string;team_name:string|null;captain:boolean;group_points:number|null;group_wins:number|null;group_losses:number|null;results:{revision:number;placement:string|null}[]}[];
  membershipHistory:{tournament_id:string;title:string;team_name:string|null;reason:string;created_at:string;joined:boolean}[];
  legacyEntries:{event_key:string;registration_status:string|null;registered_at:string|null}[];
  suspensions:{id:string;reason:string;status:string}[]};

function SectionPicker<T>({sections,render,title,compact=false}:{sections:PredictionSection<T>[];render:(fixture:Fixture<T>)=>ReactNode;title:string;compact?:boolean}){
  const [selected,setSelected]=useState('');
  const active=sections.find(section=>section.key===selected)??sections.find(section=>section.key!=='champion')??sections[0];
  if(!active)return null;
  return <div className="p07-section-picker">
    {(!compact||sections.length>1)&&<div className="p07-tabs" role="group" aria-label={title}>{sections.map(section=><button type="button" className="p07-tab" key={section.key} aria-pressed={section.key===active.key} onClick={()=>setSelected(section.key)}>
      <bdi>{section.label}</bdi><small>{faNumber(section.key==='champion'||section.key==='custom'?countQuestions(section):section.fixtures.length)}</small>
    </button>)}</div>}
    {!compact&&<div className="p07-section-heading"><h3><bdi>{active.label}</bdi></h3><span>{faNumber(countQuestions(active))} سؤال</span></div>}
    {compact&&sections.length===1&&active.fixtures.length>1&&active.key!=='champion'&&<div className="p07-section-heading"><h3><bdi>{active.label}</bdi></h3></div>}
    <div className="p07-fixture-list">{active.fixtures.map(fixture=>render(fixture))}</div>
  </div>;
}

function FixtureHeader<T>({fixture}:{fixture:Fixture<T>}){
  const dates=[...new Set(fixture.entries.map(entry=>entry.close))];
  return <header className="p07-fixture-header">
    {fixture.players?<div className="p07-opponents">{fixture.players.map((player,index)=><div className="p07-player" key={index}><bdi>{player.label}</bdi>{player.platoId&&<small dir="ltr">{player.platoId}</small>}</div>)}<span className="p07-versus" aria-hidden="true">–</span></div>:<h3><bdi>{fixture.title}</bdi></h3>}
    {dates.length===1&&<div className="p07-deadline"><span>مهلت ثبت پیش‌بینی</span><time dateTime={dates[0]}>{formatDeadline(dates[0])}</time></div>}
  </header>;
}
const planEntry=(item:PlanItem,index:number):LayoutEntry<PlanItem>=>({key:item.draftId??item.type+'|'+(item.matchId??index),kind:item.type,title:item.title,close:item.close,phase:item.phase,matchId:item.matchId,options:item.spec?.options,value:item});
const questionEntry=(q:Question):LayoutEntry<Question>=>({key:q.id,kind:q.spec.kind,title:q.title,close:q.closes_at,options:q.spec.options,...('matchId' in q.spec?{matchId:q.spec.matchId,phase:q.spec.phase}:{}),value:q});

const cutoffKey=(item:PlanItem)=>item.type==='champion'?'champion':item.phase+'|'+item.matchId;
function WindowEditor({initialOpen,initialClose,maxClose,champion=false,busy,onSave,onDirty,notice,error,mixed=false}:{initialOpen?:string|null;initialClose:string;maxClose?:string;champion?:boolean;busy:boolean;onSave:(open:string|null,close:string)=>void;onDirty?:(dirty:boolean)=>void;notice?:string;error?:string;mixed?:boolean}){
  const [mode,setMode]=useState(initialOpen?'scheduled':'immediate');
  const [startDate,setStartDate]=useState(formatIranJalaliDateInput(initialOpen??new Date().toISOString()));
  const [startTime,setStartTime]=useState(formatIranClockInput(initialOpen??new Date().toISOString()));
  const [endDate,setEndDate]=useState(initialClose?formatIranJalaliDateInput(initialClose):'');
  const [endTime,setEndTime]=useState(initialClose?formatIranClockInput(initialClose):'');
  const [validation,setValidation]=useState('');
  function dirty(){setValidation('');onDirty?.(true)}
  function submit(e:FormEvent<HTMLFormElement>){
    e.preventDefault();
    const open=mode==='scheduled'?iranJalaliDateTimeToIso(startDate,startTime):null;
    const close=iranJalaliDateTimeToIso(endDate,endTime);
    if(!close||mode==='scheduled'&&!open){setValidation('تاریخ و ساعت شروع و پایان را کامل وارد کنید.');return;}
    if(Date.parse(close)<=Date.now()||open&&Date.parse(open)>=Date.parse(close)||maxClose&&Date.parse(close)>Date.parse(maxClose)){setValidation(champion?'مهلت باید در آینده، بعد از شروع و حداکثر تا آغاز فینال باشد.':'پایان باید در آینده، بعد از شروع و حداکثر تا زمان رسمی بازی باشد.');return;}
    setValidation('');onSave(open,close);
  }
  return <form className="p07-window" onSubmit={submit}>
    {mixed&&<p className="p07-window-note">این انتخاب چند زمان متفاوت دارد. ذخیره، زمان همهٔ موارد انتخابی را یکسان می‌کند.</p>}
    <fieldset><legend>شروع ثبت پیش‌بینی</legend>
      <div className="p07-start-mode" role="group" aria-label="نوع شروع"><button type="button" className="outline-button" disabled={busy} aria-pressed={mode==='immediate'} onClick={()=>{setMode('immediate');dirty()}}>بلافاصله پس از انتشار</button><button type="button" className="outline-button" disabled={busy} aria-pressed={mode==='scheduled'} onClick={()=>{setMode('scheduled');dirty()}}>تاریخ و ساعت مشخص</button></div>
      {mode==='scheduled'&&<div className="p07-cutoff-fields">
        <label>تاریخ شروع (شمسی)<input aria-label="تاریخ شمسی شروع" dir="ltr" placeholder="۱۴۰۵/۱۰/۰۵" value={startDate} required onChange={e=>{setStartDate(e.target.value);dirty()}} disabled={busy}/></label>
        <label>ساعت شروع<input aria-label="ساعت شروع" type="time" dir="ltr" value={startTime} required onChange={e=>{setStartTime(e.target.value);dirty()}} disabled={busy}/></label>
      </div>}
    </fieldset>
    <fieldset><legend>پایان ثبت پیش‌بینی</legend>
      <div className="p07-cutoff-fields">
        <label>تاریخ پایان (شمسی)<input aria-label="تاریخ شمسی مهلت" placeholder="۱۴۰۵/۱۰/۰۵" dir="ltr" required value={endDate} onChange={e=>{setEndDate(e.target.value);dirty()}} disabled={busy}/></label>
        <label>ساعت پایان<input aria-label="ساعت مهلت" type="time" dir="ltr" required value={endTime} onChange={e=>{setEndTime(e.target.value);dirty()}} disabled={busy}/></label>
      </div>
      {maxClose?<small>{champion?'آخرین پایان مجاز (شروع فینال)':'آخرین پایان مجاز'}: {formatDeadline(maxClose)}</small>:champion?<small>مهلت قهرمان مستقل از شروع مسابقات است. با تعیین زمان فینال، ثبت پاسخ حداکثر تا شروع فینال مجاز خواهد بود.</small>:null}
    </fieldset>
    <small>همهٔ ساعت‌ها بر اساس زمان ایران هستند.</small>
    <button className="gold-button" disabled={busy}>{busy?'در حال ذخیره…':'ذخیره زمان‌بندی'}</button>
    {(validation||error)&&<p className="p07-window-error" role="alert">{validation||error}</p>}
    {notice&&<p className="p07-window-success" role="status">{notice}</p>}
  </form>;
}
function ChampionCandidates({options,selectable=false}:{options:PredictionOption[];selectable?:boolean}){
  const [search,setSearch]=useState('');
  const [page,setPage]=useState(0);
  const [selected,setSelected]=useState('');
  const filtered=options.filter(o=>(o.label+' '+(o.platoId??'')).toLocaleLowerCase().includes(search.trim().toLocaleLowerCase()));
  const pages=Math.max(1,Math.ceil(filtered.length/8)),current=Math.min(page,pages-1);
  const rows=filtered.slice(current*8,current*8+8);
  const chosen=options.find(o=>o.id===selected);
  // Keep the selected radio in the form even when switching pages or searching.
  const pinned=selectable&&chosen&&!rows.some(o=>o.id===chosen.id)?chosen:undefined;
  const identity=(o:PredictionOption)=><span><bdi>{o.label}</bdi>{o.platoId&&<small dir="ltr">{o.platoId}</small>}</span>;
  const card=(o:PredictionOption)=>selectable?<label className="p07-choice" key={o.id}><input type="radio" name="option" value={o.id} checked={selected===o.id} required onChange={()=>setSelected(o.id)}/>{identity(o)}</label>:<div className="p07-candidate" key={o.id}>{identity(o)}</div>;
  return <div className="p07-candidates">
    <div className="p07-candidate-heading"><strong>{selectable?'قهرمان را انتخاب کنید':'گزینه‌های قهرمانی'}</strong><span>{faNumber(options.length)} بازیکن</span></div>
    <input className="p07-candidate-search" type="search" aria-label="جست‌وجوی نام یا Plato ID" placeholder="جست‌وجوی نام یا Plato ID" value={search} onChange={e=>{setSearch(e.target.value);setPage(0)}}/>
    {pinned&&<div className="p07-pinned"><small>انتخاب فعلی</small>{card(pinned)}</div>}
    <div className="p07-candidate-grid">{rows.map(card)}</div>
    {!rows.length&&<p>بازیکنی با این مشخصات پیدا نشد.</p>}
    {pages>1&&<div className="p07-pagination"><button type="button" className="outline-button" disabled={current===0} onClick={()=>setPage(current-1)}>قبلی</button><span>{faNumber(current+1)} از {faNumber(pages)}</span><button type="button" className="outline-button" disabled={current===pages-1} onClick={()=>setPage(current+1)}>بعدی</button></div>}
  </div>;
}

const pointKinds=[['winner','برندهٔ بازی'],['score','نتیجهٔ دقیق'],['champion','قهرمان مسابقه'],['custom','سؤال سفارشی']] as const;
function RewardSummary({reward,owner=false}:{reward:PredictionRewardState;owner?:boolean}){
  const [page,setPage]=useState(0);
  const r=reward.settings,rankings=reward.standings;
  if(!r)return <p className="p07-window-note">{reward.locked?'برای این پیش‌بینی جایزه‌ای تعریف نشده است.':'هنوز قوانین امتیاز و جایزه ذخیره نشده است.'}</p>;
  const pages=Math.max(1,Math.ceil((rankings?.rows.length??0)/10)),current=Math.min(page,pages-1);
  return <section className="p07-reward-summary">
    <h3>امتیازهای پیش‌بینی</h3>
    <div className="p07-reward-points">{pointKinds.map(([kind,label])=><div key={kind}><small>{label}</small><strong>{faNumber(r.points[kind])}</strong></div>)}</div>
    {r.overrides.length>0&&<small>برخی دیدارها امتیاز اختصاصی دارند؛ امتیاز هر سؤال در کارت همان بازی مشخص است.</small>}
    <h3>جوایز پیش‌بینی</h3>
    {r.prizes.length?<div className="p07-prize-list">{r.prizes.map(prize=><div key={prize.rank}><span>رتبهٔ {faNumber(prize.rank)}</span><strong>{faNumber(prize.amount)} {prize.unit}</strong></div>)}</div>:<p>بدون جایزه</p>}
    <small>حداقل پاسخ صحیح: {faNumber(r.minCorrectPercent)}٪ · {r.tiePolicy==='shared'?'رتبهٔ مشترک؛ تحویل با تأیید مالک':'تساوی امتیاز: تصمیم نهایی یا قرعه‌کشی با مالک'}</small>
    {r.conditions&&<p className="p07-reward-conditions">{r.conditions}</p>}
    {rankings&&<><h3>{owner||ownerPreview?'پیش‌نمایش جدول نتایج':r.showLeaderboard||rankings.finalPublic?'جدول رتبه‌بندی':'امتیاز من'}</h3>
      <p className="p07-window-note">{rankings.final?'محاسبهٔ نهایی؛ تحویل جایزه نیازمند تأیید مالک است.':'رتبه‌بندی موقت تا مشخص‌شدن همهٔ نتایج.'} {faNumber(rankings.resolved)} از {faNumber(rankings.total)} سؤال ارزیابی شده.</p>
      {!rankings.rows.length&&<p>هنوز امتیازی برای نمایش وجود ندارد.</p>}
      <div className="p07-standing-list">{rankings.rows.slice(current*10,current*10+10).map((row,i)=><div className="p07-standing" key={current*10+i}>
        <strong className="p07-standing-rank">{row.rank===null?'—':faNumber(row.rank)}</strong>
        <span><bdi>{row.name}</bdi>{row.platoId&&<small dir="ltr">{row.platoId}</small>}<small>{faNumber(row.correct)} پاسخ صحیح · {faNumber(row.submitted)} ثبت‌شده{row.tied?' · هم‌امتیاز':''}{!row.eligible?' · خارج از شرایط رتبه‌بندی':''}</small></span><strong>{faNumber(row.points)} امتیاز</strong>
      </div>)}</div>
      {pages>1&&<div className="p07-pagination"><button type="button" className="outline-button" disabled={current===0} onClick={()=>setPage(current-1)}>قبلی</button><span>{faNumber(current+1)} از {faNumber(pages)}</span><button type="button" className="outline-button" disabled={current===pages-1} onClick={()=>setPage(current+1)}>بعدی</button></div>}
    </>}
  </section>;
}
// The public page is an entry form, not the owner's scoring dashboard.
function PublicPrize({settings}:{settings:PredictionRewards}){
  const hasPrize=settings.prizes.length>0;
  const conditions=settings.conditions.trim();
  if(!hasPrize&&!conditions)return null;
  return <section className="p07-public-prize" aria-label="جایزه و شرایط پیش‌بینی">
    {hasPrize&&<div className="p07-public-prizes">{settings.prizes.map(prize=><div key={prize.rank}><span>{settings.prizes.length===1&&prize.rank===1?'جایزهٔ پیش‌بینی':'جایزهٔ نفر '+faNumber(prize.rank)}</span><strong><bdi>{faNumber(prize.amount)} {prize.unit}</bdi></strong></div>)}</div>}
    {(hasPrize||conditions)&&<details className="p07-public-conditions"><summary>شرایط {hasPrize?'جایزه':'پیش‌بینی'}</summary>
      {hasPrize&&settings.minCorrectPercent>0&&<p>حداقل پاسخ صحیح: {faNumber(settings.minCorrectPercent)}٪</p>}
      {hasPrize&&<p>{settings.tiePolicy==='shared'?'در امتیاز برابر، رتبه مشترک است؛ تحویل جایزه پس از تأیید نهایی.':'در امتیاز برابر، برنده پس از تصمیم نهایی یا قرعه‌کشی مشخص می‌شود.'}</p>}
      {conditions&&<p className="p07-reward-conditions">{conditions}</p>}
    </details>}
  </section>;
}
function PublicStandings({reward,ownerPreview=false}:{reward:PredictionRewardState;ownerPreview?:boolean}){
  const [page,setPage]=useState(0);
  const rankings=reward.standings,r=reward.settings;
  if(!r||!rankings||rankings.resolved===0||!rankings.rows.length)return null;
  const pages=Math.ceil(rankings.rows.length/10),current=Math.min(page,pages-1);
  return <section className="p07-public-standings">
    <h2>{r.showLeaderboard?'جدول رتبه‌بندی':'امتیاز من'}</h2>
    <small>{rankings.final?'نتیجهٔ نهایی':'نتایج موقت'} · {faNumber(rankings.resolved)} از {faNumber(rankings.total)} پیش‌بینی ارزیابی شده</small>
    <div className="p07-standing-list">{rankings.rows.slice(current*10,current*10+10).map((row,i)=><div className="p07-standing" key={current*10+i}>
      <strong className="p07-standing-rank">{row.rank===null?'—':faNumber(row.rank)}</strong>
      <span><bdi>{row.name}</bdi>{row.platoId&&<small dir="ltr">{row.platoId}</small>}<small>{faNumber(row.correct)} پاسخ صحیح{row.tied?' · هم‌امتیاز':''}{!row.eligible?' · خارج از شرایط رتبه‌بندی':''}</small></span><strong>{faNumber(row.points)} امتیاز</strong>
    </div>)}</div>
    {pages>1&&<div className="p07-pagination"><button type="button" className="outline-button" disabled={current===0} onClick={()=>setPage(current-1)}>قبلی</button><span>{faNumber(current+1)} از {faNumber(pages)}</span><button type="button" className="outline-button" disabled={current===pages-1} onClick={()=>setPage(current+1)}>بعدی</button></div>}
  </section>;
}

function RewardEditor({reward,doc,busy,onSave,onDirty,notice,error}:{reward:PredictionRewardState;doc:PublishedTournament;busy:boolean;onSave:(r:PredictionRewards)=>void;onDirty:(dirty:boolean)=>void;notice?:string;error?:string}){
  const [r,setR]=useState<PredictionRewards>(reward.settings??emptyPredictionRewards());
  const [matchKey,setMatchKey]=useState('');
  const [validation,setValidation]=useState('');
  const matches=[...(doc.groupMatches??[]).map(m=>({key:'group|'+m.matchId,label:'گروهی · '+matchLabels(m).join(' — ')})),...(doc.knockoutMatches??[]).map(m=>({key:'knockout|'+m.matchId,label:'حذفی · '+matchLabels(m).join(' — ')}))];
  const change=(next:PredictionRewards)=>{setR(next);onDirty(true);setValidation('')};
  const number=(v:string)=>v.trim()===''?NaN:Number(v);
  const field=(n:number)=>Number.isFinite(n)?n:'';
  const locked=reward.locked||doc.status==='completed'||doc.status==='cancelled';
  return <article className="p07-rewards" aria-label="قوانین و جوایز پیش‌بینی">
    <div className="p07-reward-heading"><h2>قوانین و جوایز پیش‌بینی</h2><span className="p07-state">{locked?'قفل‌شده':reward.settings?'ذخیره‌شده':'تنظیم نشده'}</span></div>
    {locked?<RewardSummary reward={reward} owner/>:<form className="p07-reward-editor" onSubmit={e=>{e.preventDefault();const valid=parsePredictionRewards(r,new Set(matches.map(m=>m.key)));if(!valid){setValidation('امتیازها، رتبه‌های غیرتکراری و مبلغ و واحد جایزه را بررسی کنید.');return}onSave(valid)}}>
      <small>این تنظیمات فقط برای {doc.title} است و با امتیاز باشگاه یا جایزهٔ اصلی مسابقه ارتباطی ندارد.</small>
      <fieldset><legend>امتیاز پاسخ صحیح</legend><div className="p07-reward-fields">
        {pointKinds.map(([key,label])=><label key={key}>{label}<input aria-label={label+' — امتیاز'} type="number" min="0" max="10000" step="1" value={field(r.points[key])} required disabled={busy} onChange={e=>change({...r,points:{...r.points,[key]:number(e.target.value)}})}/></label>)}
      </div></fieldset>
      <fieldset><legend>جوایز بر اساس رتبه</legend>
        {!r.prizes.length&&<small>جایزه‌ای تعیین نشده است. برای تعریف جایزه رتبه اضافه کنید.</small>}
        {r.prizes.map((p,i)=><div className="p07-prize-edit" key={i}>
          <div className="p07-reward-heading"><strong>جایزهٔ {faNumber(i+1)}</strong><button type="button" className="outline-button" disabled={busy} onClick={()=>change({...r,prizes:r.prizes.filter((_,index)=>index!==i)})}>حذف</button></div>
          <div className="p07-reward-fields"><label>رتبه<input aria-label={'رتبه جایزه '+(i+1)} type="number" min="1" max="100" step="1" required value={field(p.rank)} disabled={busy} onChange={e=>change({...r,prizes:r.prizes.map((x,j)=>j===i?{...x,rank:number(e.target.value)}:x)})}/></label>
          <label>مقدار<input aria-label={'مقدار جایزه '+(i+1)} type="number" min="1" max="1000000000" step="1" required value={field(p.amount)} disabled={busy} onChange={e=>change({...r,prizes:r.prizes.map((x,j)=>j===i?{...x,amount:number(e.target.value)}:x)})}/></label></div>
          <label>نوع / واحد جایزه<input aria-label={'واحد جایزه '+(i+1)} value={p.unit} required maxLength={80} placeholder="مثلاً آیتم پلاتو" disabled={busy} onChange={e=>change({...r,prizes:r.prizes.map((x,j)=>j===i?{...x,unit:e.target.value}:x)})}/></label>
        </div>)}
        <button type="button" className="outline-button" disabled={busy||r.prizes.length>=100} onClick={()=>change({...r,prizes:[...r.prizes,{rank:Array.from({length:100},(_,i)=>i+1).find(n=>!r.prizes.some(p=>p.rank===n))??1,amount:0,unit:''}]})}>+ افزودن جایزه</button>
      </fieldset>
      <fieldset><legend>شرایط و رتبه‌بندی</legend>
        <label>حداقل درصد پاسخ صحیح برای دریافت جایزه<input aria-label="حداقل درصد پاسخ صحیح" type="number" min="0" max="100" step="1" required value={field(r.minCorrectPercent)} disabled={busy} onChange={e=>change({...r,minCorrectPercent:number(e.target.value)})}/></label>
        <label>در صورت تساوی امتیاز<select value={r.tiePolicy} disabled={busy} onChange={e=>change({...r,tiePolicy:e.target.value as PredictionRewards['tiePolicy']})}><option value="hold">تصمیم یا قرعه‌کشی با تأیید مالک</option><option value="shared">رتبهٔ مشترک؛ تحویل با تأیید مالک</option></select></label>
        <label>شرایط تکمیلی (اختیاری)<textarea value={r.conditions} maxLength={1000} rows={3} disabled={busy} onChange={e=>change({...r,conditions:e.target.value})}/></label>
        <label className="p07-confirm"><input type="checkbox" checked={r.showLeaderboard} disabled={busy} onChange={e=>change({...r,showLeaderboard:e.target.checked})}/><span>نمایش جدول امتیازها و نام و Plato ID شرکت‌کنندگان در سایت</span></label>
      </fieldset>
      <details className="p07-reward-overrides"><summary>امتیاز اختصاصی یک دیدار ({faNumber(r.overrides.length)})</summary>
        <label>انتخاب دیدار<select aria-label="دیدار با امتیاز اختصاصی" value={matchKey} disabled={busy} onChange={e=>setMatchKey(e.target.value)}><option value="">انتخاب کنید</option>{matches.filter(m=>!r.overrides.some(o=>o.matchKey===m.key)).map(m=><option key={m.key} value={m.key}>{m.label}</option>)}</select></label>
        <button type="button" className="outline-button" disabled={busy||!matchKey} onClick={()=>{change({...r,overrides:[...r.overrides,{matchKey,winner:r.points.winner,score:r.points.score}]});setMatchKey('')}}>افزودن تنظیم اختصاصی</button>
        {r.overrides.map((o,i)=><div className="p07-prize-edit" key={o.matchKey}><div className="p07-reward-heading"><strong><bdi>{matches.find(m=>m.key===o.matchKey)?.label??o.matchKey}</bdi></strong><button type="button" disabled={busy} className="outline-button" onClick={()=>change({...r,overrides:r.overrides.filter((_,j)=>j!==i)})}>حذف</button></div><div className="p07-reward-fields">{(['winner','score'] as const).map(k=><label key={k}>{k==='winner'?'برندهٔ بازی':'نتیجهٔ دقیق'}<input type="number" min="0" max="10000" step="1" required value={field(o[k])} disabled={busy} onChange={e=>change({...r,overrides:r.overrides.map((v,j)=>j===i?{...v,[k]:number(e.target.value)}:v)})}/></label>)}</div></div>)}
      </details>
      <p className="p07-window-note">پس از انتشار اولین پیش‌بینی، تنظیمات قفل می‌شوند. هیچ جایزه‌ای خودکار پرداخت نمی‌شود.</p>
      <button type="submit" className="gold-button" disabled={busy}>{busy?'در حال ذخیره…':'ذخیره قوانین و جوایز'}</button>
      {(validation||error)&&<p className="p07-window-error" role="alert">{validation||error}</p>}
      {notice&&<p className="p07-window-success" role="status">{notice}</p>}
    </form>}
  </article>;
}

export default function UniversalPredictionPage({managedEventId,getToken}:{managedEventId?:string;getToken?:()=>Promise<string>}={}){
  const embedded=managedEventId!==undefined;
  const owner=embedded||location.pathname.replace(/\/+$/,'')==='/universal-prediction-admin';
  const params=new URLSearchParams(location.search);
  const id=managedEventId??params.get('id')??'', selectedPlayer=embedded?'':params.get('player')??'';
  const [questions,setQuestions]=useState<Question[]>([]);
  const [loading,setLoading]=useState(true);
  const [plan,setPlan]=useState<Plan>();
  const [reward,setReward]=useState<PredictionRewardState>();
  const [rewardDirty,setRewardDirty]=useState(false);
  const [rewardFeedback,setRewardFeedback]=useState<{error?:string;notice?:string}>({});
  const [confirmed,setConfirmed]=useState(false);
  const [scope,setScope]=useState('all');
  const [scheduleFeedback,setScheduleFeedback]=useState<{error?:string;notice?:string}>({});
  const [cutoffDirty,setCutoffDirty]=useState(false);
  const [signedIn,setSignedIn]=useState(false);
  const [filter,setFilter]=useState<'all'|'open'|'scheduled'|'answered'|'closed'>('all');
  const [doc,setDoc]=useState<PublishedTournament>();
  const [publicationUnavailable,setPublicationUnavailable]=useState(false);
  const [legacy,setLegacy]=useState(false);
  const [type,setType]=useState<PredictionSpec['kind']>('champion');
  const [notice,setNotice]=useState('');
  const [error,setError]=useState('');
  const [busy,setBusy]=useState(false);
  const [preview,setPreview]=useState<{question:string;data:Preview}>();
  const [profile,setProfile]=useState<Profile>();
  async function api<T>(command?:object,player?:string):Promise<T>{
    const token=getToken?await getToken():(await supabase?.auth.getSession())?.data.session?.access_token;
    setSignedIn(Boolean(token));
    const params=new URLSearchParams(player?{player}:{id});
    const result=await fetchTournamentApi('/api/universal-prediction'+(owner?'-admin':'')+'?'+params,{
      method:command?'POST':'GET',headers:{...(token?{Authorization:'Bearer '+token}:{}),...(command?{'Content-Type':'application/json'}:{})},
      body:command?JSON.stringify(command):undefined,
    });
    const data=await result.json();
    if(!result.ok)throw Error(data.error);
    return data;
  }
  async function refresh(){
    if(!id)return;
    const result=await api<{questions:Question[];legacyDoc?:PublishedTournament;plan?:Plan;reward?:PredictionRewardState}>();
    setQuestions(result.questions);setPlan(result.plan);setReward(result.reward);setConfirmed(false);setCutoffDirty(false);
    if(result.legacyDoc){setLegacy(true);setType('winner');setDoc(result.legacyDoc);}
    return Boolean(result.legacyDoc);
  }
  async function run(work:()=>Promise<void>){
    setBusy(true);setError('');setNotice('');
    try{await work();}catch(e){setError((e as Error).message);}finally{setBusy(false);}
  }
  useEffect(()=>{
    if(owner&&selectedPlayer)void run(async()=>setProfile(await api<Profile>(undefined,selectedPlayer)));
    if(!id)return;
    setLoading(true);setFilter('all');setScope('all');setScheduleFeedback({});setQuestions([]);setPlan(undefined);setReward(undefined);setRewardDirty(false);setRewardFeedback({});setLegacy(false);setDoc(undefined);setPublicationUnavailable(false);
    void refresh().then(async isLegacy=>{
      if(!isLegacy){
        const response=await fetchTournamentApi('/api/published-tournaments?id='+encodeURIComponent(id));
        if(response.ok)setDoc(await response.json());
        else if(embedded)setPublicationUnavailable(true);
      }
    }).catch(e=>setError(e.message)).finally(()=>setLoading(false));
  },[id,owner,selectedPlayer]);
  // Public availability is enforced in the database; refresh on time transitions
  // without resetting the answer entry while a user is typing.
  useEffect(()=>{
    if(owner||!id||loading)return;
    const next=questions.flatMap(q=>[q.opens_at,q.closes_at]).map(d=>Date.parse(d??'')).filter(t=>t>Date.now()).sort((a,b)=>a-b)[0];
    if(!next)return;
    const timer=setTimeout(()=>void refresh().catch(e=>setError(e.message)),Math.min(next-Date.now()+500,2147483647));
    return ()=>clearTimeout(timer);
  },[questions,id,owner,loading]);
  function create(event:FormEvent<HTMLFormElement>){
    event.preventDefault();
    const data=new FormData(event.currentTarget);
    const [phase,matchId]=String(data.get('match')).split('|');
    const close=iranJalaliDateTimeToIso(String(data.get('closeDate')),String(data.get('closeTime')));
    const open=data.get('startDate')||data.get('startTime')?iranJalaliDateTimeToIso(String(data.get('startDate')),String(data.get('startTime'))):null;
    if(!close||((data.get('startDate')||data.get('startTime'))&&!open)||open&&Date.parse(open)>=Date.parse(close)){setError('تاریخ و ساعت معتبر وارد کنید.');return;}
    void run(async()=>{
      await api({kind:'create',type,title:data.get('title'),open,close,matchId,phase,
        choices:String(data.get('choices')??'').split('\n').map(option=>option.trim()).filter(Boolean)});
      await refresh();setNotice('پیش‌نویس ذخیره شد.');
    });
  }
  function apply(q:Question,kind:string){
    void run(async()=>{
      if(kind==='preview')setPreview({question:q.id,data:await api<Preview>({kind,question:q.id})});
      else {
        await api({kind,question:q.id,key:preview?.data.key});
        setPreview(undefined);await refresh();setNotice('عملیات ثبت شد.');
      }
    });
  }
  const Container=embedded?'section':'main';
  const displayAnswer=(q:Question,value:PredictionValue)=>Array.isArray(value)?value.join(' – '):q.spec.options.find(o=>o.id===value)?.label??'—';
  // Each question belongs to one meaningful status. Hide zero/one-status filters.
  const statusOf=(q:Question)=>q.own_answer!==null?'answered':q.is_open?'open':q.is_scheduled?'scheduled':'closed';
  const availableFilters=(['open','scheduled','answered','closed'] as const).map(key=>({key,count:questions.filter(q=>statusOf(q)===key).length})).filter(item=>item.count>0);
  const showFilters=!owner&&availableFilters.length>1;
  const effectiveFilter=showFilters&&availableFilters.some(item=>item.key===filter)?filter:'all';
  const visibleQuestions=questions.filter(q=>owner||effectiveFilter==='all'||statusOf(q)===effectiveFilter);
  const groups=predictionSections(visibleQuestions.map(questionEntry),doc);
  const editable=plan?.editable??plan?.items??[];
  const suggestions=predictionSections(editable.map(planEntry),doc);
  const scopeOptions=[...(editable.length?[{key:'all',label:'همهٔ پیش‌بینی‌ها',items:editable}]:[]),
    ...(editable.some(i=>i.type==='champion')?[{key:'champion',label:'قهرمان مسابقه',items:editable.filter(i=>i.type==='champion')}]:[]),
    ...(editable.some(i=>i.type!=='champion')?[{key:'all-matches',label:'همهٔ بازی‌ها',items:editable.filter(i=>i.type!=='champion')}]:[]),
    ...suggestions.filter(s=>s.key!=='champion').map(s=>({key:s.key,label:s.label,items:s.fixtures.flatMap(f=>f.entries.map(e=>e.value))})),
    ...suggestions.filter(s=>s.key!=='champion').flatMap(s=>s.fixtures.map(f=>({key:'fixture:'+f.key,label:s.label+' — '+(f.players?.map(p=>p.label).join(' / ')??f.title),items:f.entries.map(e=>e.value)})))];
  const activeScope=scopeOptions.find(o=>o.key===scope)??scopeOptions[0];
  const defaultClose=activeScope?.items.map(i=>i.close).sort()[0];
  const defaultOpen=activeScope?.items[0]?.open??null;
  const maxClose=activeScope?.items.flatMap(i=>i.latestClose===null?[]:[i.latestClose??i.close]).filter(Boolean).sort()[0];
  const championScope=activeScope?.key==='champion';
  const mixed=Boolean(activeScope?.items.some(i=>i.close!==defaultClose||(i.open??null)!==defaultOpen));
  const saveWindow=(open:string|null,close:string)=>void run(async()=>{
    if(!activeScope)return;
    setScheduleFeedback({});
    try{
      const keys=[...new Set(activeScope.items.map(cutoffKey))];
      const overrides=keys.map(key=>({key,open,close}));
      const result=await api<{plan:Plan}>({kind:'preview-plan',overrides});
      const saved=await api<{created:number;updated:number}>({kind:'save-window',key:result.plan.key,overrides});
      await refresh();
      setScheduleFeedback({notice:faNumber(saved.created+saved.updated)+' پیش‌نویس؛ زمان‌بندی ذخیره شد.'});
    }catch(e){setScheduleFeedback({error:(e as Error).message});}
  });
  const applyPlan=(kind:'save-plan'|'publish-plan')=>void run(async()=>{
    if(!plan||cutoffDirty||rewardDirty)return;
    const result=await api<{created:number;published:number}>({kind,key:plan.key,overrides:plan.overrides??[]});
    await refresh();setNotice(kind==='publish-plan'?result.published+' پیش‌بینی منتشر شد.':result.created+' پیش‌نویس ذخیره شد.');
  });
  const parent=predictionBack(owner,id,selectedPlayer,params.get('from'));
  return <Container className="p06-page p07-page p07-predictions" dir="rtl" style={embedded?{padding:0,maxWidth:'100%'}:undefined}>
    {!embedded&&<a className="outline-button" href={parent.href}>{parent.label}</a>}
    {embedded?<h3>مدیریت پیش‌بینی‌های این مسابقه</h3>:<h1>{owner?'مدیریت پیش‌بینی و سوابق بازیکن':'پیش‌بینی مسابقه'}</h1>}
    {doc&&!embedded&&<p className="p07-subtitle">{doc.title}</p>}
    {loading&&id&&<p role="status">در حال دریافت پیش‌بینی‌ها…</p>}
    {!loading&&!owner&&!questions.length&&!error&&<article><h2>پیش‌بینی‌های مسابقه</h2><p>{doc?.status==='completed'?'این مسابقه پایان یافته و پیش‌بینی منتشرشده‌ای ندارد.':'هنوز پیش‌بینی‌ای منتشر نشده است.'}</p><a href={parent.href}>مشاهدهٔ برنامه و نتایج مسابقه</a></article>}
    {!owner&&!loading&&reward?.settings&&questions.length>0&&<PublicPrize settings={reward.settings}/>}
    {!loading&&showFilters&&<div className="p07-summary p07-public-filters" role="group" aria-label="فیلتر پیش‌بینی‌ها">{([{key:'all',count:questions.length},...availableFilters] as const).map(({key,count})=><button type="button" className={key===effectiveFilter?'gold-button':'outline-button'} aria-pressed={key===effectiveFilter} key={key} onClick={()=>setFilter(key)}>{key==='all'?'همه':faNumber(count)+' '+({open:'باز',scheduled:'به‌زودی',answered:'ثبت‌شده',closed:'بسته'}[key])}</button>)}</div>}
    {notice&&<p role="status">{notice}</p>}{error&&<p role="alert">{error}</p>}
    {embedded&&publicationUnavailable&&<p role="status">نسخهٔ عمومی فعال مسابقه در دسترس نیست. برای ساخت پیش‌بینی، ابتدا انتشار آن را در <a href={adaptiveAnnouncementLink(id)}>مرکز اطلاع‌رسانی مسابقات</a> بررسی کنید.</p>}
    {owner&&!embedded&&<section>
      <h2>بانک مرکزی بازیکنان</h2>
      <form onSubmit={event=>{
        event.preventDefault();const player=String(new FormData(event.currentTarget).get('player'));
        void run(async()=>{setProfile(undefined);setProfile(await api<Profile>(undefined,player));});
      }}>
        <label>شناسه بازیکن در بانک <input name="player" defaultValue={selectedPlayer} required dir="ltr"/></label>
        <button disabled={busy}>نمایش سوابق</button>
      </form>
      {profile&&<><ul>{profile.entries.map(entry=><li key={entry.tournament_id}>{entry.title} {entry.team_name} {entry.captain?'کاپیتان':''}
        {entry.group_points!=null&&<p>مرحلهٔ گروهی، امتیاز {entry.group_points}، برد {entry.group_wins}، باخت {entry.group_losses}</p>}
        <ul>{entry.results.map((result,index)=><li key={result.revision}>{index===0?'آخرین نسخه':'نسخهٔ پیشین'} {result.revision}، {result.placement==='1'?'قهرمان':result.placement?'رتبه '+result.placement:'حضور ثبت‌شده'}</li>)}</ul>
      </li>)}</ul>
      {profile.membershipHistory.length>0&&<><h3>تغییرات ترکیب تیم</h3><ul>{profile.membershipHistory.map(change=>
        <li key={change.tournament_id+change.created_at}>{change.title} {change.team_name} — {change.joined?'ورود':'خروج'} — {change.reason}</li>)}</ul></>}
      {profile.legacyEntries.length>0&&<><h3>حضورهای تاریخی</h3><ul>{profile.legacyEntries.map(entry=>
        <li key={entry.event_key}>{entry.event_key} {entry.registration_status}</li>)}</ul></>}
      <h3>محرومیت‌ها</h3><ul>{profile.suspensions?.map(item=><li key={item.id}>{item.reason} — {item.status}</li>)}</ul></>}
      {id&&!legacy&&<button disabled={busy} onClick={()=>void run(async()=>{await api({kind:'registry'});setNotice('سوابق و رتبه‌ها ثبت شدند.');})}>ثبت سوابق فهرست قفل‌شده</button>}
    </section>}
    {owner&&doc&&reward&&<RewardEditor key={id+'|'+reward.revision+'|'+reward.locked} reward={reward} doc={doc} busy={busy} onDirty={dirty=>{setRewardDirty(dirty);setConfirmed(false);setRewardFeedback({})}} onSave={settings=>void run(async()=>{try{await api({kind:'save-reward-settings',settings,revision:reward.revision});await refresh();setRewardDirty(false);setRewardFeedback({notice:'قوانین و جوایز این مسابقه ذخیره شد.'})}catch(e){setRewardFeedback({error:(e as Error).message})}})} {...rewardFeedback}/>}
    {owner&&reward?.standings?.final&&<details className="p07-plan">
      <summary>انتشار جدول نهایی پیش‌بینی در سایت</summary>
      <p>{reward.standings.finalPublic?'نسخهٔ فعلی جدول نهایی منتشر شده است.':'این نسخه از جدول نهایی هنوز به‌صورت جداگانه منتشر نشده است.'} قوانین جایزه و تنظیم نمایش قبلی تغییر نمی‌کنند.</p>
      <PublicStandings reward={reward} ownerPreview/>
      <form key={reward.standings.finalDigest??'pending'} onSubmit={e=>{e.preventDefault();const f=new FormData(e.currentTarget);if(f.get('finalConfirmed')!=='on')return;const enabled=!reward.standings?.finalPublic;void run(async()=>{await api({kind:'final-publication',enabled,digest:reward.standings?.finalDigest,confirmed:true});await refresh();setNotice(enabled?'جدول نهایی منتشر شد.':'انتشار جداگانهٔ جدول نهایی لغو شد.')})}}>
        <label><input name="finalConfirmed" type="checkbox" required disabled={busy}/> {reward.standings.finalPublic?'لغو انتشار جداگانه را تأیید می‌کنم.':'نمایش نام، Plato ID و نتیجهٔ نهایی شرکت‌کنندگان این مسابقه را تأیید می‌کنم.'}</label>
        <button type="submit" disabled={busy||!reward.standings.finalDigest}>{reward.standings.finalPublic?'لغو انتشار جداگانه':'انتشار جدول نهایی'}</button>
      </form>
    </details>}
    {owner&&doc&&reward?.locked&&<details className="p07-plan">
      <summary>کنارگذاری حساب آزمایشی از نتایج این مسابقه</summary>
      <p>رأی حذف نمی‌شود؛ فقط از آمار رسمی، ارزیابی، رتبه‌بندی و جایزه کنار گذاشته می‌شود. فقط پیش از ثبت نخستین ارزیابی امکان‌پذیر است.</p>
      <form key={id} onSubmit={e=>{e.preventDefault();const f=new FormData(e.currentTarget);const platoId=String(f.get('testId')??'').trim();const reason=String(f.get('testReason')??'').trim();if(!platoId||!reason||f.get('testConfirmed')!=='on')return;void run(async()=>{await api({kind:'exclude-test',platoId,reason,confirmed:true});await refresh();setNotice('حساب آزمایشی از نتایج رسمی این مسابقه کنار گذاشته شد؛ رأی اصلی محفوظ است.')})}}>
        <label>Plato ID حساب آزمایشی <input name="testId" dir="ltr" maxLength={80} required disabled={busy}/></label>
        <label>دلیل کنارگذاری <input name="testReason" maxLength={500} required disabled={busy}/></label>
        <label><input name="testConfirmed" type="checkbox" required disabled={busy}/> تأیید می‌کنم این حساب آزمایشی است و نباید در جایزه و نتایج رسمی لحاظ شود.</label>
        <button type="submit" disabled={busy}>ثبت کنارگذاری حساب آزمایشی</button>
      </form>
    </details>}
    {owner&&plan&&<article className="p07-plan">
      <h2>مدیریت و زمان‌بندی پیش‌بینی</h2>
      <div className="p07-stats">
        <div><strong>{faNumber(plan.items.length)}</strong><span>سؤال پیشنهادی</span></div>
        <div><strong>{faNumber(plan.drafts.length)}</strong><span>آمادهٔ انتشار</span></div>
      </div>
      {(plan.waiting>0||plan.unscheduled>0||plan.expired>0)&&<div className="p07-awaiting" role="status">
        {plan.waiting>0&&<span>{faNumber(plan.waiting)} بازی در انتظار تعیین حریف</span>}
        {plan.unscheduled>0&&<span>{faNumber(plan.unscheduled)} بازی بدون زمان معتبر</span>}
        {plan.expired>0&&<span>{faNumber(plan.expired)} بازی با مهلت گذشته</span>}
      </div>}
      {activeScope&&defaultClose!==undefined&&<section className="p07-cutoff-editor" aria-label="زمان‌بندی پیش‌بینی">
        <h3>زمان‌بندی ثبت پاسخ</h3>
        <label>انتخاب محدوده<select aria-label="اعمال مهلت برای" value={activeScope.key} disabled={busy} onChange={e=>{setScope(e.target.value);setCutoffDirty(false);setConfirmed(false);setScheduleFeedback({})}}>{scopeOptions.map(o=><option key={o.key} value={o.key}>{o.label} · {faNumber(o.items.length)} سؤال</option>)}</select></label>
        <WindowEditor key={activeScope.key+'|'+defaultClose+'|'+defaultOpen} initialOpen={defaultOpen} initialClose={defaultClose} maxClose={maxClose} champion={championScope} mixed={mixed} busy={busy} onSave={saveWindow} onDirty={dirty=>{setCutoffDirty(dirty);setConfirmed(false);setScheduleFeedback({})}} {...scheduleFeedback}/>
      </section>}
      {editable.length>0&&<SectionPicker sections={suggestions} title="مرحله یا گروه پیشنهادها" render={fixture=><article key={fixture.key} className="p07-fixture p07-suggestion">
        <FixtureHeader fixture={fixture}/>
        <div className="p07-window-preview">{fixture.entries.map(entry=><div key={entry.key}><strong>{kindLabel(entry.kind)}</strong><span>{entry.value.draftId?'ذخیره‌شده':'پیشنهادی'}</span><small>شروع: {entry.value.open?formatDeadline(entry.value.open):'پس از انتشار'}</small><small>پایان: {formatDeadline(entry.close)}</small></div>)}</div>
        {fixture.entries[0]?.kind==='champion'&&<ChampionCandidates options={fixture.entries[0].value.spec?.options??[]}/>}

      </article>}/>}
      {rewardDirty&&<p className="p07-window-note">تغییرات قوانین و جوایز هنوز ذخیره نشده است.</p>}
      {reward&&!reward.settings&&<p className="p07-window-note">جایزه تعریف نشده است؛ انتشار به معنی پیش‌بینی بدون جایزه خواهد بود.</p>}
      {editable.some(i=>i.type==='champion'&&!i.close)&&<p className="p07-window-note">مهلت قهرمان هنوز تعیین نشده؛ ابتدا از محدودهٔ «قهرمان مسابقه» زمان‌بندی را ذخیره کنید.</p>}
      {cutoffDirty&&<p className="p07-window-note">تغییرات زمان‌بندی هنوز ذخیره نشده است.</p>}
      <div className="p07-actions"><button className="outline-button" type="button" disabled={busy} onClick={()=>void run(async()=>{await refresh()})}>تازه‌سازی پیشنهادها</button>
      {plan.items.length>0&&<button type="button" className="outline-button" disabled={busy||cutoffDirty||rewardDirty} onClick={()=>applyPlan('save-plan')}>ذخیرهٔ همهٔ پیش‌نویس‌ها</button>}</div>
      {(plan.items.length+plan.drafts.length)>0&&<div className="p07-publish">
        <label className="p07-confirm"><input type="checkbox" checked={confirmed} disabled={busy||cutoffDirty||rewardDirty} onChange={event=>setConfirmed(event.target.checked)}/><span>فهرست، زمان‌ها و قوانین جایزه را برای انتشار تأیید می‌کنم</span></label>
        <button className="gold-button" type="button" disabled={busy||!confirmed||cutoffDirty||rewardDirty} onClick={()=>applyPlan('publish-plan')}>انتشار {faNumber(plan.items.length+plan.drafts.length)} پیش‌بینی</button>
      </div>}
    </article>}
    {owner&&doc&&<details className="p07-manual"><summary>ساخت پیش‌بینی دستی</summary><form className="p07-manual-form" onSubmit={create}>
      <label>عنوان <input name="title" maxLength={160} required/></label>
      <label>نوع <select value={type} onChange={event=>setType(event.target.value as PredictionSpec['kind'])}>
        {!legacy&&<option value="champion">قهرمان</option>}<option value="winner">نتیجهٔ بازی</option>
        {!legacy&&<><option value="score">امتیاز دقیق</option><option value="custom">سفارشی</option></>}
      </select></label>
      {(type==='winner'||type==='score')&&<label>بازی <select name="match" required>
        {([['group',doc.groupMatches],['knockout',doc.knockoutMatches]] as const).flatMap(([phase,matches])=>
          (matches??[]).filter(match=>!match.result&&(!legacy||Boolean(match.scheduledAt))&&match.slots.every(slot=>slot.entrant?.publicId)).map(match=>
            <option key={phase+match.matchId} value={phase+'|'+match.matchId}>{matchLabels(match).join(' — ')}</option>))}
      </select></label>}
      {type==='custom'&&<label>گزینه‌ها، هر گزینه در یک سطر <textarea name="choices" required/></label>}
      {legacy&&<p>فقط بازی بدون نتیجه با زمان رسمی ثبت‌شده برای پیش‌بینی قابل انتخاب است.</p>}
      <label>تاریخ شمسی شروع (اختیاری؛ خالی = بعد از انتشار) <input name="startDate" placeholder="۱۴۰۵/۱۰/۰۵" dir="ltr"/></label>
      <label>ساعت شروع <input type="time" name="startTime" dir="ltr"/></label>
      <label>تاریخ شمسی مهلت ثبت پیش‌بینی <input name="closeDate" placeholder="۱۴۰۵/۱۰/۰۵" dir="ltr" required/></label>
      <label>ساعت ایران <input type="time" name="closeTime" dir="ltr" required/></label>
      <button className="gold-button" disabled={busy}>ذخیرهٔ پیش‌نویس</button>
    </form></details>}
    {!owner&&!loading&&questions.length>0&&groups.length===0&&<p>پیش‌بینی‌ای در این بخش وجود ندارد.</p>}
    {groups.length>0&&<section className="p07-round">
      {owner&&<h2>پیش‌بینی‌های ذخیره‌شده</h2>}
      <SectionPicker sections={groups} compact={!owner} title="مرحله یا گروه پیش‌بینی‌ها" render={fixture=><article key={fixture.key} className="p07-fixture">
      <FixtureHeader fixture={fixture}/>
      {fixture.entries.map(entry=>{const q=entry.value;return <div key={q.id} className="p07-question">
      <div className="p07-question-heading">{(owner||fixture.players||q.title!==fixture.title)&&<h3>{fixture.players?kindLabel(q.spec.kind):q.title===fixture.title?kindLabel(q.spec.kind):q.title}</h3>}
      <span className={'p07-state '+(q.is_open?'p07-state-open':'')}>{q.status==='draft'?'پیش‌نویس':q.is_open?'باز برای ثبت':q.is_scheduled?'در انتظار شروع':q.official_answer!==undefined?'نتیجه مشخص شد':'بسته'}</span></div>
      {new Set(fixture.entries.map(e=>e.close)).size>1&&<p className="p07-deadline">مهلت ثبت <time dateTime={q.closes_at}>{formatDeadline(q.closes_at)}</time></p>}
      {reward?.settings&&(owner||questions.length>1&&predictionRewardPoints(reward.settings,q.spec)>0)&&<p className="p07-deadline"><span>امتیاز پاسخ صحیح</span><strong>{faNumber(predictionRewardPoints(reward.settings,q.spec))}</strong></p>}
      {(owner||q.is_scheduled)&&<p className="p07-deadline"><span>شروع ثبت</span><span>{q.opens_at?formatDeadline(q.opens_at):'پس از انتشار'}</span></p>}
      {!owner&&q.own_answer!==null&&<p>پاسخ ثبت‌شده: {displayAnswer(q,q.own_answer)}</p>}
      {!owner&&q.official_answer!==undefined&&<p>نتیجهٔ رسمی: {displayAnswer(q,q.official_answer)}</p>}
      {!owner&&q.own_answer!==null&&!q.is_open&&!q.is_scheduled&&<p role="status">وضعیت پیش‌بینی: {q.official_answer===undefined?'در انتظار نتیجهٔ رسمی':equalPrediction(q.own_answer,q.official_answer)?'صحیح':'نادرست'}</p>}
      {q.spec.kind==='champion'&&(owner||q.own_answer===null&&(q.is_scheduled||q.is_open&&!signedIn))&&<ChampionCandidates options={q.spec.options}/>}
      {!owner&&q.is_open&&!signedIn&&<p>برای ثبت پیش‌بینی، <a href="/account/">وارد حساب کاربری شوید.</a></p>}
      {!owner&&signedIn&&q.is_open&&q.own_answer===null&&<form className="p07-answer" onSubmit={event=>{
        event.preventDefault();const data=new FormData(event.currentTarget);
        const answer=q.spec.kind==='score'?[Number(data.get('first')),Number(data.get('second'))]:data.get('option');
        if(!acceptsPrediction(q.spec,answer)){setError('نتیجه با قوانین این مرحله سازگار نیست.');return;}
        void run(async()=>{await api({kind:'answer',question:q.id,answer});await refresh();setNotice('پاسخ ثبت شد.');});
      }}>
        {q.spec.kind==='score'?<>
          <label><bdi>{q.spec.options[0]?.label}</bdi>{q.spec.options[0]?.platoId&&<small className="p06-plato-id" dir="ltr">{q.spec.options[0]?.platoId}</small>} <input name="first" type="number" min={q.spec.kind==='score'?q.spec.scoreRule?.min??0:0} max={q.spec.kind==='score'?q.spec.scoreRule?.max:undefined} step="1" required/></label>
          <label><bdi>{q.spec.options[1]?.label}</bdi>{q.spec.options[1]?.platoId&&<small className="p06-plato-id" dir="ltr">{q.spec.options[1]?.platoId}</small>} <input name="second" type="number" min={q.spec.kind==='score'?q.spec.scoreRule?.min??0:0} max={q.spec.kind==='score'?q.spec.scoreRule?.max:undefined} step="1" required/></label>
        </>:q.spec.kind==='champion'?<ChampionCandidates options={q.spec.options} selectable/>:<div className="p07-options">{q.spec.options.map(option=><label className="p07-choice" key={option.id}><input type="radio" name="option" value={option.id} required/><span><bdi>{option.label}</bdi>{option.platoId&&<small dir="ltr">{option.platoId}</small>}</span></label>)}</div>}
        <button className="gold-button" disabled={busy}>ثبت پاسخ</button>
      </form>}
      {owner&&doc&&q.status==='draft'&&<details className="p07-draft-edit"><summary>ویرایش زمان‌بندی این سؤال</summary>
      <WindowEditor key={q.id+'|'+q.closes_at+'|'+q.opens_at} initialOpen={q.opens_at} initialClose={q.closes_at} champion={q.spec.kind==='champion'} maxClose={q.spec.kind==='champion'?editable.find(i=>i.draftId===q.id)?.latestClose??undefined:undefined} busy={busy} onSave={(open,close)=>void run(async()=>{await api({kind:'update-window',question:q.id,open,close});await refresh();setNotice('زمان‌بندی سؤال ذخیره شد.')})} error={error}/>
      </details>}
      {owner&&q.status==='draft'&&<button disabled={busy||rewardDirty} onClick={()=>apply(q,'publish')}>انتشار سؤال</button>}
      {owner&&q.status==='published'&&<button disabled={busy} onClick={()=>apply(q,'close')}>بستن ثبت پاسخ</button>}
      {owner&&q.status!=='draft'&&!q.is_open&&!q.is_scheduled&&<>
        {q.spec.kind==='custom'&&<form onSubmit={event=>{
          event.preventDefault();const data=new FormData(event.currentTarget);
          void run(async()=>{await api({kind:'custom-key',question:q.id,answer:data.get('answer'),reason:data.get('reason')});setPreview(undefined);await refresh();setNotice('کلید سفارشی ثبت شد.');});
        }}>
          <label>گزینهٔ صحیح <select name="answer">{q.spec.options.map(option=><option key={option.id} value={option.id}>{option.label}</option>)}</select></label>
          <label>دلیل <input name="reason" maxLength={500} required/></label><button disabled={busy}>ثبت کلید سفارشی</button>
        </form>}
        <button disabled={busy} onClick={()=>apply(q,'preview')}>پیش‌نمایش ارزیابی</button>
        {preview?.question===q.id&&<><p>پاسخ صحیح {preview.data.correct} از {preview.data.total}</p>
          <button disabled={busy} onClick={()=>apply(q,'record')}>ثبت نسخهٔ ارزیابی ایزوله</button></>}
      </>}
    </div>})}</article>}/></section>}
    {!owner&&!loading&&reward&&questions.length>0&&<PublicStandings reward={reward}/>}
  </Container>;
}
