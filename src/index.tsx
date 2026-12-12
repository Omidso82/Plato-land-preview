import React from 'react';
import {createRoot} from 'react-dom/client';
import App from './App';
import {supabase} from './supabase';
import BlackFridayRegistration from './BlackFridayRegistration';
import Series3Gallery from './Series3Gallery';
import Series3Registration from './Series3Registration';
import Series3Home from './Series3Home';
import Series2Archive from './Series2Archive';
import Series1PublicArchive from './Series1PublicArchive';
import Series4PublicArchive from './Series4PublicArchive';
import PublicPredictions from './PublicPredictions';
import PublicSiteHeader,{PublicSiteFooter} from './PublicSiteHeader';
import NewsCenter from './NewsCenter';
import SitePages from './SitePages';
import './styles.css';
import './Series2Registration.css';
import {AuthProfileProvider,useAuthProfile} from './AuthProfileContext';
import {navigateInternal} from './clientNavigation';
import PublicRequestStatus from './PublicRequestStatus';
import {work10Series4Fixture} from './work10Series4Fixture';

const root=createRoot(document.getElementById('root')!);
const Series2SlidesManager=React.lazy(()=>import('./Series2SlidesManager'));
const Series4PublicDashboard=React.lazy(()=>import('./Series4PublicDashboard'));
const Work10AcceptancePreview=React.lazy(()=>import('./Work10AcceptancePreview'));
const hostname=window.location.hostname;
const work10PreviewHost=hostname.endsWith('.plato-land-preview.pages.dev')&&hostname!=='plato-land-preview.pages.dev';
const work10LocalHost=import.meta.env.DEV&&['localhost','127.0.0.1'].includes(hostname);
const work10CiHost=import.meta.env.VITE_WORK10_ACCEPTANCE_CI==='true'&&hostname==='work10-acceptance.localhost';
const work10IsolatedAcceptance=window.location.pathname.replace(/\/+$/,'')==='/series4'&&new URLSearchParams(window.location.search).get('work10-acceptance')==='R03'&&(work10PreviewHost||work10LocalHost||work10CiHost);
const path=window.location.pathname.replace(/\/+$/,'')||'/';
const retiredPaths=new Set([
  '/series2-results-manager',
  '/prediction-admin',
  '/series2-registration',
  '/semifinal-prediction'
]);
function currentPath(){return window.location.pathname.replace(/\/+$/,'')||'/'}
function TemporaryAdminEntry(){
 const {authenticated,role,roleLoading}=useAuthProfile();
 const owner=authenticated&&!roleLoading&&role==='مالک کل';
 React.useEffect(()=>{if(owner)window.history.replaceState(null,'','/?page=admin&section=temporary')},[owner]);
 if(roleLoading)return <main dir="rtl" className="temporary-admin-standard"><section style={{maxWidth:680,margin:'12vh auto',padding:24,textAlign:'center',border:'1px solid #705b31',borderRadius:16,background:'#171819',color:'#f4f0e8'}}>در حال بررسی نشست حساب…</section></main>;
 if(owner)return <React.StrictMode><App initialPage="admin" initialAdminSection="temporary"/></React.StrictMode>;
 return <React.StrictMode><React.Suspense fallback={<main dir="rtl">در حال بارگذاری ابزار اسکنر…</main>}><Series2SlidesManager/></React.Suspense></React.StrictMode>;
}
function RoutedPage(){
 const [,setRoute]=React.useState(0);
 React.useEffect(()=>{
  const update=()=>setRoute(value=>value+1);
  const click=(event:MouseEvent)=>{
   if(event.defaultPrevented||event.button!==0||event.metaKey||event.ctrlKey||event.shiftKey||event.altKey)return;
   const anchor=(event.target as Element|null)?.closest('a[href]') as HTMLAnchorElement|null;
   if(!anchor||anchor.target||anchor.hasAttribute('download'))return;
   const target=new URL(anchor.href,window.location.href);
   if(target.origin!==window.location.origin||!['/','/account','/account/'].includes(target.pathname))return;
   event.preventDefault();navigateInternal(target.pathname+target.search+target.hash);
  };
  window.addEventListener('popstate',update);document.addEventListener('click',click);
  return()=>{window.removeEventListener('popstate',update);document.removeEventListener('click',click)};
 },[]);
 const path=currentPath();
 const page=new URLSearchParams(window.location.search).get('page');
 const retiredResultsQuery=(path==='/'||path==='/index.html')&&page==='series2-results-manager';
 const redirectAccountPage=path==='/account'&&!!page&&['home','tournaments','news','guide','about'].includes(page);
 const unsupported=!(path==='/account'||path==='/'||path==='/index.html'||path==='/series2-archive'||path==='/series1-archive'||path==='/series4-archive'||path==='/predictions'||/^\/series[1-9][0-9]*-predictions$/.test(path)||path==='/series3'||path==='/series4'||path==='/series3-registration'||path==='/series4-registration'||path==='/series2-slides-manager'||retiredPaths.has(path)||retiredResultsQuery);
 React.useEffect(()=>{if(redirectAccountPage)navigateInternal(page==='home'?'/':page==='tournaments'?'/#temporary-competition-entry':'/?page='+page,true);else if(unsupported)window.location.replace('/')},[redirectAccountPage,unsupported,page]);
 if((path==='/'||path==='/index.html')&&page==='black-friday')return <><BlackFridayRegistration/><PublicSiteFooter/></>;
 if(path==='/series2-archive'||((path==='/'||path==='/index.html')&&page==='series2-archive'))return <React.StrictMode><Series2Archive/><PublicSiteFooter/></React.StrictMode>;
 if(path==='/series1-archive')return <React.StrictMode><Series1PublicArchive/><PublicSiteFooter/></React.StrictMode>;
 if(path==='/series4-archive')return <React.StrictMode><Series4PublicArchive/><PublicSiteFooter/></React.StrictMode>;
 if(path==='/series4')return <React.StrictMode><React.Suspense fallback={<main className="public-site-content" dir="rtl">در حال بارگذاری صفحه مسابقه…</main>}>{work10IsolatedAcceptance?<Work10AcceptancePreview fixtureData={work10Series4Fixture}/>:<Series4PublicDashboard/>}</React.Suspense><PublicSiteFooter/></React.StrictMode>;
 if(path==='/predictions')return <React.StrictMode><PublicPredictions/><PublicSiteFooter/></React.StrictMode>;
 if(/^\/series[1-9][0-9]*-predictions$/.test(path)){const seriesNumber=Number(path.match(/^\/series([1-9][0-9]*)-predictions$/)?.[1]||3);return <React.StrictMode><PublicPredictions series={seriesNumber}/><PublicSiteFooter/></React.StrictMode>}
 if(path==='/series3')return <React.StrictMode><Series3Gallery/><PublicSiteFooter/></React.StrictMode>;
 if(path==='/series3-registration')return <React.StrictMode><Series3Registration/><PublicSiteFooter/></React.StrictMode>;
 if(path==='/series4-registration')return <React.StrictMode><Series3Registration series={4}/><PublicSiteFooter/></React.StrictMode>;
 if(path==='/series2-slides-manager')return <TemporaryAdminEntry/>;
 if((path==='/'||path==='/index.html')&&(page==='news'||page==='guide'||page==='about'))return <React.StrictMode><main className="public-site-content" dir="rtl"><PublicSiteHeader current={page}/>{page==='news'?<NewsCenter/>:<SitePages slug={page}/>}<PublicSiteFooter/></main></React.StrictMode>;
 if(redirectAccountPage)return null;
 if(path==='/account')return <React.StrictMode><App publicAccountEntry/></React.StrictMode>;
 if(path==='/'||path==='/index.html'||retiredPaths.has(path)||retiredResultsQuery){if(retiredPaths.has(path)||retiredResultsQuery)window.history.replaceState(null,'','/');return <React.StrictMode><Series3Home/></React.StrictMode>}
 return null;
}
root.render(<AuthProfileProvider isolatedGuestPreview={work10IsolatedAcceptance}><RoutedPage/>{!work10IsolatedAcceptance&&<PublicRequestStatus/>}</AuthProfileProvider>);
import './typography-overrides.css';

 // Public page views only; never transmit query strings, account IDs or IP addresses.
 if(['platoland.org','platoland.xyz'].includes(location.hostname) && path!=='/series2-slides-manager' && supabase){
 const record=()=>{const p=location.pathname.replace(/\/+$/,'')||'/';const safe=p==='/index.html'?'/':p;const q=new URLSearchParams(location.search).get('page');const label=safe==='/'&&q&&['black-friday','series2-archive','news','guide','about'].includes(q)?'/'+q:safe;
 if(/^\/[a-zA-Z0-9/_-]{0,159}$/.test(label)&&label!=='/series2-slides-manager')void supabase?.rpc('plato_land_record_site_visit',{p_page:['/','/series3','/series3-registration','/series4-registration','/series2-archive','/series4-archive','/predictions','/black-friday','/competitions','/news','/about','/guide'].includes(label)?label:'/other',p_device:'desktop'}).then(()=>{},()=>{});};
 let last=location.pathname+location.search;
 for(const method of ['pushState','replaceState'] as const){const original=history[method];history[method]=function(...args:Parameters<History[typeof method]>){original.apply(this,args);const next=location.pathname+location.search;if(next!==last){last=next;record()}}}
 window.addEventListener('popstate',()=>{const next=location.pathname+location.search;if(next!==last){last=next;record()}});
 record();
 }
