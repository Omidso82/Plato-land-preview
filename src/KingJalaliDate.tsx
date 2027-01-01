import React,{useEffect,useRef,useState} from 'react';
import {formatIranDate,formatIranJalaliDateInput,jalaliDateToIso} from './iranDate';

const months=['فروردین','اردیبهشت','خرداد','تیر','مرداد','شهریور','مهر','آبان','آذر','دی','بهمن','اسفند'];
const fa=new Intl.NumberFormat('fa-IR',{useGrouping:false});
const digits=(s:string)=>s.replace(/[۰-۹]/g,c=>String('۰۱۲۳۴۵۶۷۸۹'.indexOf(c))).replace(/[٠-٩]/g,c=>String('٠١٢٣٤٥٦٧٨٩'.indexOf(c)));
type Parts={year:string;month:string;day:string};
function parts(value:string,reference:string):Parts{
 const p=formatIranJalaliDateInput((value||reference)+'T12:00:00Z').split('/');
 return {year:p[0]||'',month:value?String(Number(p[1])||''):'',day:value?String(Number(p[2])||''):''};
}
function monthDays(year:string,month:string){
 const monthNumber=Number(month);
 return monthNumber<=6?31:monthNumber<12?30:jalaliDateToIso(digits(year)+'/12/30')?30:29;
}
function toIso(p:Parts){return p.year&&p.month&&p.day?jalaliDateToIso(digits(p.year)+'/'+p.month+'/'+p.day):''}
export function KingJalaliDate({label,value,onChange,reference,min,max}:{label:string;value:string;onChange:(iso:string)=>void;reference:string;min?:string;max?:string}){
 const [p,setP]=useState<Parts>(()=>parts(value,reference));
 const emitted=useRef(value);
 useEffect(()=>{if(value!==emitted.current){emitted.current=value;setP(parts(value,reference))}},[value,reference]);
 const days=p.month?monthDays(p.year,p.month):31;
 const iso=toIso(p);
 const valid=!!iso&&(!min||iso>=min)&&(!max||iso<=max);
 function change(next:Parts){
  if(next.month&&Number(next.day)>monthDays(next.year,next.month))next={...next,day:''};
  setP(next);
  const converted=toIso(next);
  const accepted=converted&&(!min||converted>=min)&&(!max||converted<=max)?converted:'';
  emitted.current=accepted;onChange(accepted);
 }
 return <fieldset className="kc-jalali" aria-label={label}><legend>{label}</legend>
 <div className="kc-jalali-fields">
 <label>روز<select required aria-label={label+'؛ روز'} value={p.day} onChange={e=>change({...p,day:e.target.value})}><option value="">روز</option>{Array.from({length:days},(_,i)=><option key={i+1} value={i+1}>{fa.format(i+1)}</option>)}</select></label>
 <label>ماه<select required aria-label={label+'؛ ماه'} value={p.month} onChange={e=>change({...p,month:e.target.value})}><option value="">ماه</option>{months.map((m,i)=><option key={m} value={i+1}>{m}</option>)}</select></label>
 <label>سال<input required inputMode="numeric" aria-label={label+'؛ سال'} dir="ltr" maxLength={4} value={p.year.replace(/[0-9]/g,c=>'۰۱۲۳۴۵۶۷۸۹'[Number(c)])} onChange={e=>change({...p,year:digits(e.target.value).replace(/[^0-9]/g,'').slice(0,4)})}/></label>
 </div>
 {valid?<small>{formatIranDate(iso+'T12:00:00Z')}</small>:p.year&&p.month&&p.day?<small className="kc-error" role="status">{!iso?'تاریخ شمسی نامعتبر است.':min&&iso<min?'تاریخ باید از '+formatIranDate(min+'T12:00:00Z')+' به بعد باشد.':max?'تاریخ نباید بعد از '+formatIranDate(max+'T12:00:00Z')+' باشد.':''}</small>:null}
 </fieldset>
}
