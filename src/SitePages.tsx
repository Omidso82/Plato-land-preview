import React, { useCallback, useEffect, useState } from 'react';
import { supabase } from './supabase';
import { formatIranDateTime } from './iranDate';
import { BookOpen, Crown, FileText, Medal, Pencil, Plus, Save, ShieldCheck, Trash2, Trophy, Users } from 'lucide-react';
import {invalidatePublicRead,peekPublicRead,requestPublicRead,trackDataRead} from './publicReadCache';

type PageSection = { heading: string; body: string };
type PageContent = { intro: string; sections: PageSection[] };
type PageSlug = 'about' | 'guide';

const defaults: Record<PageSlug, { title: string; content: PageContent }> = {
  about: {
    title: 'PLATO LAND؛ بازی، رقابت، قهرمانی',
    content: {
      intro: 'فضایی برای برگزاری مسابقات منظم بازی‌های Plato، با قوانین روشن و رقابتی دوستانه.',
      sections: [
        { heading: 'هدف ما', body: 'ایجاد بستری منظم برای رقابت در بازی‌های مختلف Plato؛ جایی که بازیکنان بتوانند در مسابقاتی برنامه‌ریزی‌شده شرکت کنند و تجربه‌ای جذاب و منصفانه داشته باشند.' },
        { heading: 'مأموریت و ارزش‌ها', body: 'نظم، عدالت، شفافیت و مسئولیت‌پذیری پایهٔ فعالیت PLATO LAND هستند. قوانین مسابقات پیش از رقابت اعلام می‌شوند و نتایج پس از ثبت و تأیید، در دسترس قرار می‌گیرند.' },
        { heading: 'مدیریت و برگزاری', body: 'مسابقات توسط مالک سایت و مدیران اختصاصی هر رقابت اداره می‌شوند. فرایند ثبت‌نام، بررسی درخواست‌ها و ثبت نتایج مطابق قوانین همان مسابقه انجام می‌شود.' },
        { heading: 'قهرمانی', body: 'پس از پایان مسابقه و تأیید نتایج، قهرمان آن رقابت معرفی می‌شود و سوابق مسابقات برای مراجعهٔ بازیکنان حفظ خواهد شد.' }
      ]
    }
  },
  guide: {
    title: 'راهنمای استفاده از PLATO LAND',
    content: {
      intro: 'موضوع موردنیاز را باز کن. وضعیت و امکانات هر مسابقه بر اساس اطلاعات منتشرشدهٔ همان رقابت نمایش داده می‌شود.',
      sections: [
        { heading: 'ساخت حساب و ورود', body: '۱) از «ورود / ثبت‌نام» گزینهٔ ساخت حساب را انتخاب کن.\n۲) ایمیل، رمز عبور، نام نمایشی و Plato ID را وارد کن.\n۳) ایمیل را در صورت درخواست تأیید کن و سپس وارد شو. اگر رمز را فراموش کردی، از پیوند بازیابی در صفحهٔ ورود استفاده کن.' },
        { heading: 'پروفایل و شناسهٔ Plato', body: '۱) پس از ورود، از «حساب من» پروفایل را باز کن.\n۲) Plato ID فعلی را بررسی کن؛ نام نمایشی و شناسهٔ حساب برای پیگیری مسابقات به کار می‌روند.\n۳) اگر بارگذاری عکس در دسترس است، فایل مجاز را از تنظیمات پروفایل انتخاب کن. عکس و مدارک ثبت‌نام خصوصی می‌مانند، مگر خود سایت برای یک کاربرد مشخص نسخهٔ عمومی را نمایش دهد.' },
        { heading: 'ثبت‌نام و شرکت در مسابقه', body: '۱) در صفحهٔ مسابقات، بازی و وضعیت مسابقه را انتخاب کن.\n۲) پیش از شروع ثبت‌نام، جزئیات و زمان‌بندی را بخوان؛ دکمهٔ ثبت‌نام فقط هنگام بازبودن واقعی آن فعال می‌شود.\n۳) فرم را با Plato ID درست تکمیل کن، قوانین همان مسابقه را بپذیر و فقط مدارکی را بفرست که برگزارکننده الزام کرده است.\n۴) وضعیت درخواست را از حساب بازیکن پیگیری کن؛ تأیید نهایی را مدیر مسابقه انجام می‌دهد.' },
        { heading: 'برنامهٔ بازی‌ها و مرحلهٔ حذفی', body: 'برنامهٔ گروهی، زمان بازی‌ها و مسیر حذفی پس از انتشار رسمی در صفحهٔ همان مسابقه دیده می‌شوند. جایگاه‌های صعود یا حریف بعدی تا زمانی که نتایج و صعودکنندگان تأیید نشده‌اند، قطعی نیستند. تاریخ اعلام‌نشده را از مدیر مسابقه پیگیری کن.' },
        { heading: 'نتایج، جدول و افتخارات', body: 'نتایج ثبت‌شده، جدول گروه و رتبه‌بندی را در صفحهٔ عمومی مسابقه ببین. ترتیب رتبه‌بندی و امتیازها تابع قانون اعلام‌شدهٔ همان سری است. نتایج نهایی پس از تأیید و انتشار در سوابق بازیکن نمایش داده می‌شوند.' },
        { heading: 'پیش‌بینی مسابقات', body: 'اگر بخش پیش‌بینی برای یک مسابقه منتشر و باز باشد، از پیوند همان کمپین وارد شو و مهلت و قوانین را پیش از ثبت پاسخ بخوان. پاسخ‌ها فقط در بازهٔ مجاز پذیرفته می‌شوند؛ کمپین بسته یا منتشرنشده در دسترس شرکت‌کنندگان نیست.' },
        { heading: 'باشگاه بازیکنان و جوایز', body: 'اگر باشگاه بازیکنان برای حساب و دورهٔ موردنظر فعال باشد، وضعیت عضویت، امتیاز و درخواست جایزه را در بخش باشگاه ببین. موجودی، قوانین، بودجه و وضعیت درخواست از اطلاعات واقعی سامانه می‌آیند؛ جایزه فقط پس از تأیید و در محدودهٔ قواعد اعلام‌شده قابل دریافت است.' },
        { heading: 'اخبار و اعلان‌ها', body: 'اخبار و اطلاعیه‌های منتشرشده را از منوی سایت دنبال کن. اعلان‌های حساب به نشست واردشده وابسته‌اند. اگر خبر یا اعلان تازه نمی‌شود، صفحه را دوباره بارگذاری کن و وضعیت اتصال حسابت را بررسی کن.' },
        { heading: 'پرسش‌های متداول', body: 'اگر ثبت‌نام نمایش داده نمی‌شود، زمان شروع و پایان و وضعیت مسابقه را در جزئیات بررسی کن. اگر وضعیت درخواست نامشخص است، از حساب بازیکن دوباره بررسی کن. برای مغایرت در اطلاعات یا نتیجه، نام مسابقه و موضوع را به مدیر همان رقابت بفرست.' },
        { heading: 'آموزش تصویری و ویدیویی', body: 'راهنمای تصویری یا ویدیویی فقط وقتی در بخش مربوطه منتشر شده باشد قابل مشاهده است. مراحل آموزش را به ترتیب دنبال کن و اطلاعات ورود یا مدارک خصوصی خود را در پیام یا تصویر عمومی قرار نده.' }
      ]
    }
  }
};

