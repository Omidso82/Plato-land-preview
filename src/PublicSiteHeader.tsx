import {GroupInviteLink} from './GroupInvite';
import { useEffect, useRef, useState } from 'react';
import { ArrowRight, Crown, Menu, UserRound, X } from 'lucide-react';
import './publicSiteHeader.css';
import {supabase} from './supabase';
import NotificationBell from './NotificationBell';
function avatarStoragePath(value:string){
 if(!value)return '';
 if(value.startsWith('http://')||value.startsWith('https://')){
  const markers=['/storage/v1/object/public/avatars/','/storage/v1/object/sign/avatars/','/storage/v1/object/authenticated/avatars/'];
  for(const marker of markers){const i=value.indexOf(marker);if(i>=0){try{return decodeURIComponent(value.slice(i+marker.length).split('?')[0]);}catch{return value.slice(i+marker.length).split('?')[0]}}}
  return '';
 }
 return value;
}
async function getPrivateAvatarUrl(value:string,userId:string){
 if(!value||!supabase)return '';
 if(value.startsWith('plato-land/accounts/'+userId+'/avatars/')){const {data:{session}}=await supabase.auth.getSession();if(!session)return '';try{const response=await fetch('https://plato-land-media-pages.pages.dev/api/profile-avatar?key='+encodeURIComponent(value),{headers:{Authorization:'Bearer '+session.access_token},cache:'no-store'});return response.ok?URL.createObjectURL(await response.blob()):''}catch{return ''}}
 const path=avatarStoragePath(value);
 if(!path||!path.startsWith(userId+'/'))return '';
 const {data,error}=await supabase.storage.from('avatars').createSignedUrl(path,3600);
 return error||!data?.signedUrl?'':data.signedUrl;
}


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
  const [account,setAccount]=useState<{id:string;avatar:string}|null>(null);
  const [ready,setReady]=useState(false);
  useEffect(()=>{
    const client=supabase;if(!client){setReady(true);return;}
    let active=true,revision=0,ownedUrl='';
    const refresh=async(id:string|null)=>{
      const request=++revision;
      if(ownedUrl.startsWith('blob:'))URL.revokeObjectURL(ownedUrl);
      ownedUrl='';setAccount(id?{id,avatar:''}:null);setReady(true);
      if(!id)return;
      try{
        const {data}=await client.from('profiles').select('avatar_url').eq('id',id).maybeSingle();
        const url=data?.avatar_url?await getPrivateAvatarUrl(data.avatar_url,id):'';
        if(!active||request!==revision){if(url.startsWith('blob:'))URL.revokeObjectURL(url);return;}
        ownedUrl=url;setAccount({id,avatar:url});
      }catch{}
    };
    const {data:{subscription}}=client.auth.onAuthStateChange((_event,session)=>{window.setTimeout(()=>{if(active)void refresh(session?.user.id??null)},0)});
    return()=>{active=false;revision++;subscription.unsubscribe();if(ownedUrl.startsWith('blob:'))URL.revokeObjectURL(ownedUrl)};
  },[]);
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
      {ready&&account&&<NotificationBell key={account.id} onOpenRegistrations={()=>window.location.assign('/account/')}/>}
      {ready&&<a className="public-site-header__control" href="/account/" aria-label={account?'حساب کاربری':'ورود یا ثبت‌نام'}>
        {(profileAvatar??account?.avatar)?<img className="public-site-header__avatar" src={profileAvatar??account?.avatar} alt="" onError={()=>setAccount(old=>old?{...old,avatar:''}:null)}/>:account?<UserRound size={20} aria-hidden="true"/>:'ورود'}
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
    {onManage&&<a href="/account/?page=admin" onClick={e=>{e.preventDefault();setOpen(false);onManage()}}>پنل مدیریت</a>}
    </nav>
  </header>
  {(['news','guide','about'].includes(current)||(current==='account'&&!showSlogan))&&<div dir="rtl" className="public-back-row"><a href="/" className="public-back-link"><ArrowRight size={15} aria-hidden="true"/>بازگشت به صفحه اصلی</a></div>}
  </>;
}

export function PublicSiteFooter(){return <footer className="public-common-footer" dir="rtl"><GroupInviteLink style={{color:"#d6b46d",display:"block",marginBottom:8}}>عضویت در گروه رسمی پلاتولند</GroupInviteLink>© 2026 PLATO LAND · تمامی حقوق محفوظ است.</footer>}
