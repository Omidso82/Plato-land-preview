import {announcementBack,enginePublicationLink,eventFromList,ownerPredictionLink} from './engineNavigation';
import { fetchTournamentApi } from './tournamentApi';
import {useEffect,useState} from 'react';
import {supabase} from './supabase';
import {telegramTemplates,type PublicationSections,type TelegramTemplate} from './publishedTournament';
import './tournamentPublication.css';

const names:Record<TelegramTemplate,string>={overview:'اطلاعیه، بازیکنان و سیدبندی',schedule:'برنامهٔ بازی‌ها',results:'جدول‌ها و نتایج رسمی',knockout:'براکت و نتایج حذفی'};
const options:Record<keyof PublicationSections,string>={
  roster:'فهرست شرکت‌کنندگان',memberNames:'نام و نقش اعضای تیم و جزئیات نتیجهٔ ترکیبی',
  groups:'گروه‌ها و برنامه',groupResults:'نتایج، جدول و صعود گروهی',
  knockout:'براکت و برنامهٔ حذفی',knockoutResults:'نتایج حذفی، فینال و رده‌بندی',
};
type Event={id:string;title:string;active:boolean};
type Destination='test_group'|'main_channel';
const destinationLabels:Record<Destination,string>={test_group:'گروه آزمایشی تلگرام',main_channel:'کانال اصلی تلگرام'};
const deliveryLabels:Record<string,string>={reserved:'نیازمند بررسی',sent:'ارسال شد',unconfirmed:'تأیید نشده؛ دوباره ارسال نکنید'};
type Preview={pages:string[];key:string;revision:number;deliveryEnabled:boolean;destinations:Destination[];history?:{destination:Destination|null;state:string;part:number;revision:number;template:string;created_at:string}[]};

