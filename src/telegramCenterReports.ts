import {clubLines,type ClubReport} from './telegramCenterClub.ts';
import type {PredictionRewardState,PredictionSpec,PredictionValue} from './universalPrediction.ts';

export const centerTemplates=['registration','predictions','prediction_results','prediction_ballots','active_ids','club_activity','club_rewards','club_report','challenge_daily','challenge_monthly','news'] as const;
export type CenterTemplate=typeof centerTemplates[number];
export const centerNames:Record<CenterTemplate,string>={
 registration:'اطلاعیه و ثبت‌نام مسابقه',predictions:'پیش‌بینی‌های باز و آینده',prediction_results:'نتایج و رتبه‌بندی پیش‌بینی',prediction_ballots:'فهرست رأی‌های بسته‌شده',
 active_ids:'گزارش آیدی‌های فعال',club_activity:'گزارش فعالیت باشگاه',club_rewards:'جوایز باشگاه',club_report:'گزارش سفارشی باشگاه',challenge_daily:'چالش ادمین‌ها — گزارش روزانه',challenge_monthly:'چالش ادمین‌ها — رتبه‌بندی ماهانه',news:'اخبار و اطلاعیه‌ها'
};
export type Choice={id:string;title:string};
export type CenterCatalog={events:Choice[];predictionEvents:Choice[];news:Choice[];dates:Choice[]};
export type CenterQuestion={id?:string;title:string;status:string;opens_at?:string|null;closes_at:string;is_open:boolean;is_scheduled?:boolean;spec:PredictionSpec;official_answer?:PredictionValue};
export type ClosedBallot={questionId:string;name:string;platoId:string;answer:PredictionValue;officialAnswer?:PredictionValue|null};
export type PredictionReport={questions:CenterQuestion[];reward:PredictionRewardState;closedBallots?:ClosedBallot[]};
type ChallengeRank={name:string;plato_id:string;played:number;wins:number;losses:number;completion_rate:number;best_streak:number};
type ChallengeReport={start:string;end:string;played:number;pending:number;memberWins:number;adminWins:number;rank:ChallengeRank[];matches:{member_name:string;member_plato:string;admin_name:string;admin_plato:string;game:string;score:string;winner:string;points:number}[];prizes:{name:string;plato_id:string;kind:string;pip:number;delivered:boolean}[]};
export type CenterSource={challenge?:ChallengeReport;club?:ClubReport;title?:string;game?:string;description?:string;rules?:string;prize?:string;registrationOpen?:boolean;capacity?:number;registrationStart?:string;registrationEnd?:string;startsAt?:string;status?:string;ids?:string[];reportCount?:number;members?:number;dailyPlayers?:number;dailyEvents?:number;netPoints?:number;date?:string;rewards?:{name:string;description:string;points:number}[];summary?:string;body?:string;image?:string};
const clean=(x:unknown)=>typeof x==='string'?x.replace(/[\u0000-\u0008\u000b-\u001f\u007f\u202a-\u202e\u2066-\u2069]/g,'').trim():'';
const amount=(x:unknown)=>typeof x==='number'&&Number.isFinite(x)?x.toLocaleString('fa-IR'):'—';
const date=(x?:string|null)=>x&&Number.isFinite(Date.parse(x))?new Intl.DateTimeFormat('fa-IR-u-ca-persian',{timeZone:'Asia/Tehran',dateStyle:'medium',timeStyle:'short'}).format(new Date(x)):'';
const id=(x?:string|null)=>x&&/^[a-zA-Z0-9_.-]{1,80}$/.test(x)?' (\u2066'+x+'\u2069)':'';
const player=(o:{label:string;platoId?:string})=>clean(o.label)+id(o.platoId);
const eventUrl=(selector:string)=>'https://platoland.ir/?tournament='+encodeURIComponent(selector);
const predictionUrl=(selector:string)=>'https://platoland.ir/universal-prediction?id='+encodeURIComponent(selector);
const kinds={champion:'قهرمان',winner:'برندهٔ بازی',score:'نتیجهٔ دقیق',custom:'سؤال سفارشی'};

