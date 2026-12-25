import {useState,type FormEvent} from 'react';
import {supabase} from './supabase';

type Preview={outgoing_id:string;outgoing_plato_id:string;outgoing_name:string|null;
 incoming_player:string;incoming_plato_id:string;incoming_name:string;rules_hash:string;rules_text:string};
function errorText(error:unknown):string{
 const message=typeof error==='object'&&error!==null&&'message' in error?String(error.message):'';
 if(/Owner required/.test(message))return 'فقط مالک سایت مجاز به جایگزینی است.';
 if(/Participant already registered/.test(message))return 'این بازیکن قبلاً در این مسابقه ثبت‌نام کرده است.';
 if(/Unique profile|Verified profile/.test(message))return 'شناسه باید متعلق به یک حساب یکتای تأییدشده باشد.';
 if(/not eligible/.test(message))return 'بازیکن واجد شرایط این مسابقه نیست.';
 if(/pending registrations or reserve/.test(message))return 'ابتدا وضعیت ثبت‌نام‌های معلق و صف ذخیره را تعیین کنید.';
 if(/closed signup|Replacement changed/.test(message))return 'وضعیت مسابقه یا اطلاعات تغییر کرده؛ دوباره بررسی کنید.';
 return 'جایگزینی تأیید نشد. فهرست را تازه‌سازی و دوباره بررسی کنید.';
}
export default function OwnerIndividualReplacement({tournamentId,registrationId,disabled,onApplied}:{tournamentId:string;registrationId:string;disabled:boolean;onApplied:()=>void}){
 const [id,setId]=useState(''),[reason,setReason]=useState(''),[consent,setConsent]=useState(false);
 const [preview,setPreview]=useState<Preview|null>(null),[busy,setBusy]=useState(false),[error,setError]=useState('');
 const reset=()=>{setPreview(null);setConsent(false);setError('');};
 const valid=/^[A-Za-z0-9_-]{1,80}$/.test(id.trim());
 async function check(e:FormEvent<HTMLFormElement>){
  e.preventDefault();if(!supabase||disabled||busy||!valid)return;setBusy(true);reset();
  try{const result=await supabase.rpc('cm141_owner_preview',{p_tournament:tournamentId,p_outgoing:registrationId,p_new_id:id.trim()} as never);
   if(result.error)throw result.error;const row=Array.isArray(result.data)&&result.data.length===1?result.data[0] as unknown as Preview:null;
   if(!row||row.outgoing_id!==registrationId||!row.incoming_player||!row.incoming_plato_id||!row.rules_hash)throw new Error('Invalid preview');
   setPreview(row);
  }catch(e){setError(errorText(e));}finally{setBusy(false);}
 }
 async function apply(){
  if(!supabase||disabled||busy||!preview||!consent||!reason.trim())return;
  if(!window.confirm('جایگزینی قطعی شود؟ سابقه بازیکن قبلی محفوظ می‌ماند و ثبت‌نام عمومی باز نمی‌شود.'))return;
  setBusy(true);setError('');
  try{const result=await supabase.rpc('cm141_owner_apply',{p_tournament:tournamentId,p_outgoing:registrationId,
   p_expected_outgoing_id:preview.outgoing_plato_id,p_new_id:preview.incoming_plato_id,p_expected_new_player:preview.incoming_player,
   p_expected_rules_hash:preview.rules_hash,p_reason:reason.trim(),p_consent:true} as never);
   if(result.error)throw result.error;if(typeof result.data!=='string')throw new Error('Invalid result');
   setPreview(null);onApplied();
  }catch(e){setError(errorText(e));}finally{setBusy(false);}
 }
 return <details className="p05-card"><summary>جایگزینی بازیکن</summary>
  <form className="p05-form" onSubmit={check}>
   <label>Plato ID بازیکن جایگزین<input dir="ltr" value={id} onChange={e=>{setId(e.target.value);reset();}} maxLength={80} required disabled={disabled||busy}/></label>
   <button type="submit" className="outline-button" disabled={disabled||busy||!valid}>بررسی بازیکن جایگزین</button>
  </form>
  {preview&&<div className="p05-form">
   <p>خروج: {preview.outgoing_name||'بازیکن'} · <bdi>{preview.outgoing_plato_id}</bdi></p>
   <p>ورود: {preview.incoming_name} · <bdi>{preview.incoming_plato_id}</bdi></p>
   <details><summary>قوانین فعلی مسابقه</summary><p style={{whiteSpace:'pre-wrap'}}>{preview.rules_text||'بدون متن عمومی'}</p></details>
   <label>دلیل جایگزینی<input value={reason} onChange={e=>setReason(e.target.value)} required maxLength={300} disabled={disabled||busy}/></label>
   <label><input type="checkbox" checked={consent} onChange={e=>setConsent(e.target.checked)} disabled={disabled||busy}/> تأیید می‌کنم بازیکن جایگزین با شرکت در مسابقه موافقت کرده و قوانین فعلی را پذیرفته است.</label>
   <button type="button" className="gold-button" disabled={disabled||busy||!consent||!reason.trim()} onClick={()=>void apply()}>ثبت جایگزینی</button>
  </div>}
  {error&&<p role="alert">{error}</p>}
 </details>;
}
