import {useDelayedPublicRead} from './publicReadCache';
import './publicRequestStatus.css';

export default function PublicRequestStatus(){
 const visible=useDelayedPublicRead(true,420);
 return visible?<div className="public-request-status" role="status" aria-live="polite">در حال دریافت اطلاعات…</div>:null;
}
