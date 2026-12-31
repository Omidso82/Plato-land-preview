export const WEEKLY_POLL_ID = 'week-1405-10-10';
export const NEXT_WEEKLY_POLL_ID = 'week-1405-10-17';
const pollOptions = new Map([[WEEKLY_POLL_ID, ['carrom','mine','basketball','gin']], [NEXT_WEEKLY_POLL_ID, ['mench','dice','plox','basketball','bowling']]]);
const tokenKey = 'plato-weekly-poll:' + WEEKLY_POLL_ID;
const uuid4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function browserVoteToken(storage, makeUuid) {
  try {
    let token = storage.getItem(tokenKey);
    if (!uuid4.test(token || '')) {
      token = makeUuid();
      if (!uuid4.test(token)) return null;
      storage.setItem(tokenKey, token);
    }
    return storage.getItem(tokenKey) === token ? token : null;
  } catch {
    return null;
  }
}
export function normalizePoll(raw) {
  const expected = raw && pollOptions.get(raw.id);
  const allowed = raw?.id === NEXT_WEEKLY_POLL_ID && raw?.options?.length === 4
    ? expected.filter(id => id !== 'bowling') : expected;
  if (!allowed || !Array.isArray(raw.options) || raw.options.length !== allowed.length ||
      !Number.isSafeInteger(raw.total_votes) || raw.total_votes < 0 ||
      typeof raw.is_open !== 'boolean' || !Number.isFinite(Date.parse(raw.closes_at))) return null;
  const ids = new Set(allowed);
  const exact = raw.options.every(o => o && ids.delete(o.id) && typeof o.label === 'string' &&
    Number.isSafeInteger(o.votes) && o.votes >= 0);
  if (!exact || raw.options.reduce((s,o)=>s+o.votes,0) !== raw.total_votes ||
      (raw.own_option != null && !raw.options.some(o=>o.id===raw.own_option))) return null;
  const max = Math.max(...raw.options.map(o=>o.votes));
  const top = raw.options.filter(o=>o.votes===max);
  return {...raw, winner_id: !raw.is_open && max>0 && top.length===1 && raw.winner_id===top[0].id ? top[0].id : null};
}
export function votePercent(count, total) {
  return total > 0 ? Math.round(count / total * 100) : 0;
}

export function pollDeadlineLabel(closesAt) {
  const date = new Date(closesAt);
  if (!Number.isFinite(date.getTime())) return '';
  const options = {timeZone:'Asia/Tehran', calendar:'persian', numberingSystem:'arabext'};
  const parts = new Intl.DateTimeFormat('fa-IR', {...options, weekday:'long', day:'numeric', month:'long'}).formatToParts(date);
  const get = type => parts.find(part => part.type === type)?.value || '';
  const time = new Intl.DateTimeFormat('fa-IR', {...options, hour:'2-digit', minute:'2-digit', hourCycle:'h23'}).format(date);
  return `${get('weekday')} ${get('day')} ${get('month')}، ساعت ${time} ایران`;
}