// Split by paragraph with a conservative UTF-16 limit including every header.
export function telegramPages(title:string,lines:string[],link:string):string[]{
 const prefix='PLATO LAND | '+clean(title).slice(0,180)+'\n\n';
 const suffix='\n\n'+link;
 const limit=3500-prefix.length-suffix.length;
 const pages:string[]=[];let current='';
 for(const line of lines.filter(Boolean)){
   let remaining=line;
   while(remaining.length>limit){const chunk=Array.from(remaining);let n=0,i=0;while(i<chunk.length&&n+chunk[i].length<=limit)n+=chunk[i++].length;if(current){pages.push(current);current='';}pages.push(chunk.slice(0,i).join(''));remaining=chunk.slice(i).join('');}
   if(!remaining)continue;
   if(current&&current.length+1+remaining.length>limit){pages.push(current);current='';}
   current+=(current?'\n':'')+remaining;
 }
 if(current)pages.push(current);
 return pages.map((p,i)=>prefix+(pages.length>1?'بخش '+amount(i+1)+' از '+amount(pages.length)+'\n\n':'')+p+suffix);
}
export function renderCenterReport(template:CenterTemplate,selector:string,s:CenterSource,p?:PredictionReport):string[]{
 let lines:string[]=[],link='https://platoland.ir/',title=centerNames[template];
 if(template==='registration'){
  if(!s.title)return [];
  title=clean(s.title)+' | ثبت‌نام و اطلاعات';link=eventUrl(selector);
  lines=[s.game?'بازی: '+clean(s.game):'',s.registrationOpen?'ثبت‌نام باز است':'ثبت‌نام بسته است',
    s.capacity?'ظرفیت: '+amount(s.capacity):'',date(s.registrationStart)?'آغاز ثبت‌نام: '+date(s.registrationStart):'',date(s.registrationEnd)?'پایان ثبت‌نام: '+date(s.registrationEnd):'',
    date(s.startsAt)?'آغاز مسابقه: '+date(s.startsAt):'',s.prize?'جایزه: '+clean(s.prize):'',clean(s.description),s.rules?'قوانین:\n'+clean(s.rules):''];
 }else if(template==='prediction_ballots'){
  if(!s.title||!p||!p.closedBallots?.length)return [];
  title=clean(s.title)+' | '+title;link=predictionUrl(selector);
  // Only the owner-authorized closed-ballot projection may supply participants.
  // Never publish open/scheduled/draft questions even if a projection is malformed.
  for(const q of p.questions.filter(q=>q.id&&q.status!=='draft'&&!q.is_open&&!q.is_scheduled&&(q.status==='closed'||Date.parse(q.closes_at)<=Date.now()))){
    const rows=p.closedBallots.filter(r=>r.questionId===q.id&&id(r.platoId)&&clean(r.name));
    if(!rows.length)continue;
    lines.push('• '+clean(q.title)+' — '+amount(rows.length)+' رأی');
    for(const r of rows){
      const option=q.spec.options.find(o=>o.id===r.answer);
      const choice=Array.isArray(r.answer)?r.answer.map(amount).join(' – '):option?player(option):'گزینه نامعتبر';
      const official=q.spec.kind==='custom'?r.officialAnswer:q.official_answer;
      const status=official==null?'در انتظار نتیجه رسمی':JSON.stringify(r.answer)===JSON.stringify(official)?'صحیح':'نادرست';
      lines.push(clean(r.name)+id(r.platoId)+' ← '+choice+' · '+status);
    }
  }
  if(!lines.length)return [];
  lines.push('این گزارش به معنی تأیید یا تحویل جایزه نیست.');
 }else if(template==='predictions'||template==='prediction_results'){
  if(!s.title||!p)return [];
  const questions=p.questions.filter(q=>q.status!=='draft'&&(template==='predictions'?(q.is_open||q.is_scheduled):(!q.is_open&&!q.is_scheduled&&q.official_answer!=null)));
  const settings=p.reward?.settings;
  const standings=p.reward?.standings;
  if(!questions.length&&!(template==='prediction_results'&&(settings?.showLeaderboard||standings?.finalPublic)&&standings?.rows.length))return [];
  title=clean(s.title)+' | '+title;link=predictionUrl(selector);
  for(const q of questions){
    const label=kinds[q.spec.kind];
    if(template==='predictions'){
      lines.push('• '+clean(q.title)+' — '+label);
      if(q.is_scheduled&&date(q.opens_at))lines.push('شروع: '+date(q.opens_at));
      else lines.push('ثبت پیش‌بینی باز است');
      lines.push('مهلت: '+date(q.closes_at));
      if(q.spec.options.length)lines.push('گزینه‌ها: '+q.spec.options.map(player).join('، '));
    }else {
      const v=q.official_answer;
      const answer=Array.isArray(v)?v.map(amount).join(' – '):q.spec.options.find(o=>o.id===v);
      if(answer)lines.push('• '+clean(q.title)+' — '+(typeof answer==='string'?answer:player(answer)));
    }
  }
  if(settings?.prizes.length)lines.push('جوایز پیش‌بینی:',...settings.prizes.map(p=>'رتبه '+amount(p.rank)+': '+amount(p.amount)+' '+clean(p.unit)));
  if(settings?.conditions)lines.push('شرایط: '+clean(settings.conditions));
  if(template==='prediction_results'&&(settings?.showLeaderboard||standings?.finalPublic)&&standings?.resolved&&standings.rows.length){
    lines.push(standings.final?'جدول امتیاز نهایی':'جدول امتیاز موقت');
    for(const r of standings.rows)if(r.rank!==null)lines.push(amount(r.rank)+'. '+clean(r.name)+id(r.platoId)+' · '+amount(r.points)+' امتیاز'+(r.tied?' · هم‌امتیاز':''));
    // A standings row is not proof that a prize is approved or delivered.
  }
 }else if(template==='active_ids'){
  const unique=new Map<string,string>();for(const x of s.ids??[])if(id(x)&&!unique.has(x.toLowerCase()))unique.set(x.toLowerCase(),x);
  if(!s.reportCount)return [];
  lines=['تاریخ: '+clean(s.date),'گزارش‌های دریافت‌شده: '+amount(s.reportCount),'تعداد آیدی منحصربه‌فرد: '+amount(unique.size),...Array.from(unique.values()).map(x=>'• '+x)];
 }else if(template==='challenge_daily'||template==='challenge_monthly'){
  const c=s.challenge;if(!c)return [];
  const d=(value:string)=>new Intl.DateTimeFormat('fa-IR-u-ca-persian',{timeZone:'Asia/Tehran',dateStyle:'medium'}).format(new Date(value+'T12:00:00+03:30'));
  lines=[d(c.start)+(c.end!==c.start?' تا '+d(c.end):''),'بازی‌های قطعی: '+amount(c.played),'در انتظار تعیین تکلیف: '+amount(c.pending),'برد اعضا: '+amount(c.memberWins),'برد ادمین‌ها: '+amount(c.adminWins)];
  if(c.matches.length)lines.push('نتایج قطعی:',...c.matches.map(m=>clean(m.game)+' · '+clean(m.member_name)+id(m.member_plato)+' — '+clean(m.admin_name)+id(m.admin_plato)+' · '+clean(m.score)+' · برنده: '+clean(m.winner==='member'?m.member_name:m.admin_name)+' · '+amount(m.points)+' امتیاز'));
  if(c.rank.length)lines.push('جدول ادمین‌ها:',...c.rank.map((r,i)=>amount(i+1)+'. '+clean(r.name)+id(r.plato_id)+' · '+amount(r.wins)+' برد، '+amount(r.losses)+' باخت · تکمیل '+amount(r.completion_rate)+'٪'));
  if(c.prizes.length)lines.push('نشان‌ها و جوایز ثبت‌شده:',...c.prizes.map(r=>clean(r.name)+id(r.plato_id)+' · '+(({bronze:'برنز',silver:'نقره',gold:'طلا',monthly:'برترین ادمین ماه'} as Record<string,string>)[r.kind]??'جایزه')+' · '+amount(r.pip)+' پیپ · '+(r.delivered?'تحویل‌شده':'در انتظار تحویل')));
  link='https://platoland.ir/#admin-challenge-home';
 }else if(template==='club_report'){
  if(!s.club)return [];
  lines=clubLines(s.club);
 }else if(template==='club_activity'){
  lines=['تاریخ گزارش: '+(s.date?new Intl.DateTimeFormat('fa-IR-u-ca-persian',{timeZone:'Asia/Tehran',dateStyle:'medium'}).format(new Date(s.date+'T12:00:00+03:30')):'—'),'اعضای فعال باشگاه: '+amount(s.members),'اعضای دارای فعالیت واجد شرایط امروز: '+amount(s.dailyPlayers),'فعالیت‌های روزانهٔ واجد شرایط امروز: '+amount(s.dailyEvents),'تغییر خالص امتیازهای کسب‌شدهٔ ثبت‌شده امروز: '+amount(s.netPoints)];
 }else if(template==='club_rewards'){
  if(!s.rewards?.length)return [];
  lines=s.rewards.map(r=>'• '+clean(r.name)+' · '+amount(r.points)+' امتیاز'+(r.description?'\n'+clean(r.description):''));
 }else if(template==='news'){
  if(!s.title)return [];
  title=clean(s.title);lines=[clean(s.summary),clean(s.body)];
  if(s.image){try{const url=new URL(s.image,'https://platoland.ir');if(url.protocol==='https:'&&url.hostname==='platoland.ir'&&!url.username&&!url.password&&!url.search&&!url.hash)lines.push('تصویر اطلاعیه: '+url.href)}catch{/* No unverified media URL. */}}
  // Public article link only; no private or third-party media URL forwarding.
 }
 return telegramPages(title,lines,link);
}

