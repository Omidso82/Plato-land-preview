import {GroupInviteLink} from './GroupInvite';
import { useEffect, useRef, useState } from 'react';
import { ArrowRight, Crown, Menu, UserRound, X } from 'lucide-react';
import './publicSiteHeader.css';
import NotificationBell from './NotificationBell';
import {useAuthProfile} from './AuthProfileContext';
import {navigateInternal} from './clientNavigation';


type PublicPage = 'home' | 'tournaments' | 'news' | 'guide' | 'about' | 'account';

const links: readonly { key: PublicPage; label: string; href: string }[] = [
  { key: 'home', label: 'صفحهٔ اصلی', href: '/' },
  { key: 'tournaments', label: 'مسابقات', href: '/#temporary-competition-entry' },
  { key: 'news', label: 'اخبار و اطلاعیه‌ها', href: '/?page=news' },
  { key: 'guide', label: 'راهنما', href: '/?page=guide' },
  { key: 'about', label: 'دربارهٔ ما', href: '/?page=about' },
  { key: 'account', label: 'حساب کاربری', href: '/account/' },
];

export default function PublicSiteHeader({ current, showSlogan = false, profileAvatar, onManage }: { current: PublicPage; showSlogan?: boolean; profileAvatar?: string; onManage?:()=>void }) {
  const {profile,sessionResolved,userId,setProfile,authenticated,role,roleLoading}=useAuthProfile();
  const ready=sessionResolved;
  const account=userId?{id:userId,avatar:profile.loggedIn?profile.avatar:''}:null;
  const canManage=authenticated&&!roleLoading&&(role==='مالک کل'||role==='مدیر مسابقات');
  const [open, setOpen] = useState(false);
  const header = useRef<HTMLElement>(null);
  const trigger = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    if (!open) return;
    function outside(event: PointerEvent) {
      if (event.target instanceof Node && !header.current?.contains(event.target)) setOpen(false);
    }
    function escape(event: KeyboardEvent) {
      if (event.key !== 'Escape') return;
      setOpen(false);
      trigger.current?.focus();
    }
    document.addEventListener('pointerdown', outside);
    document.addEventListener('keydown', escape);
    return () => {
      document.removeEventListener('pointerdown', outside);
      document.removeEventListener('keydown', escape);
    };
  }, [open]);

  return <><header className="public-site-header" dir="rtl" ref={header}>
    <a className={"public-site-header__brand"+" public-site-header__brand--slogan"} href="/" aria-label="صفحهٔ اصلی پلاتولند">
      <span><Crown size={21} aria-hidden="true"/></span>
      <strong dir="ltr">PLATO <em>LAND</em></strong>
      <small className="public-site-header__slogan">بازی، رقابت، قهرمانی</small>
    </a>
    <div className="public-site-header__actions">
      {ready&&account&&<NotificationBell key={account.id} onOpenRegistrations={()=>navigateInternal('/account/?page=profile')}/>}
      {ready&&<a className="public-site-header__control" href="/account/" aria-label={account?'حساب کاربری':'ورود یا ثبت‌نام'}>
        {(profileAvatar??account?.avatar)?<img className="public-site-header__avatar" src={profileAvatar??account?.avatar} alt="" onError={()=>{if(account)setProfile(old=>old.loggedIn?{...old,avatar:''}:old)}}/>:account?<UserRound size={20} aria-hidden="true"/>:'ورود'}
      </a>}
      <button ref={trigger} className="public-site-header__control" type="button"
        aria-expanded={open} aria-controls="public-site-navigation" onClick={() => setOpen(!open)}>
        {open ? <X size={20} aria-hidden="true"/> : <Menu size={20} aria-hidden="true"/>}
        منو
      </button>
    </div>
    <nav id="public-site-navigation" aria-label="منوی اصلی" hidden={!open}>
      {links.map(({ key, label, href }) => <a key={key} href={href}
        aria-current={key === current ? 'page' : undefined} onClick={() => setOpen(false)}>{label}</a>)}
    {canManage&&<a href="/account/?page=admin" onClick={e=>{e.preventDefault();setOpen(false);onManage?onManage():navigateInternal('/account/?page=admin')}}>پنل مدیریت</a>}
    </nav>
  </header>
  {(['news','guide','about'].includes(current)||(current==='account'&&!showSlogan))&&<div dir="rtl" className="public-back-row"><a href="/" className="public-back-link"><ArrowRight size={15} aria-hidden="true"/>بازگشت به صفحه اصلی</a></div>}
  </>;
}

export function PublicSiteFooter(){return <footer className="public-common-footer" dir="rtl">
  <div className="public-common-footer__main">
    <a className="public-common-footer__brand" href="/" aria-label="صفحهٔ اصلی پلاتولند"><Crown size={22} aria-hidden="true"/><strong dir="ltr">PLATO <em>LAND</em></strong></a>
    <p>جایی برای بازی، رقابت و ساختن داستان‌های قهرمانی.</p>
    <nav className="public-common-footer__links" aria-label="پیوندهای پایین صفحه">
      <a href="/">صفحهٔ اصلی</a><a href="/#temporary-competition-entry">مسابقات</a>
      <a href="/?page=news">اخبار و اطلاعیه‌ها</a><a href="/?page=guide">راهنما</a><a href="/?page=about">دربارهٔ ما</a>
      <a href="/account/">ورود / ثبت‌نام</a><GroupInviteLink>عضویت در گروه رسمی پلاتولند</GroupInviteLink>
    </nav>
  </div>
  <div className="public-common-footer__bottom"><span>© 2026 PLATO LAND · تمامی حقوق محفوظ است.</span><span>بازی، رقابت، قهرمانی</span></div>
</footer>}
