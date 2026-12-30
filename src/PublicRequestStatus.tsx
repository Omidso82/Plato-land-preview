import {useDelayedPublicRead,usePublicReadTimedOut} from './publicReadCache';
import './publicRequestStatus.css';

export default function PublicRequestStatus(){
 const visible=useDelayedPublicRead(true,420);
 const timedOut=usePublicReadTimedOut();
 if(timedOut&&!visible)return <div className="public-request-status" role="alert">ارتباط طولانی شد. <button type="button" className="text-button" onClick={()=>{if(window.confirm('صفحه دوباره بارگذاری شود؟ تغییرات ذخیره‌نشده ممکن است از بین بروند.'))window.location.reload()}}>تلاش مجدد</button></div>;
 return visible?<div className="public-request-status" role="status" aria-live="polite">در حال دریافت اطلاعات…</div>:null;
}
