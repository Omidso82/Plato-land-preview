import React from 'react';
import {ArrowRight,Gift,RefreshCw,ShieldCheck,Wallet} from 'lucide-react';
import {formatIranDateTime} from './iranDate';
import './rewardsPlayer.css';

type Row=Record<string,unknown>;
type Props={
  playerStatus:Row|null; wallet:Row|null; catalog:Row[]; requests:Row[]; history:Row[];
  status:string; error:string; notice:string; busy:boolean;
  onRefresh:()=>void; onReward:(id:string)=>void;
};
const states:Record<string,string>={active:'فعال',paused:'متوقف',test:'آزمایشی',pending:'در انتظار بررسی',verified:'تأییدشده',unverified:'تأییدنشده',disabled:'غیرفعال',suspended:'معلق',not_enrolled:'عضو نیست',approved:'تأییدشده',rejected:'ردشده',delivered:'تحویل‌شده',cancelled:'لغوشده'};
const state=(v:unknown)=>states[String(v)]||'نامشخص';
const fa=new Intl.NumberFormat('fa-IR');
const amount=(v:unknown)=>{if(typeof v==='number'&&Number.isFinite(v))return fa.format(v);if(typeof v==='string'&&/^-?\d+$/.test(v))return fa.format(BigInt(v));return '—';};
const pointValue=(v:unknown):bigint|null=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0?BigInt(v):typeof v==='string'&&/^\d+$/.test(v)?BigInt(v):null;
const prose=(v:unknown)=>typeof v==='string'?v.replace(/\d/g,d=>'۰۱۲۳۴۵۶۷۸۹'[Number(d)]).trim():'';
const label=(v:unknown)=>typeof v==='string'&&v.trim()?v:'—';
const date=(v:unknown)=>typeof v==='string'&&Number.isFinite(Date.parse(v))?formatIranDateTime(v):'—';
const safeError=(v:string)=>/[\u0600-\u06ff]/.test(v)&&!/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i.test(v)?v:'دریافت یا ثبت اطلاعات انجام نشد. دوباره تلاش کنید.';
const historyReasons:Record<string,string>={daily_activity:'فعالیت روزانه',reward_reservation:'رزرو امتیاز برای جایزه',reward_release:'بازگشت امتیاز رزروشده',reward_delivery:'دریافت جایزه',profile_photo:'تکمیل پروفایل',tournament_registration:'ثبت‌نام قطعی مسابقه',tournament_no_show:'عدم حضور در بازی',tournament_withdrawal:'انصراف غیرمجاز',challenge_award:'برنده چالش',manual_credit:'اعطای امتیاز توسط مالک',manual_debit:'کسر امتیاز توسط مالک',correction:'اصلاح امتیاز'};
const historySources:Record<string,string>={scanner:'اسکنر',telegram:'تلگرام',owner:'مالک',tournament:'مسابقات',profile:'پروفایل'};
const walletFields=[['available','قابل‌استفاده'],['lifetime_earned','کل امتیاز خالص'],['reserved','رزروشده'],['spent','مصرف‌شده']] as const;

