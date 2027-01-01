import React,{useEffect,useRef,useState} from 'react';
import {supabase} from './supabase';
import {readWithDeadline} from './readPerformance';
import {formatIranDateTime} from './iranDate';
import {KingJalaliDate} from './KingJalaliDate';
type Policy={approved:boolean;payments_enabled:boolean;capture:number;defense:number;three:number;seven:number;fifteen:number;thirty:number};
type Award={award_key:string;display_name:string;plato_id:string;kind:string;points:number;earned_at?:string;paid_at?:string};
type Data={policy:Policy;pending:Award[];paid:Award[]};
type Rank={place:number;name:string;plato:string;seconds:number};
const keys=['capture','defense','three','seven','fifteen','thirty'] as const;
const labels:Record<string,string>={capture:'تصاحب تاج (شامل افتتاحیه)',defense:'هر دفاع موفق',three:'سه دفاع موفق در یک دوره، یک بار',seven:'۷ روز متوالی',fifteen:'۱۵ روز متوالی',thirty:'۳۰ روز متوالی'};
const fa=new Intl.NumberFormat('fa-IR');
async function call<T>(name:string,args:Record<string,unknown>={}){if(!supabase)throw new Error('unavailable');const q=supabase.rpc(name,args);const {data,error}=await(['rewards_king_rewards_state','rewards_king_period'].includes(name)?readWithDeadline(signal=>q.abortSignal(signal)):q);if(error)throw new Error(error.message);return data as T}
export function KingRewardOwner({revision,started,today}:{revision:number;started:boolean;today:string}){
 const [data,setData]=useState<Data|null>(null),[draft,setDraft]=useState<Policy|null>(null),[error,setError]=useState(''),[busy,setBusy]=useState(false),[notice,setNotice]=useState(''),[start,setStart]=useState(''),[end,setEnd]=useState(''),[rank,setRank]=useState<Rank[]|null>(null);const lock=useRef(false),epoch=useRef(0);
 async function reload(){const e=++epoch.current;const d=await call<Data>('rewards_king_rewards_state');if(e===epoch.current){setData(d);setDraft(d.policy)}}
 useEffect(()=>{void reload().catch(()=>setError('دریافت پاداش‌ها انجام نشد.'));return()=>{epoch.current++}},[revision]);
 async function act(name:string,args:Record<string,unknown>){if(lock.current)return;lock.current=true;setBusy(true);setError('');setNotice('');try{await call(name,args);await reload();setNotice('ثبت شد و اطلاعات دوباره دریافت شد.')}catch{setError('عملیات تأیید نشد؛ وضعیت و قوانین را بررسی کنید.')}finally{lock.current=false;setBusy(false)}}
 async function report(){if(lock.current)return;lock.current=true;setBusy(true);setError('');setRank(null);try{const d=await call<Rank[]>('rewards_king_period',{p_start:start,p_end:end});setRank(d)}catch{setError('بازه باید پایان‌یافته، حداکثر ۳۱ روز و دارای تاریخ پایان بعد از شروع باشد.')}finally{setBusy(false);lock.current=false}}
 function save(enable:boolean){if(!draft)return;if(!window.confirm(enable?'سیاست امتیاز تایید شود؟ پس از تایید، مبلغ‌ها ثابت و پرداخت هر مورد همچنان نیازمند تایید دستی است.':'تنظیمات ذخیره و پرداخت غیرفعال شود؟'))return;void act('rewards_king_reward_config',{p_capture:draft.capture,p_defense:draft.defense,p_three:draft.three,p_seven:draft.seven,p_fifteen:draft.fifteen,p_thirty:draft.thirty,p_payments:enable})}
 return <details><summary>پاداش‌ها و گزارش دوره‌ای</summary>{error&&<p role="alert" className="kc-error">{error}</p>}{notice&&<p role="status">{notice}</p>}
 {!data||!draft?<p>در حال دریافت سیاست پاداش… <button className="outline-button" type="button" onClick={()=>void reload().catch(()=>setError('دریافت ناموفق بود.'))}>تلاش مجدد</button></p>:<>
 <p>{data.policy.approved?'سیاست تأیید شده است؛ پرداخت '+(data.policy.payments_enabled?'با تأیید دستی مجاز':'متوقف است'):'پیشنهاد اولیه – هنوز تأیید نشده است.'}</p>
 <form className="kc-form" onSubmit={e=>{e.preventDefault();save(false)}}>{keys.map(k=><label key={k}>{labels[k]}<input type="number" min={0} max={1000} step={1} required disabled={data.policy.approved||busy} value={draft[k]} onChange={e=>setDraft({...draft,[k]:Number(e.target.value)})}/></label>)}<p>امتیاز هر مورد فقط با انتخاب و تأیید مالک واریز می‌شود. هیچ پرداخت خودکاری وجود ندارد.</p>
 <button className="outline-button" disabled={busy} type="submit">{data.policy.approved?'توقف پرداخت':'ذخیره پیش‌نویس بدون پرداخت'}</button>
 <button className="gold-button" type="button" disabled={busy||(!data.policy.approved&&started)||keys.some(k=>!Number.isInteger(draft[k])||draft[k]<0||draft[k]>1000)} onClick={()=>save(true)}>{data.policy.approved?'اجازه مجدد پرداخت دستی':'تأیید قطعی سیاست پیش از افتتاحیه'}</button></form>
 {started&&!data.policy.approved&&<p>سیاست امتیاز باید قبل از معرفی پادشاه نخست تأیید شود.</p>}
 <h3>استحقاق‌های پرداخت‌نشده ({fa.format(data.pending.length)})</h3>{data.pending.map(a=><div key={a.award_key} className="kc-row"><strong>{a.display_name} <bdi dir="ltr">@{a.plato_id}</bdi></strong><span>{labels[a.kind]} · {fa.format(a.points)} امتیاز</span><button type="button" className="gold-button" disabled={busy||!data.policy.payments_enabled} onClick={()=>{if(window.confirm('واریز '+fa.format(a.points)+' امتیاز به '+a.display_name+'؟'))void act('rewards_king_reward_pay',{p_key:a.award_key,p_expected_points:a.points})}}>تأیید و واریز</button></div>)}{!data.pending.length&&<p>استحقاق پرداخت‌نشده‌ای نیست.</p>}
 <details><summary>سوابق پرداخت</summary>{data.paid.map(a=><div className="kc-row" key={a.award_key}>{a.display_name} · {labels[a.kind]} · {fa.format(a.points)} امتیاز · {a.paid_at&&formatIranDateTime(a.paid_at)}</div>)}{!data.paid.length&&<p>پرداختی وجود ندارد.</p>}</details></>}
 <h3>رتبه‌بندی بازه بسته‌شده</h3><p>زمان تجمعی واقعی تاج، بر اساس نیمه‌شب ایران. تاریخ پایان در محاسبه منظور نمی‌شود؛ تساوی رتبه مشترک دارد.</p>
 <form className="kc-form" onSubmit={e=>{e.preventDefault();void report()}}><KingJalaliDate label="شروع بازه (شمسی)" reference={today} max={today} value={start} onChange={v=>{setStart(v);setRank(null)}}/><KingJalaliDate label="پایان بازه (شمسی)" reference={today} max={today} value={end} onChange={v=>{setEnd(v);setRank(null)}}/><button className="outline-button" disabled={busy||!start||!end||start>=end}>دریافت گزارش</button></form>{rank&&<>{rank.map((r,i)=><div className="kc-row" key={i}><strong>{fa.format(r.place)}. {r.name} <bdi dir="ltr">@{r.plato}</bdi></strong><span>{fa.format(Math.floor(r.seconds/86400))} روز، {fa.format(Math.floor(r.seconds/3600)%24)} ساعت، {fa.format(Math.floor(r.seconds/60)%60)} دقیقه</span></div>)}{!rank.length&&<p>سابقه‌ای در این بازه نیست.</p>}</>}
 </details>
}
