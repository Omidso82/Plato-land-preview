import React,{useState} from 'react';
import {syncClubPhoto} from './syncClubPhoto';
export default function RewardsPhotoBackfill(){
 const [busy,setBusy]=useState(false),[message,setMessage]=useState(''),[cursor,setCursor]=useState<string|null>(null);
 async function process(){if(busy)return;setBusy(true);setMessage('');try{const r=await syncClubPhoto(true,cursor);if(!r)throw new Error('Unavailable');setCursor(r.next);setMessage('ثبت‌شده: '+r.credited+'، تکراری: '+r.duplicate+'، بدون امتیاز: '+r.skipped+'، نیازمند بررسی مجدد: '+r.retry+(r.next?'؛ صفحه بعد باقی مانده است.':'؛ بررسی این نوبت انجام شد.'));}catch{setMessage('بررسی عکس‌های قبلی انجام نشد؛ وضعیت باشگاه، قانون عکس و اتصال رسانه را بررسی کنید.');}finally{setBusy(false);}}
 return <div className="form-panel"><h3>عکس‌های پروفایل قبلی</h3><p>پس از فعال‌سازی قانون عکس، فقط فایل واقعی متعلق به حساب بازیکن و فقط یک بار امتیاز می‌گیرد.</p><button className="outline-button" type="button" disabled={busy} onClick={()=>{if(window.confirm('بررسی عکس‌های پروفایل و واریز امتیاز واجد شرایط؟'))void process();}}>{busy?'در حال بررسی…':cursor?'بررسی صفحه بعد':'بررسی عکس‌های قبلی'}</button>{message&&<p role="status">{message}</p>}</div>;
}
