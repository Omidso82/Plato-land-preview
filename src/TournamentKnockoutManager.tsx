import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { supabase } from './supabase';
import { RefreshCw, RotateCcw, Shuffle, ShieldCheck, Trophy } from 'lucide-react';
import { knockoutRankings, type KnockoutPlan, type KnockoutSlot } from './tournamentKnockout';
import './tournamentKnockout.css';

type Entrant = { registration_id: string; display_name: string; plato_id: string };
type Slot = Entrant | { source_match: string; source_outcome?: 'winner' | 'loser' };
type Match = {
  key: string; round: number; stage: string; slot_one: Slot; slot_two: Slot;
  score_one: number | null; score_two: number | null; winner_registration_id: string | null;
};
type Draw = { entrant_count: number; main_round_size: number; preliminary_count: number; bye_count: number; bye_entrants: Entrant[]; matches: Match[] };
type Tournament = { id: string; title: string; game_type: string; status: string; registration_open: boolean; registration_ends_at: string | null; starts_at: string | null };
type ResetAudit = { reset_at: string; draw_revision: number; draw_locked_at: string; entrant_count: number; registration_was_open: boolean; registration_starts_at: string | null; registration_ends_at: string | null };
type Snapshot = { eligible_count: number; locked: boolean; revision?: number; locked_at?: string; draw: Draw | null; can_reset_draw?: boolean; can_reset_test_draw?: boolean; can_restore_test_draw?: boolean; test_reset_archive_id?: string | null; reset_history?: ResetAudit[]; result_history?: Array<{ match_key: string; previous_result: { score_one: number; score_two: number } | null; new_result: { score_one: number; score_two: number }; reason: string; created_at: string }> };
const R19_TEST_TOURNAMENT_ID = 'd0c00d7d-c544-42d7-9bc6-a49163f3d430';
const stageNames: Record<string, string> = { preliminary: 'مقدماتی', R128: 'مرحلهٔ ۱۲۸ نفره', R64: 'مرحلهٔ ۶۴ نفره', R32: 'مرحلهٔ ۳۲ نفره', R16: 'یک‌هشتم نهایی', R8: 'یک‌چهارم نهایی', R4: 'نیمه‌نهایی', final: 'فینال', third_place: 'رده‌بندی' };
function participant(slot: Slot, matches: Match[], depth = 0): Entrant | null {
  if ('registration_id' in slot) return slot;
  if (depth > matches.length) return null;
  const source = matches.find(match => match.key === slot.source_match);
  if (!source?.winner_registration_id) return null;
  const resolved = [source.slot_one, source.slot_two].map(candidate => participant(candidate, matches, depth + 1));
  return resolved.find(value => slot.source_outcome==='loser'
    ? !!value && value.registration_id!==source.winner_registration_id
    : value?.registration_id===source.winner_registration_id) || null;
}
function showPlayer(value: Entrant | null) { return value ? `${value.display_name} · ${value.plato_id}` : 'در انتظار صعود'; }
function isMench(tournament?: Tournament) { const game=(tournament?.game_type||'').trim().toLowerCase(); return game.includes('منچ')||/mench|ludo/.test(game); }
function winningScore(match: Match, tournament?: Tournament) { return isMench(tournament) ? (match.stage==='final'||match.stage==='third_place' ? 4 : 2) : 999; }
function closed(tournament: Tournament | undefined) {
  if (!tournament) return false;
  const now = Date.now();
  // Match the create-draw RPC: the start time alone does not close registration.
  return !tournament.registration_open || (!!tournament.registration_ends_at && Date.parse(tournament.registration_ends_at) <= now);
}
function stageLabel(stage: string) { return stageNames[stage] || `مرحلهٔ ${stage.slice(1)} نفره`; }

