import {adaptiveAnnouncementLink,predictionBack} from './engineNavigation';
import { fetchTournamentApi } from './tournamentApi';
import {useEffect,useState,type FormEvent} from 'react';
import {supabase} from './supabase';
import {matchLabels,stageLabel,footballGroupLabel,type PublishedTournament} from './publishedTournament';
import {acceptsPrediction,type PredictionSpec,type PredictionValue} from './universalPrediction';
import type {PredictionCoverage} from './predictionCoverage';
import './tournamentPublication.css';

type Question={id:string;title:string;status:string;closes_at:string;spec:PredictionSpec;own_answer:PredictionValue|null;is_open:boolean;official_answer?:PredictionValue};
type Plan=PredictionCoverage & {key:string;drafts:string[]};
type Preview={key:string;answer:PredictionValue;total:number;correct:number};
type Profile={entries:{tournament_id:string;title:string;team_name:string|null;captain:boolean;group_points:number|null;group_wins:number|null;group_losses:number|null;results:{revision:number;placement:string|null}[]}[];
  membershipHistory:{tournament_id:string;title:string;team_name:string|null;reason:string;created_at:string;joined:boolean}[];
  legacyEntries:{event_key:string;registration_status:string|null;registered_at:string|null}[];
  suspensions:{id:string;reason:string;status:string}[]};