export default function RewardsPlayerPanel({playerStatus,wallet,catalog,requests,history,status,error,notice,busy,onRefresh,onReward}:Props){
  const active=playerStatus?.mode==='active';
  const verified=playerStatus?.identity_status==='verified';
  const member=playerStatus?.membership_status==='active';
  const available=pointValue(wallet?.available);
  return <section className="rp-page" dir="rtl" aria-labelledby="rewards-player-title">
    <div className="rp-toolbar"><a className="rp-back" href="/account/"><ArrowRight size={17} aria-hidden="true"/> بازگشت به حساب کاربری</a><button type="button" className="rp-refresh" disabled={busy||!!status} onClick={onRefresh} aria-label="به‌روزرسانی باشگاه"><RefreshCw size={17} aria-hidden="true"/><span>به‌روزرسانی</span></button></div>
    <div className="rp-hero">
      <div className="rp-hero-title"><div className="rp-emblem"><Gift size={27} aria-hidden="true"/></div><div><h1 id="rewards-player-title">باشگاه بازیکنان</h1><p>امتیازهای شما و جوایز پلاتولند</p></div></div>
      {playerStatus&&<div className="rp-status-line"><span className={'rp-chip'+(active?' rp-chip-positive':'')}>باشگاه: {state(playerStatus.mode)}</span><span className={'rp-chip'+(playerStatus.membership_status==='active'?' rp-chip-positive':'')}>عضویت: {state(playerStatus.membership_status)}</span><span className={'rp-chip'+(verified?' rp-chip-positive':' rp-chip-attention')}>شناسه پروفایل: {verified?'متصل':'اتصال‌ندارد'}</span></div>}
    </div>
    {status&&<p role="status" className="rp-feedback">{status}</p>}{error&&<p role="alert" className="rp-feedback rp-error">{safeError(error)}</p>}{notice&&<p role="status" className="rp-feedback rp-notice">{notice}</p>}
    {playerStatus&&<>
      <section className="rp-section" aria-labelledby="rp-wallet-title">
        <h2 id="rp-wallet-title"><Wallet size={20} aria-hidden="true"/> کیف امتیاز</h2>
        {wallet?<div className="rp-wallet">{walletFields.map(([key,title])=><article className={'rp-metric'+(key==='available'?' rp-metric-main':'')} key={key}><span>{title}</span><strong aria-label={title+': '+amount(wallet[key])}>{amount(wallet[key])}</strong></article>)}</div>:<p className="rp-empty">اطلاعات کیف امتیاز در دسترس نیست.</p>}
      </section>
      <section className="rp-section rp-identity" aria-labelledby="rp-identity-title">
        <h2 id="rp-identity-title"><ShieldCheck size={20} aria-hidden="true"/> Plato ID پروفایل</h2>
        {verified?<p className="rp-verified"><span>شناسه متصل به حساب کاربری</span><strong dir="ltr">{label(playerStatus.verified_plato_id)}</strong></p>:<p className="rp-hint">شناسه حساب کاربری هنوز به باشگاه متصل نیست. <a href="/account/">پروفایل خود را بررسی کنید</a> و باشگاه را به‌روزرسانی کنید.</p>}
      </section>
      <section className="rp-section" aria-labelledby="rp-catalog-title">
        <h2 id="rp-catalog-title"><Gift size={20} aria-hidden="true"/> جوایز</h2>
        {(!active||!verified)&&<p className="rp-hint">{!active?'باشگاه در حال حاضر فعال نیست؛ درخواست جدید ثبت نمی‌شود.':'برای درخواست جایزه ابتدا شناسه پروفایل باید به باشگاه متصل باشد.'}</p>}
        {catalog.length?<div className="rp-catalog">{catalog.map((r,i)=>{
          const id=typeof r.reward_id==='string'?r.reward_id:'';
          const name=prose(r.name)||'جایزه';
          const description=prose(r.description);
          const stock=pointValue(r.stock_remaining);
          const required=pointValue(r.points_required);
          const out=stock===0n;
          const known=stock!==null&&available!==null&&required!==null;
          const insufficient=available!==null&&required!==null&&available<required;
          const canRequest=!busy&&!status&&active&&member&&verified&&known&&!out&&!insufficient&&!!id;
          return <article className="rp-reward" key={id||i}>
            <div className="rp-reward-title"><div className="rp-reward-icon"><Gift size={22} aria-hidden="true"/></div><h3>{name}</h3></div>
            {description&&description!==name&&<p className="rp-description">{description}</p>}
            <dl className="rp-reward-details"><div><dt>امتیاز لازم</dt><dd className="rp-cost">{amount(r.points_required)}</dd></div><div><dt>موجودی</dt><dd>{amount(r.stock_remaining)}</dd></div></dl>
            <button type="button" className="rp-primary" disabled={!canRequest} onClick={()=>{if(canRequest)onReward(id);}}>{out?'ناموجود':insufficient?'امتیاز ناکافی':!known?'اطلاعات در دسترس نیست':'درخواست جایزه'}</button>
          </article>;
        })}</div>:<p className="rp-empty">در حال حاضر جایزه‌ای برای نمایش وجود ندارد.</p>}
      </section>
      <section className="rp-section" aria-labelledby="rp-requests-title">
        <h2 id="rp-requests-title">درخواست‌های من</h2>
        {requests.length?<div className="rp-records">{requests.map((r,i)=><article className="rp-record" key={typeof r.request_id==='string'?r.request_id:i}><div className="rp-record-head"><h3>{prose(r.reward_name)||'جایزه'}</h3><span className="rp-chip">{state(r.status)}</span></div><dl className="rp-record-details"><div><dt>امتیاز</dt><dd>{amount(r.points)}</dd></div><div><dt>زمان درخواست</dt><dd>{date(r.created_at)}</dd></div>{r.delivered_at!=null&&<div><dt>زمان تحویل</dt><dd>{date(r.delivered_at)}</dd></div>}</dl></article>)}</div>:<p className="rp-empty">هنوز درخواست جایزه‌ای ثبت نکرده‌اید.</p>}
      </section>
      <section className="rp-section" aria-labelledby="rp-history-title">
        <h2 id="rp-history-title">تاریخچه امتیاز</h2>
        {history.length?<div className="rp-records">{history.map((r,i)=><article className="rp-record" key={typeof r.transaction_id==='string'?r.transaction_id:i}><div className="rp-record-head"><h3>{historyReasons[String(r.reason_key)]||'تراکنش امتیاز'}</h3>{historySources[String(r.source_key)]&&<span className="rp-chip">{historySources[String(r.source_key)]}</span>}</div><p>زمان ثبت: {date(r.created_at)}</p>{typeof r.event_date==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(r.event_date)&&<p>تاریخ رویداد: {new Intl.DateTimeFormat('fa-IR-u-ca-persian',{timeZone:'Asia/Tehran',dateStyle:'medium'}).format(new Date(r.event_date+'T12:00:00Z'))}</p>}{prose(r.event_title)&&<p className="rp-description">{prose(r.event_title)}</p>}{prose(r.event_note)&&<p className="rp-description">{prose(r.event_note)}</p>}<dl className="rp-record-details">{([['earned','کسب‌شده'],['available_change','تغییر قابل‌استفاده'],['reserved_change','تغییر رزروشده'],['spent_change','تغییر مصرف‌شده']] as const).map(([k,t])=><div key={k}><dt>{t}</dt><dd>{amount(r[k])}</dd></div>)}</dl></article>)}</div>:<p className="rp-empty">هنوز تراکنش امتیازی ثبت نشده است.</p>}
      </section>
    </>}
  </section>;
}