export default function TournamentAnnouncements({telegramOnly=false}:{telegramOnly?:boolean}={}){
  const [events,setEvents]=useState<Event[]>([]),[id,setId]=useState('');
  const routeParams=new URLSearchParams(location.search),requestedId=routeParams.get('id')??'',origin=routeParams.get('from');
  const parent=announcementBack(id||requestedId,origin);
  const [template,setTemplate]=useState<TelegramTemplate>('overview'),[preview,setPreview]=useState<Preview>();
  const [sections,setSections]=useState<PublicationSections>({roster:false,memberNames:false,groups:false,groupResults:false,knockout:false,knockoutResults:false});
  const [status,setStatus]=useState(''),[error,setError]=useState(''),[busy,setBusy]=useState(false);
  const [confirm,setConfirm]=useState(false),[part,setPart]=useState(0);
  const [allParts,setAllParts]=useState(false);
  const [targets,setTargets]=useState<Destination[]>([]);
  const [ready,setReady]=useState(false);
  async function api<T>(eventId:string,kind?:object):Promise<T>{
    const token=(await supabase?.auth.getSession())?.data.session?.access_token;
    if(!token)throw Error('ابتدا وارد حساب مالک شوید.');
    const query=new URLSearchParams({template});
    if(eventId)query.set('id',eventId);
    const response=await fetchTournamentApi('/api/tournament-announcements?'+query,{method:kind?'POST':'GET',
      headers:{Authorization:'Bearer '+token,...(kind?{'Content-Type':'application/json'}:{})},body:kind?JSON.stringify(kind):undefined});
    const result=await response.json();
    if(!response.ok)throw Error(result.error||'عملیات انجام نشد.');
    return result;
  }
  useEffect(()=>{let active=true;
    void api<{events:Event[]}>('').then(result=>{if(active){setEvents(result.events);setId(eventFromList(requestedId,result.events));setReady(true)}})
      .catch(e=>{if(active)setError(e.message)});
    return()=>{active=false};
  },[]);
  async function run(work:()=>Promise<void>){
    setBusy(true);setError('');setStatus('');
    try{await work()}catch(e){setError((e as Error).message)}finally{setBusy(false)}
  }
  function clearPreview(){setPreview(undefined);setConfirm(false);setPart(0);setTargets([]);setAllParts(false)}
  const alreadyReserved=(destination:Destination,index=part)=>Boolean(preview?.history?.some(item=>item.revision===preview?.revision&&item.template===template&&item.part===index&&(item.destination===null||item.destination===destination)));
  const pendingParts=(destination:Destination)=>allParts&&preview?preview.pages.map((_,index)=>index).filter(index=>!alreadyReserved(destination,index)):alreadyReserved(destination)?[]:[part];
  const Wrapper=telegramOnly?'section':'main';
  return <Wrapper className="p06-page" dir="rtl">{!telegramOnly&&<><a className="outline-button" href={parent.href}>{parent.label}</a><h1>مرکز اطلاع‌رسانی مسابقات</h1></>}
    {error&&<p role="alert">{error}</p>}{status&&<p role="status">{status}</p>}
    {!telegramOnly&&id&&import.meta.env.VITE_P07_PREDICTIONS==="true"&&<a href={ownerPredictionLink(id,origin)}>مدیریت پیش‌بینی و سوابق</a>}
    {ready&&(!events.length?<p>مسابقه‌ای برای انتشار وجود ندارد.</p>:<>
      <label>مسابقه<select aria-label="انتخاب مسابقه" value={id} disabled={busy} onChange={event=>{setId(event.target.value);clearPreview();}}>
        {events.map(event=><option key={event.id} value={event.id}>{event.title}</option>)}</select></label>
      {!telegramOnly&&<><fieldset><legend>بخش‌های نسخهٔ عمومی</legend><p>برای انتشار نتیجهٔ حذفیِ مسابقهٔ گروهی، نتایج و صعود گروهی را هم انتخاب کنید.</p>
        {Object.entries(options).map(([field,label])=>{
          const key=field as keyof PublicationSections;
          const disabled=busy||(key==='memberNames'&&!sections.roster)||(key==='groupResults'&&!sections.groups)||(key==='knockoutResults'&&!sections.knockout);
          return <label key={field}><input type="checkbox" checked={sections[key]&&!disabled} disabled={disabled}
            onChange={event=>setSections(old=>({...old,[key]:event.target.checked}))}/>{label}</label>;
        })}
      </fieldset>
      <div className="p06-toolbar">
        <button className="gold-button" disabled={busy} type="button" onClick={()=>void run(async()=>{
          await api(id,{kind:'publish',sections});clearPreview();setStatus('نسخهٔ عمومی ثبت شد.');
          setEvents(old=>old.map(event=>event.id===id?{...event,active:true}:event));
        })}>ثبت نسخهٔ عمومی</button>
        <button className="outline-button" disabled={busy||!events.find(event=>event.id===id)?.active} type="button" onClick={()=>void run(async()=>{
          await api(id,{kind:'revoke'});clearPreview();setStatus('نسخهٔ عمومی برداشته شد.');
          setEvents(old=>old.map(event=>event.id===id?{...event,active:false}:event));
        })}>برداشتن نسخهٔ عمومی</button>
        {events.find(event=>event.id===id)?.active&&<a href={enginePublicationLink(id,origin==='adaptive-predictions'?'telegram-adaptive':'telegram')}>مشاهدهٔ نسخهٔ عمومی</a>}
      </div></>}
      <section><h2>گزارش تلگرام</h2><p>قالب گزارش را از اطلاعات رسمی مسابقه انتخاب کنید؛ ارسال فقط با تأیید شما.</p>
        <label>قالب<select value={template} disabled={busy} onChange={event=>{setTemplate(event.target.value as TelegramTemplate);clearPreview()}}>
        {telegramTemplates.map(key=><option value={key} key={key}>{names[key]}</option>)}</select></label>
        <button className="outline-button" type="button" disabled={busy} onClick={()=>void run(async()=>{
          clearPreview();setPreview(await api<Preview>(id));
        })}>دریافت پیش‌نمایش</button>
        {preview&&(preview.pages.length===0?<p>برای این قالب محتوای منتشرشده‌ای وجود ندارد.</p>:<>
          {preview.pages.length>1&&<label>بخش پیام<select value={part} disabled={busy} onChange={event=>{setPart(Number(event.target.value));setConfirm(false);setTargets([]);}}>
            {preview.pages.map((_,index)=><option key={index} value={index}>{(index+1).toLocaleString('fa-IR')}</option>)}</select></label>}
          <p>بخش {part+1} از {preview.pages.length}</p><pre dir="rtl">{preview.pages[part]}</pre>
          {preview.pages.length>1&&<details><summary>مشاهدهٔ تمام بخش‌های گزارش</summary>{preview.pages.map((page,index)=><pre key={index} dir="rtl">{page}</pre>)}</details>}
          <button type="button" className="outline-button" disabled={busy} onClick={()=>void run(async()=>{
            await navigator.clipboard.writeText(preview.pages[part]);setStatus('متن کپی شد.');
          })}>کپی این بخش</button>
          {preview.pages.length>1&&<button type="button" className="outline-button" disabled={busy} onClick={()=>void run(async()=>{await navigator.clipboard.writeText(preview.pages.join('\n\n'));setStatus('کل گزارش کپی شد.')})}>کپی کل گزارش</button>}
          {preview.deliveryEnabled?<>{preview.pages.length>1&&<label className="p06-report-all"><input type="checkbox" checked={allParts} disabled={busy} onChange={event=>{setAllParts(event.target.checked);setTargets([]);setConfirm(false)}}/>ارسال تمام بخش‌های مشاهده‌شدهٔ گزارش در یک عملیات</label>}<fieldset><legend>مقصد ارسال</legend>
            {(preview.destinations??[]).map(destination=><label key={destination}><input type="checkbox" checked={targets.includes(destination)} disabled={busy||!pendingParts(destination).length}
              onChange={()=>{setTargets(old=>old.includes(destination)?old.filter(item=>item!==destination):[...old,destination]);setConfirm(false)}}/>{destinationLabels[destination]}{!pendingParts(destination).length?' · سابقهٔ ارسال دارد':''}</label>)}
          </fieldset><label><input type="checkbox" checked={confirm} disabled={busy||!targets.length} onChange={event=>setConfirm(event.target.checked)}/>{allParts?'تمام بخش‌های گزارش را بررسی و برای مقصدهای انتخاب‌شده تأیید می‌کنم':'این بخش از پیش‌نمایش را برای ارسال به مقصدهای انتخاب‌شده تأیید می‌کنم'}</label>
            <button type="button" className="gold-button" disabled={!confirm||busy||!targets.length} onClick={()=>void run(async()=>{
              const chosen=[...targets];setConfirm(false);setTargets([]);
              const receipts:string[]=[];
              // A single owner click can choose both, but serialize each independent destination reservation.
              let stopped=false;
              for(const destination of chosen){
                if(stopped)break;
                for(const index of pendingParts(destination)){
                  try {await api(id,{kind:'send',confirmed:true,key:preview.key,part:index,destination});receipts.push(destinationLabels[destination]+' · بخش '+(index+1)+' ارسال شد')}
                  catch {receipts.push(destinationLabels[destination]+' · بخش '+(index+1)+' تأیید نشد؛ ادامهٔ ارسال متوقف شد');stopped=true;break;}
                }
              }
              setStatus(receipts.join(' | '));setPreview(undefined);
              try {setPreview(await api<Preview>(id))}catch{setError('تاریخچه دریافت نشد؛ قبل از هر ارسال بررسی کنید.')}
            })}>{allParts?'ارسال کل گزارش':'ارسال این بخش'}</button></>:<p>ارسال از این محیط فعال نیست.</p>}
          {preview.history&&<details><summary>تاریخچهٔ ارسال‌ها</summary>{preview.history.length?<ul>{preview.history.map((item,index)=><li key={index}>{item.destination?destinationLabels[item.destination]:'مقصد نامشخص'} · {deliveryLabels[item.state]??'نیازمند بررسی'} · نسخهٔ {item.revision} · {names[item.template as TelegramTemplate]??item.template} · بخش {item.part+1} · {new Date(item.created_at).toLocaleString('fa-IR')}</li>)}</ul>:<p>هنوز سابقه‌ای ثبت نشده است.</p>}</details>}
        </>)}
      </section>
    </>)}
  </Wrapper>;
}

