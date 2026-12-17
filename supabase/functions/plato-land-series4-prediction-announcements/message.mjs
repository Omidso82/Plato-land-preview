export const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const clean = value => typeof value === 'string' ? value.replace(/[\u0000-\u0008\u000b-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/g,'').trim() : '';
export function publicCampaign(row, now = Date.now()) {
  if (!row || row.event_key !== 'series4' || row.status !== 'published' || !uuid.test(row.id) ||
      !['champion','match_predictions','custom'].includes(row.campaign_type)) return null;
  const start = row.opens_at ? Date.parse(row.opens_at) : null;
  const end = row.closes_at ? Date.parse(row.closes_at) : null;
  const valid = (start === null || Number.isFinite(start)) && (end === null || Number.isFinite(end));
  return {id:row.id,title:clean(row.title),description:clean(row.description),type:row.campaign_type,
    prize:clean(row.prize_rules?.description),opens_at:row.opens_at,closes_at:row.closes_at,
    available:valid && row.is_open === true && (start === null || now >= start) && (end === null || now < end),
    url:'https://platoland.ir/series4-predictions#campaign-'+row.id};
}
export function tehranDate(value) {
  if (!value || !Number.isFinite(Date.parse(value))) return 'تعیین نشده';
  return new Intl.DateTimeFormat('fa-IR-u-ca-persian',{timeZone:'Asia/Tehran',year:'numeric',month:'long',day:'numeric',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).format(new Date(value));
}
export function buildMessage(campaigns) {
  if (!Array.isArray(campaigns) || !campaigns.length || campaigns.some(c=>!c || !c.available)) throw Error('مهلت شرکت در یک یا چند پیش‌بینی باز نیست.');
  const labels = {champion:'پیش‌بینی قهرمانی',match_predictions:'پیش‌بینی بازی‌ها',custom:'پیش‌بینی دلخواه'};
  const sections = campaigns.map(c=>[
    '🔮 '+c.title, labels[c.type], c.description, '🎁 جایزه: '+(c.prize || 'اعلام نشده'),
    '⏰ مهلت شرکت به وقت تهران: '+tehranDate(c.closes_at),
    '🔗 شرکت در پیش‌بینی: '+c.url
  ].filter(Boolean).join('\n'));
  const message = 'PLATO LAND | سری چهارم تخته‌نرد\n\n'+sections.join('\n\n────────\n\n')+'\n\nبازی، رقابت، قهرمانی';
  if (message.length > 4096) throw Error('متن از حد مجاز تلگرام طولانی‌تر است. تعداد انتخاب‌ها را کاهش دهید.');
  return message;
}
