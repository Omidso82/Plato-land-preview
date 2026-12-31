/** R26-C: navigation only. Server-side authority remains with the existing RPC/RLS. */
export type AdminCardId = "tournaments"|"players"|"rewards"|"prize-center"|"predictions"|"telegram"|"games"|"news"|"content"|"users"|"pages"|"analytics"|"tools"|"health"|"audit";
export type AdminCard={id:AdminCardId;title:string;description:string;sections:readonly (readonly [string,string])[]};
export const adminCardGroups: readonly {title:string;cards:readonly AdminCard[]}[] = [
  { title: 'مسابقات و بازیکنان', cards: [
    { id: 'tournaments', title: 'مدیریت مسابقات', description: 'مسابقات جدید، ثبت‌نام، مراحل و سوابق', sections: [['tournaments','مدیریت مسابقات'],['requests','ثبت‌نام و بازیکنان قدیمی'],['schedule','زمان‌بندی قدیمی'],['results','قرعه و نتایج قدیمی']] },
    { id: 'players', title: 'بانک بازیکنان', description: 'بازیکنان، آیدی‌های فعال و محرومیت‌ها', sections: [['players','بانک و سوابق بازیکنان']] },
    { id: 'rewards', title: 'باشگاه بازیکنان', description: 'اعضا، امتیاز، جوایز و بودجه', sections: [['rewards','باشگاه بازیکنان']] },
    { id: 'prize-center', title: 'مرکز مدیریت جوایز', description: 'درخواست‌های جایزه، گردونه و تحویل', sections: [['prize-center','مرکز مدیریت جوایز']] },
    { id: 'predictions', title: 'مرکز پیش‌بینی', description: 'کمپین‌ها، پاسخ‌ها و نتایج', sections: [['predictions','مدیریت پیش‌بینی']] },
    { id: 'telegram', title: 'مرکز تلگرام', description: 'پیش‌نمایش، گزارش و تاریخچه ارسال', sections: [['telegram','گزارش‌ها و اعلان‌ها']] },
    { id: 'games', title: 'مدیریت بازی‌ها', description: 'کاتالوگ و وضعیت نمایش بازی‌ها', sections: [['games','کاتالوگ بازی‌ها']] },
  ]},
  { title: 'مدیریت وب‌سایت', cards: [
    { id: 'news', title: 'اخبار و اطلاعیه‌ها', description: 'ایجاد، زمان‌بندی و آرشیو اخبار', sections: [['news','اخبار و اطلاعیه‌ها']] },
    { id: 'content', title: 'محتوا و رسانه', description: 'ویدیو، تصاویر و پوسترها', sections: [['content','محتوا و رسانه']] },
    { id: 'users', title: 'کاربران و دسترسی‌ها', description: 'حساب‌ها، مدیران و مجوز اپراتورها', sections: [['users','کاربران و اپراتورها'],['managers','مدیران اختصاصی مسابقه']] },
    { id: 'pages', title: 'مدیریت صفحات سایت', description: 'ویرایش و تاریخچه صفحات ثابت', sections: [['pages','درباره ما و راهنما']] },
  ]},
  { title: 'کنترل و پشتیبانی', cards: [
    { id: 'analytics', title: 'آمار و گزارش‌ها', description: 'بازدیدها و خروجی اطلاعات مجاز', sections: [['analytics','آمار بازدید'],['exports','خروجی اطلاعات']] },
    { id: 'tools', title: 'ابزارهای مدیریتی', description: 'Scanner، لینک دعوت و عملیات گروهی', sections: [['tools','ابزارها و Scanner'],['bulk','عملیات گروهی'],['workspace','یادداشت‌ها و وظایف'],['help','راهنمای پنل']] },
    { id: 'health', title: 'سلامت و نگه‌داری سایت', description: 'اتصال سرویس‌ها و حالت تعمیرات', sections: [['health','سلامت سایت'],['maintenance','حالت تعمیرات']] },
    { id: 'audit', title: 'سوابق مدیریتی', description: 'مشاهدهٔ رویدادهای ثبت‌شده', sections: [['audit','تاریخچهٔ مدیریت']] },
  ]},
] as const;
export type AdminRole = 'owner'|'manager'|'denied';
export const adminCards: readonly AdminCard[] = adminCardGroups.flatMap(group=>Array.from(group.cards) as AdminCard[]);
export const ownerSections = ['overview','temporary',...adminCards.flatMap(card=>Array.from(card.sections).map(section=>section[0]))] as readonly string[];
export const managerSections = ['requests','schedule','results'] as const;
export function adminRole(authenticated:boolean,roleLoading:boolean,role:string):AdminRole {
  if(!authenticated||roleLoading)return 'denied';
  return role==='مالک کل'?'owner':role==='مدیر مسابقات'?'manager':'denied';
}
export function canOpenAdminSection(role:AdminRole,section:string):boolean {
  return role==='owner'?ownerSections.includes(section):role==='manager'?(managerSections as readonly string[]).includes(section):false;
}
export function cardForSection(section:string):AdminCard|undefined {
  return adminCards.find(card=>Array.from(card.sections).some(item=>item[0]===section));
}
export function adminSectionLabel(section:string):string {
  const card=cardForSection(section);
  return card?(Array.from(card.sections).find(item=>item[0]===section)?.[1]??card.title):section==='temporary'?'مسیر پشتیبان موقت':'مدیریت';
}
