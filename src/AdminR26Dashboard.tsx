import React,{useState} from 'react';
import {Trophy,Users,Medal,Sparkles,Send,Gamepad2,Newspaper,Video,ShieldCheck,FileText,Activity,Wrench,HeartPulse,ClipboardList,ChevronLeft,ChevronDown,Search,Eye,LogOut} from 'lucide-react';
import {adminCardGroups,cardForSection,adminSectionLabel} from './adminCardRoutes';
import {PrizeCenterCounter} from './RewardsPrizeCenter';
import './admin-r26.css';

const icons={tournaments:Trophy,players:Users,rewards:Medal,'prize-center':Medal,predictions:Sparkles,telegram:Send,games:Gamepad2,news:Newspaper,content:Video,users:ShieldCheck,pages:FileText,analytics:Activity,tools:Wrench,health:HeartPulse,audit:ClipboardList};
type Props={name:string;onNavigate:(section:string)=>void;onPreview:()=>void;onExit:()=>void;stats:readonly {label:string;value:number|null}[]};
export default function AdminR26Dashboard({name,onNavigate,onPreview,onExit,stats}:Props){
 const [query,setQuery]=useState('');
 const normalized=query.trim().replace(/[يى]/g,'ی').replace(/ك/g,'ک');
 const matches=(card:{title:string;description:string;sections:readonly (readonly string[])[]})=>!normalized||[card.title,card.description,...card.sections.map(s=>s[1])].join(' ').includes(normalized);
 return <section className="r26-dashboard" dir="rtl" aria-label="داشبورد مالک">
  <header className="r26-header">
   <div><h1>داشبورد مدیریت</h1><p className="r26-owner"><ShieldCheck size={18}/>{name||'مالک سایت'}</p></div>
   <div className="r26-actions"><button type="button" className="outline-button" onClick={onPreview}><Eye size={16}/>مشاهده سایت</button><button type="button" className="outline-button" onClick={onExit}><LogOut size={16}/>خروج از مدیریت</button></div>
  </header>
  <div className="r26-stats" aria-label="آمار جاری">{stats.map(stat=><article key={stat.label}><strong>{stat.value===null?'—':stat.value.toLocaleString('fa-IR')}</strong><span>{stat.label}</span></article>)}</div>
  <label className="r26-search"><Search size={20}/><input aria-label="جستجوی بخش‌های مجاز مدیریت" value={query} onChange={event=>setQuery(event.target.value)} placeholder="جستجوی بخش‌های مدیریت"/></label>
  {adminCardGroups.map(group=>{const cards=Array.from(group.cards).filter(matches);return cards.length>0&&<section key={group.title} className="r26-group" aria-label={group.title}><h2>{group.title}</h2><div className="r26-grid">{cards.map(card=>{const Icon=icons[card.id];return <button key={card.id} type="button" className="r26-card" data-admin-card={card.id} onClick={()=>onNavigate(card.id)}><span className="r26-card-top"><Icon size={25} aria-hidden="true"/><ChevronLeft size={17} aria-hidden="true"/></span><strong>{card.title}</strong>{card.id==='prize-center'&&<PrizeCenterCounter/>}{normalized&&<small>{card.description}</small>}</button>})}</div></section>})}
  {normalized&&!adminCardGroups.some(group=>Array.from(group.cards).some(matches))&&<p role="status">بخشی با این عبارت پیدا نشد.</p>}
 </section>
}
export function AdminDisclosure({title,children,defaultOpen=false}:{title:string;children:React.ReactNode;defaultOpen?:boolean}){
 const [open,setOpen]=useState(defaultOpen);
 const [visited,setVisited]=useState(defaultOpen);
 return <section className="r26-disclosure"><button type="button" className="r26-disclosure-trigger" aria-expanded={open} onClick={()=>{setOpen(!open);if(!open)setVisited(true)}}><span>{title}</span><ChevronDown size={20} aria-hidden="true"/></button><div className="r26-disclosure-body" hidden={!open}>{visited&&children}</div></section>;
}
export function AdminR26SectionLinks({section,onNavigate,adaptiveAdminEnabled=false}:{section:string;onNavigate:(section:string)=>void;adaptiveAdminEnabled?:boolean}){
 const card=cardForSection(section);
 return <nav className="r26-section-links" aria-label="مسیرهای داخلی مدیریت">
 {card&&card.sections.length>1&&!(adaptiveAdminEnabled&&section==='tournaments')&&Array.from(card.sections).map(([id,label])=><button type="button" key={id} aria-current={section===id?'page':undefined} onClick={()=>onNavigate(id)}>{label}</button>)}
 
 {card?.id==='telegram'&&<button type="button" onClick={()=>onNavigate('players')}>مدیریت آیدی‌های فعال در بانک بازیکنان</button>}
 </nav>
}