export default function UniversalPredictionPage({managedEventId,getToken}:{managedEventId?:string;getToken?:()=>Promise<string>}={}){
  const embedded=managedEventId!==undefined;
  const owner=embedded||location.pathname.replace(/\/+$/,'')==='/universal-prediction-admin';
  const params=new URLSearchParams(location.search);
  const id=managedEventId??params.get('id')??'', selectedPlayer=embedded?'':params.get('player')??'';
  const [questions,setQuestions]=useState<Question[]>([]);
  const [loading,setLoading]=useState(true);
  const [plan,setPlan]=useState<Plan>();
  const [confirmed,setConfirmed]=useState(false);
  const [signedIn,setSignedIn]=useState(false);
  const [filter,setFilter]=useState<'all'|'open'|'answered'|'closed'>('all');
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
    const result=await api<{questions:Question[];legacyDoc?:PublishedTournament;plan?:Plan}>();
    setQuestions(result.questions);setPlan(result.plan);setConfirmed(false);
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
    setLoading(true);setFilter('all');setQuestions([]);setPlan(undefined);setLegacy(false);setDoc(undefined);setPublicationUnavailable(false);
    void refresh().then(async isLegacy=>{
      if(!isLegacy){
        const response=await fetchTournamentApi('/api/published-tournaments?id='+encodeURIComponent(id));
        if(response.ok)setDoc(await response.json());
        else if(embedded)setPublicationUnavailable(true);
      }
    }).catch(e=>setError(e.message)).finally(()=>setLoading(false));
  },[id,owner,selectedPlayer]);
  function create(event:FormEvent<HTMLFormElement>){
    event.preventDefault();
    const data=new FormData(event.currentTarget);
    const [phase,matchId]=String(data.get('match')).split('|');
    const close=new Date(String(data.get('close'))).toISOString();
    void run(async()=>{
      await api({kind:'create',type,title:data.get('title'),close,matchId,phase,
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
  const groups=new Map<string,Question[]>();
  questions.filter(q=>owner||filter==='all'||(filter==='open'&&q.is_open&&q.own_answer===null)||(filter==='answered'&&q.own_answer!==null)||(filter==='closed'&&!q.is_open)).forEach(q=>{
    let label=q.spec.kind==='champion'?'قهرمان مسابقه':q.spec.kind==='custom'?'پیش‌بینی‌های ویژه':'پیش‌بینی بازی‌ها';
    if('matchId' in q.spec){const spec=q.spec;const match=(spec.phase==='group'?doc?.groupMatches:doc?.knockoutMatches)?.find(m=>m.matchId===spec.matchId);if(match)label=stageLabel(match.stage)+(match.groupId?' · گروه '+footballGroupLabel(doc?.gameCode??'',match.groupId):'')+(match.scheduledAt?' · '+new Date(match.scheduledAt).toLocaleDateString('fa-IR',{timeZone:'Asia/Tehran'}):'');}
    groups.set(label,[...groups.get(label)??[],q]);
  });
  const applyPlan=(kind:'save-plan'|'publish-plan')=>void run(async()=>{
    if(!plan)return;
    const result=await api<{created:number;published:number}>({kind,key:plan.key});
    await refresh();setNotice(kind==='publish-plan'?result.published+' پیش‌بینی منتشر شد.':result.created+' پیش‌نویس ذخیره شد.');
  });
  const parent=predictionBack(owner,id,selectedPlayer,params.get('from'));
  return <Container className="p06-page p07-page" dir="rtl" style={embedded?{padding:0,maxWidth:'100%'}:undefined}>
    {!embedded&&<a className="outline-button" href={parent.href}>{parent.label}</a>}
    {embedded?<h3>مدیریت پیش‌بینی‌های این مسابقه</h3>:<h1>{owner?'مدیریت پیش‌بینی و سوابق بازیکن':'پیش‌بینی مسابقه'}</h1>}
    {doc&&!embedded&&<p className="p07-subtitle">{doc.title}</p>}
    {loading&&id&&<p role="status">در حال دریافت پیش‌بینی‌ها…</p>}
    {!loading&&!owner&&!questions.length&&!error&&<article><h2>پیش‌بینی‌های مسابقه</h2><p>{doc?.status==='completed'?'این مسابقه پایان یافته و پیش‌بینی منتشرشده‌ای ندارد.':'هنوز پیش‌بینی‌ای منتشر نشده است.'}</p><a href={parent.href}>مشاهدهٔ برنامه و نتایج مسابقه</a></article>}
    {!owner&&!loading&&questions.length>0&&<div className="p07-summary" role="group" aria-label="فیلتر پیش‌بینی‌ها">{(['all','open','answered','closed'] as const).map(key=><button type="button" className={key===filter?'gold-button':'outline-button'} aria-pressed={key===filter} key={key} onClick={()=>setFilter(key)}>{key==='all'?'همه':key==='open'?questions.filter(q=>q.is_open&&q.own_answer===null).length+' باز':key==='answered'?questions.filter(q=>q.own_answer!==null).length+' پاسخ ثبت‌شده':questions.filter(q=>!q.is_open).length+' بسته'}</button>)}</div>}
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
    {owner&&plan&&<article className="p07-plan"><h2>پیش‌نویس خودکار مسابقه</h2><p>{plan.items.length} سؤال پیشنهادی جدید · {plan.drafts.length} پیش‌نویس آمادهٔ انتشار</p>
      {(plan.waiting>0||plan.unscheduled>0||plan.expired>0)&&<p>{plan.waiting} بازی در انتظار تعیین حریف · {plan.unscheduled} بدون زمان معتبر · {plan.expired} با مهلت گذشته</p>}
      {plan.items.length>0&&<details><summary>مشاهدهٔ همهٔ پیشنهادها و مهلت‌ها</summary><ul>{plan.items.map((item,index)=><li key={index}>{item.title} · {new Date(item.close).toLocaleString('fa-IR',{timeZone:'Asia/Tehran'})}</li>)}</ul></details>}
      <div className="p06-toolbar"><button className="outline-button" type="button" disabled={busy} onClick={()=>void run(async()=>{await refresh()})}>تازه‌سازی پیشنهادها</button>
      {plan.items.length>0&&<button type="button" className="outline-button" disabled={busy} onClick={()=>applyPlan('save-plan')}>ذخیرهٔ همهٔ پیش‌نویس‌ها</button>}</div>
      {(plan.items.length+plan.drafts.length)>0&&<><label className="p07-choice"><input type="checkbox" checked={confirmed} onChange={event=>setConfirmed(event.target.checked)}/>پیش‌نمایش و مهلت‌ها را تأیید می‌کنم</label><button className="gold-button" type="button" disabled={busy||!confirmed} onClick={()=>applyPlan('publish-plan')}>انتشار یکجای پیش‌بینی‌ها</button></>}
    </article>}
    {owner&&doc&&<section><h2>پیش‌نویس جدید</h2><form onSubmit={create}>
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
      <label>مهلت ثبت به وقت دستگاه <input type="datetime-local" name="close" required/></label>
      <button disabled={busy}>ذخیرهٔ پیش‌نویس</button>
    </form></section>}
    {!owner&&!loading&&questions.length>0&&groups.size===0&&<p>پیش‌بینی‌ای در این بخش وجود ندارد.</p>}
    {[...groups].map(([heading,items])=><section key={heading} className="p07-round"><h2>{heading}</h2>{items.map(q=><article key={q.id} className="p07-question">
      <h3>{q.title}</h3><p className="p07-deadline">مهلت ثبت {new Date(q.closes_at).toLocaleString('fa-IR',{timeZone:'Asia/Tehran'})}</p>
      <p>{q.status==='draft'?'پیش‌نویس':q.is_open?'باز برای ثبت':q.official_answer!==undefined?'نتیجه مشخص شد':'بسته'}</p>
      {!owner&&q.own_answer!==null&&<p>پاسخ ثبت‌شده: {displayAnswer(q,q.own_answer)}</p>}
      {!owner&&q.official_answer!==undefined&&<p>نتیجهٔ رسمی: {displayAnswer(q,q.official_answer)}</p>}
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
        </>:<div className="p07-options">{q.spec.options.map(option=><label className="p07-choice" key={option.id}><input type="radio" name="option" value={option.id} required/><span><bdi>{option.label}</bdi>{option.platoId&&<small dir="ltr">{option.platoId}</small>}</span></label>)}</div>}
        <button className="gold-button" disabled={busy}>ثبت پاسخ</button>
      </form>}
      {owner&&q.status==='draft'&&<button disabled={busy} onClick={()=>apply(q,'publish')}>انتشار سؤال</button>}
      {owner&&q.status==='published'&&<button disabled={busy} onClick={()=>apply(q,'close')}>بستن ثبت پاسخ</button>}
      {owner&&q.status!=='draft'&&!q.is_open&&<>
        {q.spec.kind==='custom'&&<form onSubmit={event=>{
          event.preventDefault();const data=new FormData(event.currentTarget);
          void run(async()=>{await api({kind:'custom-key',question:q.id,answer:data.get('answer'),reason:data.get('reason')});setPreview(undefined);setNotice('کلید سفارشی ثبت شد.');});
        }}>
          <label>گزینهٔ صحیح <select name="answer">{q.spec.options.map(option=><option key={option.id} value={option.id}>{option.label}</option>)}</select></label>
          <label>دلیل <input name="reason" maxLength={500} required/></label><button disabled={busy}>ثبت کلید سفارشی</button>
        </form>}
        <button disabled={busy} onClick={()=>apply(q,'preview')}>پیش‌نمایش ارزیابی</button>
        {preview?.question===q.id&&<><p>پاسخ صحیح {preview.data.correct} از {preview.data.total}</p>
          <button disabled={busy} onClick={()=>apply(q,'record')}>ثبت نسخهٔ ارزیابی ایزوله</button></>}
      </>}
    </article>)}</section>)}
  </Container>;
}
