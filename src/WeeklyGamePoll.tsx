import { useEffect, useRef, useState } from 'react';
import { supabase } from './supabase';
import {readWithDeadline} from './readPerformance';
import { browserVoteToken, normalizePoll, votePercent, pollDeadlineLabel } from './weeklyGamePollModel.mjs';
import './weekly-game-poll.css';

type Choice = { id: string; label: string; votes: number };
type Poll = {
  id: string; title: string; event_label: string; prize_label: string; closes_at: string;
  is_open: boolean; total_votes: number; options: Choice[]; own_option: string | null; winner_id: string | null;
};
function getToken() {
  try { return browserVoteToken(window.localStorage, () => window.crypto.randomUUID()); }
  catch { return null; }
}
const number = (n: number) => n.toLocaleString('fa-IR');
export default function WeeklyGamePoll({compact=false}:{compact?:boolean}={}) {
  const enabled = typeof window !== 'undefined' && window.location.hostname === 'platoland.ir';
  const [token, setToken] = useState<string | null>(null);
  const [poll, setPoll] = useState<Poll | null>(null);
  const [selected, setSelected] = useState('');
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const submitting = useRef(false);
  const epoch = useRef(0);

  useEffect(() => { if(enabled) setToken(getToken()); }, [enabled]);
  useEffect(() => {
    if (!enabled || !supabase) return;
    let live = true;
    const client = supabase;
    const refresh = async () => {
      if (submitting.current || document.visibilityState === 'hidden') return;
      const request = ++epoch.current;
      try {
        const { data, error } = await readWithDeadline(signal=>client.rpc('weekly_game_poll_get', { p_browser_token: token }).abortSignal(signal));
        if (live && request===epoch.current && !submitting.current && !error) {
          setPoll(normalizePoll(data) as Poll | null);
        }
      } catch { /* Preserve last confirmed state on transient network failures. */ }
    };
    void refresh();
    const timer = window.setInterval(refresh, 30000);
    window.addEventListener('focus', refresh);
    document.addEventListener('visibilitychange', refresh);
    return () => { live=false; clearInterval(timer); window.removeEventListener('focus',refresh); document.removeEventListener('visibilitychange',refresh); };
  }, [enabled, token]);

  useEffect(() => { setSelected(''); setMessage(''); }, [poll?.id]);

  async function submit() {
    if (!supabase || !poll?.is_open || !selected || !token || poll.own_option || submitting.current) return;
    submitting.current = true;
    ++epoch.current;
    setBusy(true); setMessage('');
    try {
      const { data, error } = await supabase.rpc('weekly_game_poll_vote', {
        p_poll_id: poll.id, p_option_id: selected, p_browser_token: token
      });
      const confirmed = !error ? normalizePoll(data) as Poll | null : null;
      if (confirmed?.own_option) {
        setPoll(confirmed);
        setMessage(confirmed.own_option===selected ? 'رأی شما ثبت شد.' : 'رأی قبلی این مرورگر قبلاً ثبت شده است.');
      } else {
        const result = await readWithDeadline(signal=>supabase!.rpc('weekly_game_poll_get', { p_browser_token: token }).abortSignal(signal));
        const current = !result.error ? normalizePoll(result.data) as Poll | null : null;
        if(current) setPoll(current);
        setMessage(current?.own_option ? 'رأی شما ثبت شده است.' : current && !current.is_open ? 'مهلت رأی‌گیری پایان یافته است.' : 'رأی تأیید نشد. دوباره تلاش کنید.');
      }
    } catch { setMessage('ارتباط برقرار نشد. دوباره تلاش کنید.'); }
    finally { submitting.current=false; setBusy(false); }
  }
  if (!enabled || !poll) return null;
  const winner = poll.options.find(o=>o.id===poll.winner_id);
  const disabled = busy || !poll.is_open || Boolean(poll.own_option) || !token;
  const content=<section className="weekly-game-poll" dir="rtl" aria-labelledby="weekly-game-poll-title">
    <div className="weekly-poll-head"><div>
      <h2 id="weekly-game-poll-title">{poll.id==='week-1405-10-10' ? 'تور حذفی بعدی را شما انتخاب کنید' : poll.title}</h2>
      <p>{poll.event_label}</p>
    </div><span className="weekly-poll-prize">{poll.prize_label}</span></div>
    <p className="weekly-poll-deadline">{poll.is_open ? 'رأی‌گیری آزاد تا ' + pollDeadlineLabel(poll.closes_at) : 'رأی‌گیری پایان یافت'}</p>
    <fieldset className="weekly-poll-options" disabled={disabled}>
      <legend>{poll.is_open&&!poll.own_option ? 'بازی مورد علاقه‌ات را انتخاب کن' : 'نتایج رأی‌گیری'}</legend>
      {poll.options.map(o => <label key={o.id} className={'weekly-poll-option'+((poll.own_option||selected)===o.id?' chosen':'')}>
        <div className="weekly-poll-option-line">
          <span className="weekly-poll-choice"><input type="radio" name="weekly-game-poll" value={o.id} checked={(poll.own_option||selected)===o.id} onChange={()=>setSelected(o.id)}/><strong>{o.label}</strong></span>
          <span>{number(o.votes)} رأی · {number(votePercent(o.votes,poll.total_votes))}٪</span>
        </div><div className="weekly-poll-track" aria-hidden="true"><div style={{width:votePercent(o.votes,poll.total_votes)+'%'}}/></div>
      </label>)}
    </fieldset>
    <div className="weekly-poll-footer">
      <span>{number(poll.total_votes)} رأی ثبت‌شده</span>
      {poll.is_open&&!poll.own_option&&<button type="button" className="gold-button" disabled={disabled||!selected} onClick={()=>void submit()}>{busy?'در حال ثبت…':'ثبت رأی'}</button>}
    </div>
    {poll.is_open&&!poll.own_option&&!token&&<p className="weekly-poll-note">برای ثبت رأی، ذخیره‌سازی محلی مرورگر باید فعال باشد.</p>}
    {poll.own_option&&<p className="weekly-poll-note">رأی این مرورگر: {poll.options.find(o=>o.id===poll.own_option)?.label}</p>}
    {!poll.is_open&&<p className="weekly-poll-winner">{winner?'بازی منتخب: '+winner.label:poll.total_votes===0?'هیچ رأیی ثبت نشده است؛ انتخاب با مدیریت.':'آرای اول برابر است؛ تعیین بازی با مدیریت.'}</p>}
    {message&&<p role="status" className="weekly-poll-note">{message}</p>}
  </section>;
  return compact?<details className="arena-disclosure"><summary>نظرسنجی بازی‌ها <span>{poll.is_open?'رأی‌گیری باز':'نتایج'} · {number(poll.total_votes)} رأی</span></summary>{content}</details>:content;
}