const sectionIcons = [Crown, Trophy, Users, Medal, BookOpen, ShieldCheck];

export default function SitePages({ slug, owner = false }: { slug: PageSlug; owner?: boolean }) {
  const fallback = defaults[slug];
  const publicKey='public:site-page:'+slug;
  const initialPublic=owner?undefined:peekPublicRead<any>(publicKey);
  const [title, setTitle] = useState(initialPublic?.value?.published_title||fallback.title);
  const [intro, setIntro] = useState(initialPublic?.value?.published_content?.intro||fallback.content.intro);
  const [sections, setSections] = useState<PageSection[]>(initialPublic?.value?.published_content?.sections||fallback.content.sections);
  const [status, setStatus] = useState<'draft' | 'published'>('published');
  const [updatedAt, setUpdatedAt] = useState('');
  const [loading, setLoading] = useState(()=>owner||!initialPublic);
  const [busy, setBusy] = useState(false);
  const [editing, setEditing] = useState(false);
  const [error, setError] = useState('');
  const [versions, setVersions] = useState<any[]>([]);

  const load = useCallback(async (force=false) => {
    if (!supabase) { setLoading(false); setError('اتصال به پایگاه داده برقرار نیست.'); return; }
    const cached=!owner?peekPublicRead<any>(publicKey):undefined;
    if(cached){setLoading(false)}else setLoading(true);
    setError('');
    try {
      const read=async()=>{
        const result=owner
          ? await supabase!.from('site_pages').select('slug,title,content,status,updated_at,published_title,published_content,published_at').eq('slug',slug).maybeSingle()
          : await supabase!.from('site_pages').select('slug,published_title,published_content,published_at').eq('slug',slug).maybeSingle();
        if(result.error)throw result.error;
        let versionRows:any[]=[];
        if(owner){const versionsResult=await supabase!.from('site_page_versions').select('id,version_number,title,content,status,published_title,published_content,published_at,created_at').eq('slug',slug).order('version_number',{ascending:false}).limit(20);if(versionsResult.error)throw versionsResult.error;versionRows=versionsResult.data||[]}
        return {data:result.data,versionRows};
      };
      const result=owner?await trackDataRead(read):await requestPublicRead(publicKey,60_000,read,force);
      const {data,versionRows}=result as {data:any;versionRows:any[]};
      setVersions(owner?versionRows:[]);
      if (data) {
        const workingContent = owner ? data.content as Partial<PageContent> : data.published_content as Partial<PageContent>;
        setTitle((owner ? data.title : data.published_title) || fallback.title);
        setIntro(typeof workingContent?.intro === 'string' ? workingContent.intro : fallback.content.intro);
        const savedSections=Array.isArray(workingContent?.sections) ? workingContent.sections.filter((item: any) => item && typeof item.heading === 'string' && typeof item.body === 'string') as PageSection[] : [];
        if(slug==='guide'&&!owner){
          const savedByHeading=new Map(savedSections.map(item=>[item.heading.trim().toLocaleLowerCase(),item]));
          setSections(fallback.content.sections.map(item=>savedByHeading.get(item.heading.trim().toLocaleLowerCase())||item));
        }else setSections(savedSections.length?savedSections:fallback.content.sections);
        setStatus(owner && data.status === 'draft' ? 'draft' : 'published');
        setUpdatedAt(owner ? (data.updated_at || data.published_at || '') : (data.published_at || ''));
      } else {
        setTitle(fallback.title);
        setIntro(fallback.content.intro);
        setSections(fallback.content.sections);
        setStatus('published');
        setUpdatedAt('');
      }
    } catch (e: any) {
      setError(e?.message || 'بارگذاری محتوای صفحه ناموفق بود.');
    } finally {
      setLoading(false);
    }
  }, [slug, fallback, owner, publicKey]);

  useEffect(() => { void load();const onFocus=()=>void load();window.addEventListener('focus',onFocus);return()=>window.removeEventListener('focus',onFocus); }, [load]);

  async function save(event: React.FormEvent) {
    event.preventDefault();
    if (!owner || !supabase) return;
    if (!title.trim() || !intro.trim() || sections.some(section => !section.heading.trim() || !section.body.trim())) {
      setError('عنوان، مقدمه و عنوان و متن تمام بخش‌ها الزامی است.');
      return;
    }
    setBusy(true); setError('');
    try {
      const { data: { user }, error: authError } = await supabase.auth.getUser();
      if (authError) throw authError;
      if (!user) throw new Error('نشست مالک معتبر نیست.');
      const nextContent = { intro: intro.trim(), sections: sections.map(section => ({ heading: section.heading.trim(), body: section.body.trim() })) };
      const { data: existing, error: existingError } = await supabase.from('site_pages').select('published_title,published_content,published_at').eq('slug', slug).maybeSingle();
      if (existingError) throw existingError;
      const publishedAt = status === 'published' ? (existing?.published_at || new Date().toISOString()) : (existing?.published_at || null);
      const { error: saveError } = await supabase.from('site_pages').upsert({
        slug, title: title.trim(), content: nextContent,
        status, published_title: status === 'published' ? title.trim() : (existing?.published_title || null),
        published_content: status === 'published' ? nextContent : (existing?.published_content || null),
        published_at: publishedAt, updated_by: user.id, updated_at: new Date().toISOString()
      }, { onConflict: 'slug' });
      if (saveError) throw saveError;
      setEditing(false);
      invalidatePublicRead(publicKey);await load(true);
    } catch (e: any) {
      setError(e?.message || 'ذخیره محتوای صفحه ناموفق بود.');
    } finally {
      setBusy(false);
    }
  }

  function cancelEdit() { setEditing(false); void load(true); }
  async function restoreVersion(version: any) {
    if (!owner || !supabase || !window.confirm('نسخهٔ '+version.version_number+' جایگزین محتوای فعلی شود؟ نسخهٔ فعلی نیز در تاریخچه حفظ می‌شود.')) return;
    setBusy(true); setError('');
    try {
      const { data: { user }, error: authError } = await supabase.auth.getUser();
      if (authError) throw authError;
      if (!user) throw new Error('نشست مالک معتبر نیست.');
      const { error: restoreError } = await supabase.from('site_pages').upsert({
        slug, title: version.title, content: version.content, status: version.status,
        published_title: version.published_title, published_content: version.published_content,
        published_at: version.published_at, updated_by: user.id, updated_at: new Date().toISOString()
      }, { onConflict: 'slug' });
      if (restoreError) throw restoreError;
      setEditing(false);
      invalidatePublicRead(publicKey);await load(true);
    } catch (e: any) { setError(e?.message || 'بازیابی نسخه ناموفق بود.'); }
    finally { setBusy(false); }
  }
  async function deleteSavedPage() {
    if (!owner || !supabase || !window.confirm('محتوای ذخیره‌شدهٔ این صفحه حذف و نسخهٔ پیش‌فرض جایگزین شود؟')) return;
    setBusy(true); setError('');
    try {
      const { error: deleteError } = await supabase.from('site_pages').delete().eq('slug', slug);
      if (deleteError) throw deleteError;
      setEditing(false);
      invalidatePublicRead(publicKey);await load(true);
    } catch (e: any) {
      setError(e?.message || 'حذف محتوای ذخیره‌شده ناموفق بود.');
    } finally {
      setBusy(false);
    }
  }

  const pageTitle = slug === 'about' ? 'دربارهٔ PLATO LAND' : 'راهنمای PLATO LAND';
  if (loading) return <div className="page inner-page" aria-busy="true" style={{minHeight:320}}/>;
  if (!owner && status === 'draft') return <div className="page inner-page"><p className="panel empty-state">این صفحه در حال به‌روزرسانی است.</p></div>;

  return <div className="page inner-page site-page-editor">
    <div className="site-page-heading"><div><span className="section-kicker">{pageTitle}</span><h1>{title}</h1><p>{intro}</p>{updatedAt && <small>آخرین ویرایش: {formatIranDateTime(updatedAt)}</small>}</div>{owner && <button type="button" className="outline-button" onClick={() => setEditing(value => !value)}><Pencil size={15}/>{editing ? 'بستن ویرایش' : 'ویرایش محتوا'}</button>}</div>
    {error && <p className="auth-inline-error" role="alert">{error} <button type="button" className="outline-button" onClick={()=>void load(true)} disabled={loading}>تلاش دوباره</button></p>}
    {owner && editing && <section className="panel site-page-admin"><div className="admin-toolbar"><div><span className="section-kicker">ویرایش صفحه</span><h2>{slug === 'about' ? 'محتوای درباره ما' : 'مراحل راهنما'}</h2><p>تغییرات در دیتابیس اصلی ذخیره می‌شوند؛ پیش‌نویس فقط برای مالک قابل مشاهده است.</p></div><FileText size={22}/></div><form className="form-panel" onSubmit={save}>
      <label>عنوان صفحه<input maxLength={160} required value={title} onChange={e => setTitle(e.target.value)}/></label>
      <label>مقدمه<textarea rows={3} required value={intro} onChange={e => setIntro(e.target.value)}/></label>
      {sections.map((section, index) => <section className="site-page-section-editor" key={index}><div className="section-heading"><strong>بخش {index + 1}</strong><button type="button" className="reject-button" onClick={() => setSections(old => old.filter((_, i) => i !== index))} disabled={sections.length <= 1}><Trash2 size={14}/> حذف بخش</button></div><label>عنوان بخش<input required value={section.heading} onChange={e => setSections(old => old.map((item, i) => i === index ? { ...item, heading: e.target.value } : item))}/></label><label>متن بخش<textarea required rows={3} value={section.body} onChange={e => setSections(old => old.map((item, i) => i === index ? { ...item, body: e.target.value } : item))}/></label></section>)}
      <button type="button" className="outline-button full-button" onClick={() => setSections(old => [...old, { heading: '', body: '' }])}><Plus size={15}/> افزودن بخش</button>
      <label>وضعیت صفحه<select value={status} onChange={e => setStatus(e.target.value as 'draft' | 'published')}><option value="published">منتشرشده</option><option value="draft">پیش‌نویس خصوصی</option></select></label>
      <button type="submit" className="gold-button full-button" disabled={busy}>{busy ? 'در حال ذخیره…' : <><Save size={16}/> ذخیره صفحه</>}</button>
      <button type="button" className="outline-button full-button" onClick={cancelEdit} disabled={busy}>لغو تغییرات</button><button type="button" className="reject-button full-button" onClick={() => void deleteSavedPage()} disabled={busy}><Trash2 size={15}/> حذف محتوای ذخیره‌شده و بازگشت به پیش‌فرض</button>
    </form></section>}
{owner && versions.length > 0 && <section className="panel site-page-versions"><div className="section-heading"><div><span className="section-kicker">تاریخچه نسخه‌ها</span><h2>نسخه‌های قبلی صفحه</h2></div></div><div className="site-page-version-list">{versions.map(version=><article className="site-page-version" key={version.id}><div><strong>نسخه {version.version_number.toLocaleString('fa-IR')}</strong><small>{formatIranDateTime(version.created_at)} · {version.status === 'draft' ? 'پیش‌نویس' : 'منتشرشده'}</small></div><button type="button" className="outline-button" onClick={()=>void restoreVersion(version)} disabled={busy}>بازیابی این نسخه</button></article>)}</div></section>}
    {slug === 'guide' ? <div className="guide-steps">{sections.filter(section=>section.heading.trim()&&section.body.trim()).map((section, index) => <details className="panel guide-step" key={section.heading}><summary><span>{(index + 1).toLocaleString('fa-IR')}</span><strong>{section.heading}</strong></summary><p>{section.body}</p></details>)}</div> : <div className="public-info-grid">{sections.map((section, index) => { const Icon = sectionIcons[index % sectionIcons.length]; return <section className="panel public-info-card" key={index}><Icon/><h2>{section.heading}</h2><p>{section.body}</p></section>; })}</div>}
  </div>;
}