export default function TournamentKnockoutManager({ active = true, registrationRevision = '' }: { active?: boolean; registrationRevision?: string }) {
  const refreshSequence = useRef(0);
  const snapshotSequence = useRef(0);
  const [tournaments, setTournaments] = useState<Tournament[]>([]);
  const [selectedId, setSelectedId] = useState('');
  const [snapshot, setSnapshot] = useState<Snapshot | null>(null);
  const [drafts, setDrafts] = useState<Record<string, { one: string; two: string; reason: string }>>({});
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState('');
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const selected = tournaments.find(item => item.id === selectedId);
  const matches = snapshot?.draw?.matches || [];
  const groupedMatches = useMemo(() => {
    const grouped = new Map<string, Match[]>();
    for (const match of matches) grouped.set(match.stage, [...(grouped.get(match.stage) || []), match]);
    return [...grouped.entries()];
  }, [matches]);
  const rankings = useMemo(() => {
    if (!snapshot?.draw) return [];
    const asSlot = (slot: Slot): KnockoutSlot => 'registration_id' in slot
      ? { kind: 'entrant', entrant: { registrationId: slot.registration_id, displayName: slot.display_name, platoId: slot.plato_id } }
      : slot.source_outcome==='loser' ? { kind: 'loser', matchId: slot.source_match } : { kind: 'winner', matchId: slot.source_match };
    const plan: KnockoutPlan = {
      entrantCount: snapshot.draw.entrant_count,
      mainRoundSize: snapshot.draw.main_round_size,
      preliminaryCount: snapshot.draw.preliminary_count,
      byeCount: snapshot.draw.bye_count,
      byeEntrants: snapshot.draw.bye_entrants.map(player => ({ registrationId: player.registration_id, displayName: player.display_name, platoId: player.plato_id })),
      matches: matches.map(match => ({
        id: match.key, round: match.round, stage: match.stage, slotOne: asSlot(match.slot_one), slotTwo: asSlot(match.slot_two),
        scoreOne: match.score_one, scoreTwo: match.score_two, winnerRegistrationId: match.winner_registration_id,
      })),
    };
    return knockoutRankings(plan);
  }, [matches, snapshot]);

  const loadTournaments = useCallback(async (): Promise<Tournament[] | null> => {
    const sequence = refreshSequence.current;
    if (!supabase) { setTournaments([]); setSelectedId(''); setSnapshot(null); setError('اتصال پایگاه داده برقرار نیست.'); setLoading(false); return null; }
    setLoading(true); setError('');
    try {
      const { data, error: queryError } = await supabase.from('tournaments')
        .select('id,title,game_type,status,registration_open,registration_ends_at,starts_at')
        .in('status', ['published', 'ongoing', 'completed']).order('created_at', { ascending: false });
      if (sequence !== refreshSequence.current) return null;
      if (queryError) throw queryError;
      const rows = (data || []) as Tournament[];
      setTournaments(rows);
      if (!selectedId && rows.length) setSelectedId(rows[0].id);
      if (selectedId && !rows.some(item => item.id === selectedId)) setSelectedId(rows[0]?.id || '');
      return rows;
    } catch (reason: any) {
      if (sequence !== refreshSequence.current) return null;
      setTournaments([]); setSelectedId(''); setSnapshot(null);
      setError(reason?.message || 'دریافت مسابقات ناموفق بود.');
      return null;
    } finally { if (sequence === refreshSequence.current) setLoading(false); }
  }, [selectedId]);

  const loadSnapshot = useCallback(async (tournamentId = selectedId) => {
    if (!supabase || !tournamentId) { setSnapshot(null); return; }
    const sequence = ++snapshotSequence.current;
    setBusy('load'); setError('');
    try {
      const { data, error: queryError } = await supabase.rpc('tournament_knockout_admin_snapshot', { p_tournament_id: tournamentId });
      if (sequence !== snapshotSequence.current) return;
      if (queryError) throw queryError;
      let next = data as Snapshot;
      if (tournamentId === R19_TEST_TOURNAMENT_ID) {
        const { data: resetStatus, error: statusError } = await supabase.rpc('tournament_knockout_test_reset_status', { p_tournament_id: tournamentId });
        if (sequence !== snapshotSequence.current) return;
        if (statusError) throw statusError;
        next = { ...next, ...(resetStatus as Pick<Snapshot, 'can_reset_test_draw' | 'can_restore_test_draw' | 'test_reset_archive_id'>) };
      }
      setSnapshot(next);
      const nextMatches = next?.draw?.matches || [];
      setDrafts(Object.fromEntries(nextMatches.map(match => [match.key, {
        one: match.score_one === null ? '' : String(match.score_one),
        two: match.score_two === null ? '' : String(match.score_two), reason: '',
      }])));
    } catch (reason: any) { if (sequence === snapshotSequence.current) { setSnapshot(null); setError(reason?.message || 'دریافت قرعهٔ حذفی ناموفق بود.'); } }
    finally { if (sequence === snapshotSequence.current) setBusy(''); }
  }, [selectedId]);

  const refreshManagerState = useCallback(async () => {
    const sequence = ++refreshSequence.current;
    setBusy('load');
    const rows = await loadTournaments();
    if (sequence !== refreshSequence.current) return;
    if (!rows) { setBusy(''); return; }
    const tournamentId = rows.some(item => item.id === selectedId) ? selectedId : (rows[0]?.id || '');
    if (tournamentId !== selectedId) setSelectedId(tournamentId);
    if (!tournamentId) { setSnapshot(null); setBusy(''); return; }
    await loadSnapshot(tournamentId);
  }, [loadTournaments, loadSnapshot, selectedId]);

  // The owner sections stay mounted while hidden. Re-read on entry and after
  // the tournament editor saves, even when the results section was visited before.
  useEffect(() => {
    if (!active) return;
    const refresh = () => { void refreshManagerState(); };
    const onVisibility = () => { if (document.visibilityState === 'visible') refresh(); };
    refresh();
    window.addEventListener('focus', refresh);
    document.addEventListener('visibilitychange', onVisibility);
    return () => {
      ++refreshSequence.current;
      ++snapshotSequence.current;
      window.removeEventListener('focus', refresh);
      document.removeEventListener('visibilitychange', onVisibility);
    };
  }, [active, registrationRevision, refreshManagerState]);

  async function createDraw() {
    if (!supabase || !selected) return;
    if (!closed(selected)) { setError('قرعه‌کشی پس از بسته‌شدن ثبت‌نام مجاز است.'); return; }
    if (!window.confirm(`برای «${selected.title}» یک قرعهٔ تصادفی از همهٔ بازیکنان تأییدشده بساز و قفل کن؟ فقط مالک می‌تواند پیش از شروع رسمی و در نبود هرگونه نتیجه، قرعه را با تأیید صریح پاک و ثبت‌نام را باز کند.`)) return;
    setBusy('draw'); setError(''); setNotice('');
    try {
      const { error: drawError } = await supabase.rpc('tournament_knockout_create_draw', { p_tournament_id: selectedId });
      if (drawError) throw drawError;
      await loadSnapshot(); setNotice('قرعه با موفقیت ایجاد و قفل شد.');
    } catch (reason: any) { setError(reason?.message || 'ساخت قرعه ناموفق بود.'); }
    finally { setBusy(''); }
  }

  async function resetR19TestDraw() {
    if (!supabase || selectedId !== R19_TEST_TOURNAMENT_ID || !snapshot?.can_reset_test_draw) return;
    const confirmation = 'R19_RESET_TEST_DRAW_d0c00d7d-c544-42d7-9bc6-a49163f3d430';
    if (window.prompt(`برای آرشیو خصوصی و بازنشانی فقط قرعهٔ آزمایشی «${selected?.title}»، این عبارت را دقیقاً وارد کن:\n${confirmation}`) !== confirmation) return;
    setBusy('reset'); setError(''); setNotice('');
    try {
      const { data, error: resetError } = await supabase.rpc('tournament_knockout_reset_test_draw', {
        p_tournament_id: R19_TEST_TOURNAMENT_ID, p_confirmation: confirmation,
      });
      if (resetError) throw resetError;
      await loadSnapshot(R19_TEST_TOURNAMENT_ID);
      setNotice(`فقط قرعه و سابقهٔ آزمایشی در آرشیو خصوصی ثبت شد؛ ${data?.history_rows_archived ?? 0} ردیف تاریخچه حفظ شد. ثبت‌نام و تنظیمات تغییر نکردند.`);
    } catch (reason: any) { setError(reason?.message || 'آرشیو و بازنشانی قرعهٔ آزمایشی ناموفق بود.'); }
    finally { setBusy(''); }
  }

  async function restoreR19TestDraw() {
    if (!supabase || selectedId !== R19_TEST_TOURNAMENT_ID || !snapshot?.can_restore_test_draw) return;
    const confirmation = 'R19_RESTORE_TEST_DRAW_d0c00d7d-c544-42d7-9bc6-a49163f3d430';
    if (window.prompt(`برای بازیابی دقیق قرعهٔ آرشیوشدهٔ آزمایشی «${selected?.title}»، این عبارت را دقیقاً وارد کن:\n${confirmation}`) !== confirmation) return;
    setBusy('restore'); setError(''); setNotice('');
    try {
      const { data, error: restoreError } = await supabase.rpc('tournament_knockout_restore_test_draw', {
        p_tournament_id: R19_TEST_TOURNAMENT_ID, p_confirmation: confirmation,
      });
      if (restoreError) throw restoreError;
      await loadSnapshot(R19_TEST_TOURNAMENT_ID);
      setNotice(`قرعهٔ آزمایشی از آرشیو بازیابی شد؛ ${data?.history_rows_restored ?? 0} ردیف تاریخچه بازگردانده شد.`);
    } catch (reason: any) { setError(reason?.message || 'بازیابی قرعهٔ آرشیوشدهٔ آزمایشی ناموفق بود.'); }
    finally { setBusy(''); }
  }

  async function resetDraw() {
    if (!supabase || !selected || !snapshot?.can_reset_draw || !isMench(selected)) return;
    if (!window.confirm(`قرعهٔ «${selected.title}» پاک شود و ثبت‌نام دوباره باز شود؟ فقط پیش از شروع رسمی و وقتی هیچ نتیجه یا سابقهٔ نتیجه ثبت نشده باشد. ثبت‌نام‌های قبلی و اطلاعات بازیکنان حفظ می‌شوند و این کار در سابقه ثبت خواهد شد.`)) return;
    setBusy('reset'); setError(''); setNotice('');
    try {
      const { data, error: resetError } = await supabase.rpc('tournament_knockout_reset_draw', {
        p_tournament_id: selectedId,
        p_confirmation: 'RESET_DRAW_AND_REOPEN_REGISTRATION',
      });
      if (resetError) throw resetError;
      await loadSnapshot();
      await loadTournaments();
      const resetAt = data?.reset_at ? new Date(data.reset_at).toLocaleString('fa-IR') : '';
      setNotice(`قرعه پاک شد و ثبت‌نام دوباره باز شد.${resetAt ? ` زمان ثبت سابقه: ${resetAt}` : ''}`);
    } catch (reason: any) { setError(reason?.message || 'پاک‌کردن قرعه و بازگشایی ثبت‌نام ناموفق بود.'); }
    finally { setBusy(''); }
  }

  async function saveResult(match: Match) {
    if (!supabase) return;
    const draft = drafts[match.key];
    const one = Number(draft?.one), two = Number(draft?.two);
    if (!draft || draft.one.trim() === '' || draft.two.trim() === '' || !Number.isInteger(one) || !Number.isInteger(two) || one < 0 || two < 0 || one === two) {
      setError('برای هر دو بازیکن امتیاز صحیح و متفاوت وارد کن.'); return;
    }
    if (isMench(selected)) {
      const target=winningScore(match,selected);
      if (Math.max(one,two)!==target || Math.min(one,two)>=target) { setError(`برنده باید دقیقاً ${target} امتیاز بگیرد و امتیاز حریف کمتر از ${target} باشد.`); return; }
    }
    if (!participant(match.slot_one, matches) || !participant(match.slot_two, matches)) { setError('این مسابقه هنوز دو بازیکن صعودکرده ندارد.'); return; }
    if (match.winner_registration_id && draft.reason.trim().length < 5) { setError('برای اصلاح نتیجه دلیل حداقل پنج‌حرفی وارد کن.'); return; }
    setBusy(match.key); setError(''); setNotice('');
    try {
      const { error: saveError } = await supabase.rpc('tournament_knockout_save_result', {
        p_tournament_id: selectedId, p_match_key: match.key, p_score_one: one, p_score_two: two, p_reason: draft.reason.trim(),
      });
      if (saveError) throw saveError;
      await loadSnapshot(); setNotice('نتیجه ذخیره شد و برنده به‌طور خودکار به مرحلهٔ بعد منتقل شد.');
    } catch (reason: any) { setError(reason?.message || 'ذخیرهٔ نتیجه ناموفق بود.'); }
    finally { setBusy(''); }
  }

  return <section className="panel tournament-knockout-manager" dir="rtl" aria-labelledby="general-knockout-title">
    <div className="admin-toolbar"><div><span className="section-kicker">سیستم عمومی مرحلهٔ حذفی</span><h2 id="general-knockout-title">قرعه، نتایج و صعود</h2><p>فقط بازیکنان انفرادی تأییدشده وارد قرعه می‌شوند؛ پس از قفل‌شدن، فقط مالک می‌تواند پیش از شروع رسمی و بدون نتیجه آن را با تأیید صریح پاک کند. برندگان به‌صورت خودکار صعود می‌کنند.</p>{isMench(selected)&&<p>قانون منچ: بازی‌های عادی ۲ امتیازی، فینال و رده‌بندی ۴ امتیازی.</p>}</div><Trophy size={23}/></div>
    {loading ? <p role="status">در حال دریافت فهرست مسابقات…</p> : tournaments.length === 0 ? <p className="empty-state">مسابقهٔ منتشرشده‌ای برای مدیریت حذفی پیدا نشد.</p> : <div className="admin-toolbar operations-toolbar"><label>انتخاب مسابقه<select value={selectedId} onChange={event => { setSnapshot(null); setSelectedId(event.target.value); }}>{tournaments.map(tournament => <option key={tournament.id} value={tournament.id}>{tournament.title}</option>)}</select></label><button className="outline-button" type="button" onClick={() => void refreshManagerState()} disabled={busy !== ''}><RefreshCw size={15}/> به‌روزرسانی</button></div>}
    {error && <p className="auth-inline-error" role="alert">{error}</p>}{notice && <p role="status" className="info-note">{notice}</p>}
    {selectedId === R19_TEST_TOURNAMENT_ID && snapshot?.can_restore_test_draw && <div className="knockout-draw-start knockout-reset-action">
      <button type="button" className="outline-button" disabled={busy !== ''} onClick={() => void restoreR19TestDraw()}><RotateCcw size={15}/> بازیابی قرعهٔ آزمایشی از آرشیو خصوصی</button>
    </div>}
    {snapshot && !snapshot.locked && <div className="knockout-draw-start"><p><ShieldCheck size={16}/> {snapshot.eligible_count} بازیکن انفرادی تأییدشده در قرعهٔ احتمالی شرکت می‌کنند.</p><button className="gold-button" type="button" onClick={() => void createDraw()} disabled={!closed(selected) || busy !== '' || snapshot.eligible_count < 2}><Shuffle size={16}/>{closed(selected) ? 'ساخت و قفل قرعهٔ تصادفی' : 'پس از بسته‌شدن ثبت‌نام فعال می‌شود'}</button></div>}
    {snapshot?.reset_history && snapshot.reset_history.length > 0 && <details className="knockout-match-history">
      <summary>سابقهٔ پاک‌کردن قرعه ({snapshot.reset_history.length})</summary>
      <ul>{snapshot.reset_history.map((item, index) => <li key={item.reset_at + '-' + index}>
        {new Date(item.reset_at).toLocaleString('fa-IR')} · {item.entrant_count} بازیکن · نسخهٔ قرعه {item.draw_revision} · ثبت‌نام دوباره باز شد
      </li>)}</ul>
    </details>}
    {snapshot?.locked && snapshot.draw && <>
      <div className="knockout-draw-summary"><strong>قرعه قفل شده</strong><span>{snapshot.draw.entrant_count} بازیکن · {snapshot.draw.preliminary_count} مسابقهٔ مقدماتی · {snapshot.draw.bye_count} BYE · مرحلهٔ اصلی {snapshot.draw.main_round_size} نفره</span><small>قفل: {snapshot.locked_at ? new Date(snapshot.locked_at).toLocaleString('fa-IR') : 'ثبت‌شده'} · نسخه {snapshot.revision}</small></div>
      {isMench(selected) && selectedId === R19_TEST_TOURNAMENT_ID ? <div className="knockout-draw-start knockout-reset-action">
        {snapshot.can_reset_test_draw && <button type="button" className="outline-button" disabled={busy !== ''} onClick={() => void resetR19TestDraw()}>
          <RotateCcw size={15}/> آرشیو و بازنشانی قرعهٔ آزمایشی
        </button>}
        {!snapshot.can_reset_test_draw && <small>بازنشانی فقط برای مالک و فقط وقتی تمام شروط ایمنی قرعهٔ آزمایشی برقرار باشد فعال می‌شود.</small>}
      </div> : isMench(selected) && <div className="knockout-draw-start knockout-reset-action">
        <button type="button" className="outline-button" disabled={!snapshot.can_reset_draw || busy !== ''} title={snapshot.can_reset_draw ? undefined : 'فقط مالک می‌تواند پیش از زمان شروع رسمی و پیش از ثبت هر نتیجه، قرعه را پاک کند.'} onClick={() => void resetDraw()}>
          <RotateCcw size={15}/> پاک‌کردن قرعه و بازگشایی ثبت‌نام
        </button>
        {!snapshot.can_reset_draw && <small>این عملیات فقط با دسترسی مالک، پیش از شروع رسمی و در نبود نتیجه یا سابقهٔ نتیجه فعال است.</small>}
      </div>}
      {snapshot.draw.bye_entrants.length > 0 && <details className="knockout-byes"><summary>{snapshot.draw.bye_entrants.length} بازیکن با BYE مستقیم وارد مرحلهٔ اصلی شدند</summary><ul>{snapshot.draw.bye_entrants.map(player => <li key={player.registration_id}>{showPlayer(player)}</li>)}</ul></details>}
      {groupedMatches.map(([stage, stageMatches]) => <section key={stage} className="knockout-admin-round"><h3>{stageLabel(stage)}</h3><div className="knockout-admin-grid">{stageMatches.map(match => {
        const one = participant(match.slot_one, matches), two = participant(match.slot_two, matches), draft = drafts[match.key] || { one: '', two: '', reason: '' };
        const corrections = (snapshot.result_history || []).filter(item => item.match_key === match.key && item.previous_result);
        return <article className="knockout-admin-match" key={match.key}><h4>{match.key}</h4><p><strong>{showPlayer(one)}</strong><span>{match.score_one ?? '—'}</span></p><p><strong>{showPlayer(two)}</strong><span>{match.score_two ?? '—'}</span></p>
          {match.winner_registration_id && <small>برنده: {showPlayer([one, two].find(player => player?.registration_id === match.winner_registration_id) || null)}</small>}
          {one && two && <div className="knockout-result-editor"><div><input aria-label={`امتیاز ${one.plato_id} در ${match.key}`} inputMode="numeric" type="number" min="0" max={winningScore(match,selected)} value={draft.one} onChange={event => setDrafts(old => ({ ...old, [match.key]: { ...draft, one: event.target.value } }))}/><input aria-label={`امتیاز ${two.plato_id} در ${match.key}`} inputMode="numeric" type="number" min="0" max={winningScore(match,selected)} value={draft.two} onChange={event => setDrafts(old => ({ ...old, [match.key]: { ...draft, two: event.target.value } }))}/></div>
            {match.winner_registration_id && <input aria-label={`دلیل اصلاح ${match.key}`} value={draft.reason} onChange={event => setDrafts(old => ({ ...old, [match.key]: { ...draft, reason: event.target.value } }))} placeholder="دلیل اصلاح نتیجه"/>}
            <button type="button" className="outline-button" disabled={busy !== ''} onClick={() => void saveResult(match)}>{busy === match.key ? 'در حال ذخیره…' : match.winner_registration_id ? 'اصلاح نتیجه' : 'ثبت نتیجه'}</button>
          </div>}
          {corrections.length > 0 && <details className="knockout-match-history"><summary>{corrections.length} سابقهٔ اصلاح</summary><ul>{corrections.map((item, index) => <li key={`${item.created_at}-${index}`}>{item.previous_result?.score_one}–{item.previous_result?.score_two} ← {item.new_result.score_one}–{item.new_result.score_two} · {item.reason}</li>)}</ul></details>}
        </article>;
      })}</div></section>)}
      <section className="knockout-rankings"><h3>رتبه‌بندی نهایی</h3>{rankings.length ? <ol>{rankings.map(group => <li key={group.placement}><strong>رتبهٔ {group.placement}</strong><span>{group.entrants.map(player => `${player.displayName} · ${player.platoId}`).join('، ')}</span></li>)}</ol> : <p>پس از تکمیل فینال، رتبه‌بندی نهایی اینجا نمایش داده می‌شود.</p>}</section>
    </>}
  </section>;
}
