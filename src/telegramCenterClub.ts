export const clubSections=[
 {bit:1,label:'فعالیت روزانه و دوره‌ای'},
 {bit:2,label:'تفکیک امتیازها'},
 {bit:4,label:'برندگان چالش‌ها'},
 {bit:8,label:'جوایز مسابقات'},
 {bit:16,label:'عضویت و پروفایل'},
 {bit:32,label:'معرفی دوستان'},
 {bit:64,label:'شرط امتیاز بینگوی جمعه'},
 {bit:128,label:'جوایز باشگاه'},
 {bit:256,label:'گزارش پردازش اسکنر و تلگرام'},
 {bit:512,label:'برترین امتیازات دوره'},
 {bit:1024,label:'تراکنش‌ها بر اساس تاریخ ثبت'},
] as const;
export type ClubPreset='today'|'yesterday'|'week'|'lastweek'|'month'|'custom';
const dayMs=86400000;
export function iranToday(now=new Date()){
 const parts=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Tehran',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(now);
 return ['year','month','day'].map(k=>parts.find(p=>p.type===k)?.value).join('-');
}
export function shiftDay(day:string,n:number){return new Date(Date.parse(day+'T00:00:00Z')+dayMs*n).toISOString().slice(0,10)}
export function persianDay(day:string){return new Intl.DateTimeFormat('fa-IR-u-ca-persian',{timeZone:'Asia/Tehran',dateStyle:'long'}).format(new Date(day+'T12:00:00Z'))}
export function presetRange(p:ClubPreset,today=iranToday()):[string,string]{
 const offset=(new Date(today+'T00:00:00Z').getUTCDay()+1)%7;
 if(p==='yesterday')return [shiftDay(today,-1),shiftDay(today,-1)];
 if(p==='week')return [shiftDay(today,-offset),today];
 if(p==='lastweek')return [shiftDay(today,-offset-7),shiftDay(today,-offset-1)];
 if(p==='month'){
  const d=Number(new Intl.DateTimeFormat('en-US-u-ca-persian',{timeZone:'Asia/Tehran',day:'numeric'}).format(new Date(today+'T12:00:00Z')));
  return [shiftDay(today,1-d),today];
 }
 return [today,today];
}
export function clubSelector(start:string,end:string,mask:number,detail:boolean,today=iranToday(),filter=''){
 if(filter&&!/^[ct][a-f0-9]{32}$/.test(filter))return '';
 if(filter&&!(mask&(filter[0]==='c'?4:8)))return '';
 if(!/^\d{4}-\d{2}-\d{2}$/.test(start)||!/^\d{4}-\d{2}-\d{2}$/.test(end)||!Number.isInteger(mask)||mask<1||mask>2047)return '';
 const a=Date.parse(start+'T00:00:00Z'),b=Date.parse(end+'T00:00:00Z');
 if(!Number.isFinite(a)||!Number.isFinite(b)||new Date(a).toISOString().slice(0,10)!==start||new Date(b).toISOString().slice(0,10)!==end||start<'2025-01-01'||end>today||a>b||b-a>92*dayMs)return '';
 return start+':'+end+':'+mask+':'+(detail?'1':'0')+(filter?':'+filter:'');
}
export function validClubSelector(value:string,today=iranToday()){
 const m=/^(\d{4}-\d{2}-\d{2}):(\d{4}-\d{2}-\d{2}):([1-9]\d{0,3}):([01])(?::([ct][a-f0-9]{32}))?$/.exec(value);
 return !!m&&clubSelector(m[1],m[2],Number(m[3]),m[4]==='1',today,m[5]??'')===value;
}
type Metrics=Record<string,number>;
export type ClubFilter={key:string;title:string};
type Member={name:string;platoId:string;points:number};
type Group={key?:string;members?:Member[];title:string;kind:string;date:string;count:number;players:number;points:number};
export type ClubReport={start:string;end:string;mask:number;detail:boolean;asOfToday:boolean;filters?:ClubFilter[];filter?:string;activeNames?:Member[];bingoNames?:Member[];rankingNames?:Member[];activity:Metrics;comparison?:Metrics;points:Group[];posting:Group[];challenges:Group[];competitions:Group[];members:Metrics;referrals:Metrics;scan:Metrics;ranking:number[];bingo:Metrics;rewards:{name:string;description:string;points:number}[];fulfillment:Metrics};
const n=(x:number|undefined)=>typeof x==='number'&&Number.isFinite(x)?x.toLocaleString('fa-IR'):'—';
const txt=(x:string)=>String(x??'').replace(/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/g,'').trim().slice(0,200);
const labels:Record<string,string>={daily_activity:'فعالیت روزانه',challenge_award:'چالش',profile_completion:'تکمیل پروفایل',profile_photo:'عکس پروفایل',tournament_registration:'ثبت‌نام مسابقه',tournament_first_place:'مقام اول',tournament_second_place:'مقام دوم',tournament_third_place:'مقام سوم',tournament_no_show:'عدم حضور',tournament_withdrawal:'انصراف',manual_credit:'امتیاز دستی',manual_debit:'کسر دستی',correction:'اصلاح امتیاز',referral:'معرفی عضو',other:'سایر'};
const memberLine=(r:Member)=>'• '+txt(r.name)+' ('+txt(r.platoId)+') — '+n(r.points)+' امتیاز';
const groups=(rows:Group[],d:boolean)=>rows.length?rows.flatMap(r=>['• '+(r.date?persianDay(r.date)+' | ':'')+(r.title?txt(r.title)+' | ':'')+(labels[r.kind]??'سایر')+': '+n(r.points)+' امتیاز'+(d?'؛ '+n(r.players)+' عضو / '+n(r.count)+' تراکنش':''),...(d&&r.members?r.members.map(memberLine):[])]):['مورد ثبت‌شده‌ای در این بازه وجود ندارد.'];
export function clubLines(s:ClubReport):string[]{
 const lines=['بازه گزارش (تهران): '+persianDay(s.start)+(s.start===s.end?'':' تا '+persianDay(s.end)),s.asOfToday?'بازه شامل امروز است؛ اطلاعات ممکن است هنوز تکمیل نشده باشد.':'','مبنای گزارش: تاریخ رویداد؛ تراکنش‌های بدون تاریخ رویداد بر اساس تاریخ ثبت.',s.filter?'فیلتر: '+txt(s.filters?.find(f=>f.key===s.filter)?.title??'مورد انتخاب‌شده'):''];
 const add=(bit:number,title:string,content:string[])=>{if(s.mask&bit)lines.push('',title,...content)};
 add(1,'📊 فعالیت باشگاه',['بازیکنان دریافت‌کننده: '+n(s.activity.players),'روز-بازیکن دارای پرداخت: '+n(s.activity.events),'امتیاز ثبت‌شده فعالیت: '+n(s.activity.points),...(s.detail&&s.comparison?['دوره قبلِ هم‌طول: '+n(s.comparison.players)+' عضو / '+n(s.comparison.points)+' امتیاز','تفاوت امتیاز با دوره قبل: '+n(s.activity.points-s.comparison.points)]:[]),...(s.detail&&s.activeNames?['فهرست اعضای دارای پروفایل معتبر فعلی:',...s.activeNames.map(memberLine)]:[])]);
 add(2,'💠 تفکیک امتیازها',['امتیاز مثبت: '+n(s.activity.positive),'کسر امتیاز: '+n(s.activity.negative),'خالص امتیاز ثبت‌شده: '+n(s.activity.net),...groups(s.points,s.detail)]);
 add(4,'🏅 چالش‌ها — امتیاز پرداخت‌شده',groups(s.challenges,s.detail));
 add(8,'🏆 مسابقات — امتیاز مقام‌های ثبت‌شده',groups(s.competitions,s.detail));
 add(16,'👥 اعضا و پروفایل',['اعضای جدید: '+n(s.members.joined),'اعضای فعال فعلی (نه آمار تاریخی): '+n(s.members.active),'پروفایل‌های امتیازگرفته: '+n(s.members.profiles),'عکس‌های امتیازگرفته: '+n(s.members.photos)]);
 add(32,'🤝 معرفی دوستان',['معرفی ثبت‌شده: '+n(s.referrals.requested),'معرفی دارای امتیاز ثبت‌شده: '+n(s.referrals.credited),'امتیاز معرفی: '+n(s.referrals.points)]);
 add(64,'🎯 بینگوی جمعه — شرط امتیازی ۵۰',new Date(s.start+'T00:00:00Z').getUTCDay()===6&&Date.parse(s.end)-Date.parse(s.start)<=6*dayMs&&(new Date(s.end+'T00:00:00Z').getUTCDay()===5||s.asOfToday)?['افراد با حداقل ۵۰ امتیاز مثبت دوره: '+n(s.bingo.count),'ملاک: امتیازهای مثبت کسب‌شده در هفته (شنبه تا جمعه)؛ این فهرست فقط شرط امتیازی را نشان می‌دهد.',...(s.detail&&s.bingoNames?s.bingoNames.map(memberLine):[])]:['برای این بخش، بازه این هفته یا هفته گذشته (شنبه تا جمعه) را انتخاب کنید.']);
 add(128,'🎁 جوایز قابل دریافت فعلی',[...(s.rewards.length?s.rewards.map(r=>'• '+txt(r.name)+' — '+n(r.points)+' امتیاز'+(s.detail&&r.description?' | '+txt(r.description):'')):['جایزه فعالی موجود نیست.']),'تحویل‌های ثبت‌شده در بازه: '+n(s.fulfillment.delivered)]);
 add(256,'🔎 پردازش فعالیت',['اسکن‌های دریافت‌شده: '+n(s.scan.scans),'پردازش موفق: '+n(s.scan.processed),'در انتظار یا نیازمند بررسی: '+n(s.scan.pending),'گزارش‌های تلگرام: '+n(s.scan.telegram),'شناسه‌های منحصربه‌فرد اسکن: '+n(s.scan.unique),...(s.detail?['تکرارهای حذف‌شده در اسکن: '+n(s.scan.duplicates),'شناسه‌های نیازمند بررسی (تعداد رخداد): '+n(s.scan.review)]:[])]);
 add(512,'⭐ بالاترین امتیازات مثبت دوره',s.detail&&s.rankingNames?.length?s.rankingNames.map(memberLine):s.ranking.length?s.ranking.map((p,i)=>n(i+1)+'. '+n(p)+' امتیاز'):['داده‌ای موجود نیست.']);
 add(1024,'📑 تراکنش‌ها بر اساس تاریخ واقعی ثبت',groups(s.posting,s.detail));
 return lines;
}
