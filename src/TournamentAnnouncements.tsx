import { fetchTournamentApi } from './tournamentApi';
import {useEffect,useState} from 'react';
import {supabase} from './supabase';
import {publicationPage,telegramTemplates,type PublicationSections,type TelegramTemplate} from './publishedTournament';
import './tournamentPublication.css';

const names:Record<TelegramTemplate,string>={overview:'اطلاعیهٔ مسابقه',schedule:'برنامه',results:'نتایج رسمی',knockout:'مرحلهٔ حذفی'};
const options:Record<keyof PublicationSections,string>={
  roster:'فهرست شرکت‌کنندگان',memberNames:'نام و نقش اعضای تیم و جزئیات نتیجهٔ ترکیبی',
  groups:'گروه‌ها و برنامه',groupResults:'نتایج، جدول و صعود گروهی',
  knockout:'براکت و برنامهٔ حذفی',knockoutResults:'نتایج حذفی، فینال و رده‌بندی',
};
type Event={id:string;title:string;active:boolean};
type Preview={pages:string[];key:string;revision:number;deliveryEnabled:boolean};

export default function TournamentAnnouncements(){
  const [events,setEvents]=useState<Event[]>([]),[id,setId]=useState('');
  const [template,setTemplate]=useState<TelegramTemplate>('overview'),[preview,setPreview]=useState<Preview>();
  const [sections,setSections]=useState<PublicationSections>({roster:false,memberNames:false,groups:false,groupResults:false,knockout:false,knockoutResults:false});
  const [status,setStatus]=useState(''),[error,setError]=useState(''),[busy,setBusy]=useState(false);
  const [confirm,setConfirm]=useState(false),[part,setPart]=useState(0);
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
    void api<{events:Event[]}>('').then(result=>{if(active){setEvents(result.events);setId(result.events[0]?.id||'');setReady(true)}})
      .catch(e=>{if(active)setError(e.message)});
    return()=>{active=false};
  },[]);
  async function run(work:()=>Promise<void>){
    setBusy(true);setError('');setStatus('');
    try{await work()}catch(e){setError((e as Error).message)}finally{setBusy(false)}
  }
  function clearPreview(){setPreview(undefined);setConfirm(false);setPart(0)}
  return <main className="p06-page" dir="rtl"><a className="outline-button" href="/account/?page=admin&amp;section=telegram">بازگشت به مرکز تلگرام</a><h1>مرکز اطلاع‌رسانی مسابقات</h1>
    {error&&<p role="alert">{error}</p>}{status&&<p role="status">{status}</p>}
    {id&&import.meta.env.VITE_P07_PREDICTIONS==="true"&&<a href={"/universal-prediction-admin?id="+encodeURIComponent(id)}>مدیریت پیش‌بینی و سوابق</a>}
    {ready&&(!events.length?<p>مسابقه‌ای برای انتشار وجود ندارد.</p>:<>
      <label>مسابقه<select aria-label="انتخاب مسابقه" value={id} disabled={busy} onChange={event=>{setId(event.target.value);clearPreview();}}>
        {events.map(event=><option key={event.id} value={event.id}>{event.title}</option>)}</select></label>
      <fieldset><legend>بخش‌های نسخهٔ عمومی</legend><p>برای انتشار نتیجهٔ حذفیِ مسابقهٔ گروهی، نتایج و صعود گروهی را هم انتخاب کنید.</p>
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
        {events.find(event=>event.id===id)?.active&&<a href={publicationPage(id)}>مشاهدهٔ نسخهٔ عمومی</a>}
      </div>
      <section><h2>پیش‌نمایش تلگرام</h2><label>قالب<select value={template} disabled={busy} onChange={event=>{setTemplate(event.target.value as TelegramTemplate);clearPreview()}}>
        {telegramTemplates.map(key=><option value={key} key={key}>{names[key]}</option>)}</select></label>
        <button className="outline-button" type="button" disabled={busy} onClick={()=>void run(async()=>{
          clearPreview();setPreview(await api<Preview>(id));
        })}>دریافت پیش‌نمایش</button>
        {preview&&(preview.pages.length===0?<p>برای این قالب محتوای منتشرشده‌ای وجود ندارد.</p>:<>
          {preview.pages.length>1&&<label>بخش پیام<select value={part} disabled={busy} onChange={event=>{setPart(Number(event.target.value));setConfirm(false);}}>
            {preview.pages.map((_,index)=><option key={index} value={index}>{(index+1).toLocaleString('fa-IR')}</option>)}</select></label>}
          <pre dir="rtl">{preview.pages[part]}</pre>
          <button type="button" className="outline-button" disabled={busy} onClick={()=>void run(async()=>{
            await navigator.clipboard.writeText(preview.pages[part]);setStatus('متن کپی شد.');
          })}>کپی متن</button>
          {preview.deliveryEnabled?<><label><input type="checkbox" checked={confirm} disabled={busy} onChange={event=>setConfirm(event.target.checked)}/>این بخش از پیش‌نمایش را برای ارسال تأیید می‌کنم</label>
            <button type="button" className="gold-button" disabled={!confirm||busy} onClick={()=>void run(async()=>{
              setConfirm(false);await api(id,{kind:'send',confirmed:true,key:preview.key,part});setStatus('ارسال ثبت شد.');
            })}>ارسال این بخش</button></>:<p>ارسال از این محیط فعال نیست.</p>}
        </>)}
      </section>
    </>)}
  </main>;
}
