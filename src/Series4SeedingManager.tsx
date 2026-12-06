import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { buildSeries4GroupDraw } from './series4GroupDraw';
import { supabase } from './supabase';
import { resolveCurrentPlatoIds } from './playerIdDisplay';

type Registration = { id: string; plato_id: string; registration_status: 'main' | 'waitlist' | 'withdrawn' };
type Stats = { request_id: string; games_played: number; games_won: number };
type Player = Registration & { games_played: number | null; games_won: number | null; updated_at?: string };
type DrawGroup = { name: string; players: Player[] };
type SavedDraw = {
  ranking_snapshot: Player[];
  pots_snapshot: Player[][];
  groups_snapshot: DrawGroup[];
  stats_fingerprint: string;
  created_at: string;
};

const fa = (value: number) => value.toLocaleString('fa-IR');
const pct = (played: number | null, won: number | null) =>
  played !== null && won !== null && played > 0
    ? ((won / played) * 100).toLocaleString('fa-IR', { maximumFractionDigits: 2 }) + '٪'
    : '—';

const panel: React.CSSProperties = {
  marginTop: 18, padding: 'clamp(12px, 2vw, 18px)', border: '1px solid #8c6a34', borderRadius: 12,
  background: '#191a1c', color: '#f2ead8',
};
const muted: React.CSSProperties = { color: '#c9c0b0', fontSize: 12, lineHeight: 1.8 };
const input: React.CSSProperties = {
  width: '100%', minWidth: 0, boxSizing: 'border-box', background: '#0c0d0f',
  border: '1px solid #6a5a37', borderRadius: 8, color: '#fff', padding: '9px 8px',
};
const button: React.CSSProperties = {
  background: 'linear-gradient(120deg,#a98239,#e4c77e)', border: '1px solid #e3c77d',
  borderRadius: 9, color: '#17130b', padding: '9px 12px', fontWeight: 800, cursor: 'pointer', minHeight: 44, fontFamily: 'inherit'};
const card: React.CSSProperties = {
  border: '1px solid #5a482a', borderRadius: 11, background: '#151515', padding: 12,
};
const sectionTitle: React.CSSProperties = { color: '#f3dfad', fontSize: 16, margin: 0 };
const secondaryButton: React.CSSProperties = {
  ...button, background: '#211b12', color: '#e4c77e', border: '1px solid #806638', minHeight: 44, fontFamily: 'inherit'};

function rankPlayers(items: Player[]): Player[] {
  return [...items].sort((a, b) => {
    const aValid = a.games_played !== null && a.games_won !== null && a.games_played > 0;
    const bValid = b.games_played !== null && b.games_won !== null && b.games_played > 0;
    if (aValid && !bValid) return -1;
    if (!aValid && bValid) return 1;
    if (aValid && bValid) {
      const rateDiff = (b.games_won! / b.games_played!) - (a.games_won! / a.games_played!);
      if (rateDiff !== 0) return rateDiff;
    }
    if (a.games_played !== null && b.games_played !== null && a.games_played !== b.games_played)
      return a.games_played - b.games_played;
    if (a.games_won !== null && b.games_won !== null && a.games_won !== b.games_won)
      return b.games_won - a.games_won;
    return a.plato_id.localeCompare(b.plato_id, 'en', { sensitivity: 'base' });
  });
}

async function fingerprint(players: Player[]): Promise<string> {
  const source = JSON.stringify(players.map(p => ({
    id: p.id, plato_id: p.plato_id, registration_status: p.registration_status,
    games_played: p.games_played, games_won: p.games_won,
  })));
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(source));
  return Array.from(new Uint8Array(digest)).map(byte => byte.toString(16).padStart(2, '0')).join('');
}

export default function Series4SeedingManager() {
  const [capacity, setCapacity] = useState<32 | 48>(32);
  const [players, setPlayers] = useState<Player[]>([]);
  const [drafts, setDrafts] = useState<Record<string, { played: string; won: string }>>({});
  const [search, setSearch] = useState('');
  const [statsExpanded, setStatsExpanded] = useState(true);
  const [rankingExpanded, setRankingExpanded] = useState(true);
  const [potsExpanded, setPotsExpanded] = useState(true);
  const [drawExpanded, setDrawExpanded] = useState(true);
  const [loading, setLoading] = useState(true);
  const [savingId, setSavingId] = useState<string | null>(null);
  const [drawLoading, setDrawLoading] = useState(false);
  const [confirmDraw, setConfirmDraw] = useState(false);
  const [savedDraw, setSavedDraw] = useState<SavedDraw | null>(null);
  const [isStale, setIsStale] = useState(false);
  const [error, setError] = useState('');
  const [message, setMessage] = useState('');

  const load = useCallback(async () => {
    if (!supabase) { setError('اتصال به دیتابیس اصلی در دسترس نیست.'); setLoading(false); return; }
    setLoading(true); setError('');
    try {
      const [registrationResult, statsResult, drawResult, settingsResult] = await Promise.all([
        supabase.from('plato_land_series4_registration_requests')
          .select('id,plato_id,registration_status').in('registration_status', ['main', 'waitlist']).order('created_at', { ascending: true }),
        supabase.from('plato_land_series4_player_stats').select('request_id,games_played,games_won'),
        supabase.from('plato_land_series4_seeding_draws')
          .select('ranking_snapshot,pots_snapshot,groups_snapshot,stats_fingerprint,created_at')
          .eq('event_key', 'series4').maybeSingle(),
        supabase.rpc('series4_owner_registration_settings').single(),
      ]);
      if (registrationResult.error) throw registrationResult.error;
      if (statsResult.error) throw statsResult.error;
      if (drawResult.error) throw drawResult.error;
      if (settingsResult.error) throw settingsResult.error;
      const settings = settingsResult.data as { capacity: 32 | 48 };
      setCapacity(settings.capacity);

      const statsById = new Map<string, Stats>(
        (statsResult.data || []).map((row: any) => [String(row.request_id), {
          request_id: String(row.request_id),
          games_played: Number(row.games_played),
          games_won: Number(row.games_won),
        }]),
      );
      const submitted = (registrationResult.data || []).map((row: any) => {
        const stat = statsById.get(String(row.id));
        return {
          id: String(row.id), plato_id: String(row.plato_id || ''), registration_status: row.registration_status,
          games_played: stat ? stat.games_played : null,
          games_won: stat ? stat.games_won : null,
        } as Player;
      });
      const saved = drawResult.data as SavedDraw | null;
      const allIds=[...submitted.map(p=>p.plato_id),...(saved?.ranking_snapshot||[]).map(p=>p.plato_id),...(saved?.pots_snapshot||[]).flat().map(p=>p.plato_id),...(saved?.groups_snapshot||[]).flatMap(g=>g.players.map(p=>p.plato_id))];
      const currentIds=await resolveCurrentPlatoIds(supabase,allIds);
      const displayPlayers=(items:Player[])=>items.map(p=>({...p,plato_id:currentIds.get(p.plato_id.trim().toLocaleLowerCase())||p.plato_id}));
      const ranked = rankPlayers(displayPlayers(submitted));
      const submittedFingerprint = await fingerprint(rankPlayers(submitted).filter(p => p.registration_status === 'main'));
      const displayFingerprint = await fingerprint(ranked.filter(p => p.registration_status === 'main'));
      const displaySaved=saved?{
        ...saved,
        ranking_snapshot:displayPlayers(saved.ranking_snapshot),
        pots_snapshot:saved.pots_snapshot.map(displayPlayers),
        groups_snapshot:saved.groups_snapshot.map(g=>({...g,players:displayPlayers(g.players)})),
      }:null;
      setPlayers(ranked);
      setSavedDraw(displaySaved);
      setIsStale(Boolean(saved && saved.stats_fingerprint !== submittedFingerprint && saved.stats_fingerprint !== displayFingerprint));
      setDrafts(Object.fromEntries(ranked.map(player => [player.id, {
        played: player.games_played === null ? '' : String(player.games_played),
        won: player.games_won === null ? '' : String(player.games_won),
      }])));
    } catch (e) {
      console.error('Series 4 seeding manager load failed:', e);
      setError('دریافت اطلاعات سری چهارم ناموفق بود: ' + (e instanceof Error ? e.message : 'خطای ناشناخته'));
    } finally { setLoading(false); }
  }, []);

  useEffect(() => { void load(); }, [load]);

  const completed = players.filter(p => p.games_played !== null && p.games_won !== null).length;
  const mainPlayers = useMemo(() => players.filter(p => p.registration_status === 'main'), [players]);
  const mainCount = mainPlayers.length;
  const groupCount = capacity / 4;
  const waitlistCount = players.filter(p => p.registration_status === 'waitlist').length;
  const validPlayers = mainCount === capacity && mainPlayers.every(p =>
    p.games_played !== null && p.games_won !== null && p.games_played > 0 &&
    p.games_won >= 0 && p.games_won <= p.games_played
  );
  const currentPots = useMemo(() => [0, 1, 2, 3].map(i => mainPlayers.slice(i * groupCount, (i + 1) * groupCount)), [mainPlayers, groupCount]);
  const filtered = useMemo(() => {
    const term = search.trim().toLocaleLowerCase();
    return players.filter(p => !term || p.plato_id.toLocaleLowerCase().includes(term));
  }, [players, search]);

  async function save(player: Player) {
    if (!supabase) { setError('اتصال به دیتابیس اصلی در دسترس نیست.'); return; }
    const draft = drafts[player.id] || { played: '', won: '' };
    if (!/^\d+$/.test(draft.played.trim()) || !/^\d+$/.test(draft.won.trim())) {
      setError('برای ' + player.plato_id + ' تعداد کل بازی و تعداد برد را با عدد صحیح وارد کن.');
      setMessage(''); return;
    }
    const played = Number(draft.played), won = Number(draft.won);
    if (!Number.isSafeInteger(played) || !Number.isSafeInteger(won) || played < 0 || won < 0 || won > played) {
      setError('اطلاعات ' + player.plato_id + ' معتبر نیست؛ برد باید بین صفر و تعداد کل بازی باشد.');
      setMessage(''); return;
    }
    setSavingId(player.id); setError(''); setMessage('');
    try {
      const { data: userResult, error: userError } = await supabase.auth.getUser();
      if (userError) throw userError;
      if (!userResult.user) throw new Error('نشست مالک معتبر نیست؛ دوباره وارد پنل شو.');
      const { error: saveError } = await supabase.from('plato_land_series4_player_stats').upsert({
        request_id: player.id, games_played: played, games_won: won,
        updated_at: new Date().toISOString(), updated_by: userResult.user.id,
      }, { onConflict: 'request_id' });
      if (saveError) throw saveError;
      setMessage('آمار ' + player.plato_id + ' ذخیره شد.');
      await load();
    } catch (e) {
      console.error('Series 4 player stats save failed:', e);
      setError('ذخیره آمار ' + player.plato_id + ' ناموفق بود: ' + (e instanceof Error ? e.message : 'خطای ناشناخته'));
    } finally { setSavingId(null); }
  }

  async function runDraw() {
    if (!supabase || !validPlayers || savedDraw || drawLoading) return;
    setDrawLoading(true); setError(''); setMessage('');
    try {
      const { data: userResult, error: userError } = await supabase.auth.getUser();
      if (userError) throw userError;
      if (!userResult.user) throw new Error('نشست مالک معتبر نیست؛ دوباره وارد پنل شو.');
      const [registrationResult, statsResult, settingsResult] = await Promise.all([
        supabase.from('plato_land_series4_registration_requests')
          .select('id,plato_id,registration_status').in('registration_status', ['main', 'waitlist']).order('created_at', { ascending: true }),
        supabase.from('plato_land_series4_player_stats').select('request_id,games_played,games_won'),
        supabase.rpc('series4_owner_registration_settings').single(),
      ]);
      if (registrationResult.error) throw registrationResult.error;
      if (statsResult.error) throw statsResult.error;
      if (settingsResult.error) throw settingsResult.error;
      if ((settingsResult.data as {capacity:number}).capacity !== capacity) {
        await load();
        throw new Error('ظرفیت تغییر کرده است. اطلاعات را دوباره بررسی کن.');
      }
      const freshStats = new Map<string, Stats>((statsResult.data || []).map((row: any) => [String(row.request_id), {
        request_id: String(row.request_id), games_played: Number(row.games_played), games_won: Number(row.games_won),
      }]));
      const submittedFresh = (registrationResult.data || []).map((row: any) => {
        const stat = freshStats.get(String(row.id));
        return {
          id: String(row.id), plato_id: String(row.plato_id || ''), registration_status: row.registration_status,
          games_played: stat ? stat.games_played : null, games_won: stat ? stat.games_won : null,
        } as Player;
      });
      const freshIds=await resolveCurrentPlatoIds(supabase,submittedFresh.map(p=>p.plato_id));
      const freshPlayers = rankPlayers(submittedFresh.map(p=>({...p,plato_id:freshIds.get(p.plato_id.trim().toLocaleLowerCase())||p.plato_id})))
        .filter(player => player.registration_status === 'main');
      const currentFingerprint = await fingerprint(mainPlayers);
      const freshFingerprint = await fingerprint(freshPlayers);
      if (freshFingerprint !== currentFingerprint) {
        await load();
        throw new Error('آمار یا فهرست بازیکنان پس از بارگذاری تغییر کرده است؛ اطلاعات تازه شد. دوباره بررسی کن و سپس قرعه‌کشی را اجرا کن.');
      }
      if (freshPlayers.length !== capacity || freshPlayers.some(p =>
        p.games_played === null || p.games_won === null || p.games_played <= 0 ||
        p.games_won < 0 || p.games_won > p.games_played
      )) throw new Error('اطلاعات بازیکنان اصلی معتبر نیست؛ قرعه‌کشی متوقف شد.');

      const {pots, groups} = buildSeries4GroupDraw(freshPlayers, capacity);
      const { data, error: insertError } = await supabase.from('plato_land_series4_seeding_draws').insert({
        event_key: 'series4',
        ranking_snapshot: freshPlayers,
        pots_snapshot: pots,
        groups_snapshot: groups,
        stats_fingerprint: currentFingerprint,
        created_by: userResult.user.id,
      }).select('ranking_snapshot,pots_snapshot,groups_snapshot,stats_fingerprint,created_at').single();
      if (insertError) {
        if (insertError.code === '23505') {
          await load();
          throw new Error('قرعه‌کشی قبلاً توسط شما یا مدیر دیگری ثبت شده است؛ نتیجه ذخیره‌شده بارگذاری شد.');
        }
        throw insertError;
      }
      setSavedDraw(data as SavedDraw);
      setIsStale(false);
      setConfirmDraw(false);
      setMessage('قرعه‌کشی با موفقیت در دیتابیس اصلی ذخیره و قفل شد.');
    } catch (e) {
      console.error('Series 4 draw save failed:', e);
      setError(e instanceof Error ? e.message : 'ذخیره قرعه‌کشی ناموفق بود.');
    } finally { setDrawLoading(false); }
  }


  const displayedRanking = savedDraw?.ranking_snapshot || mainPlayers;
  const displayedPots = savedDraw?.pots_snapshot || currentPots;
  const displayedGroups = savedDraw?.groups_snapshot || [];

  return <details dir="rtl" open style={{...panel,padding:0}}>
    <summary style={{cursor:'pointer',padding:16,color:'#f6e8c5',fontSize:20,fontWeight:800}}>مدیریت رتبه‌بندی و قرعه‌کشی سری چهارم</summary>
    <div style={{padding:'0 16px 16px'}}>
    <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 10, flexWrap: 'wrap' }}>
      <div style={{ minWidth: 0 }}>
        <p style={{ ...muted, margin: 0 }}>ظرفیت {fa(capacity)} نفر · رتبه‌بندی درصد برد · چهار سید · {fa(groupCount)} گروه</p>
      </div>
      <button type="button" style={button} onClick={() => void load()} disabled={loading}>
        {loading ? 'در حال دریافت…' : 'تازه‌سازی اطلاعات'}
      </button>
    </div>

    <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginTop: 13 }}>
      {[
        ['بازیکنان اصلی', mainCount],
        ['بازیکنان رزرو', waitlistCount],
        ['آمار معتبر', completed],
        ['در انتظار آمار', Math.max(0, players.length - completed)],
      ].map(([label, value]) => <div key={String(label)} style={{ flex: '1 1 105px', minWidth: 0, padding: '9px 11px', border: '1px solid #66512d', borderRadius: 9, background: '#171513' }}>
        <div style={muted}>{label}</div><strong style={{ color: '#f1d99e', fontSize: 21 }}>{loading ? '—' : fa(Number(value))}</strong>
      </div>)}
    </div>
    {error && <p role="alert" style={{ color: '#f0aaaa', fontSize: 12 }}>{error}</p>}
    {message && <p role="status" style={{ color: '#b8dfa9', fontSize: 12 }}>{message}</p>}
    {savedDraw && <div style={{ ...card, marginTop: 12, borderColor: isStale ? '#b77743' : '#628052' }}>
      <strong style={{ color: isStale ? '#efb27b' : '#b8dfa9' }}>
        {isStale ? 'توجه: آمار فعلی با آمار زمان قرعه‌کشی متفاوت است.' : 'قرعه‌کشی ثبت‌شده و قفل‌شده است.'}
      </strong>
      <p style={{ ...muted, margin: '5px 0 0' }}>
        زمان ثبت: {new Date(savedDraw.created_at).toLocaleString('fa-IR')} · نتیجه ذخیره‌شده تغییر نمی‌کند.
        {isStale ? ' سیدها و گروه‌ها همان نسخه زمان قرعه‌کشی هستند؛ تغییر خودکار انجام نشده است.' : ''}
      </p>
    </div>}

    <div style={{ ...card, marginTop: 12 }}>
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8 }}>
        <h3 style={sectionTitle}>۱. رتبه‌بندی بازیکنان اصلی</h3>
        <button type="button" style={secondaryButton} onClick={() => setRankingExpanded(v => !v)}>{rankingExpanded ? 'بستن' : 'نمایش'}</button>
      </div>
      {rankingExpanded && <>
        <p style={muted}>درصد برد، سپس تعداد بازی کمتر، تعداد برد بیشتر و در نهایت Plato ID الفبایی.</p>
        <div style={{ display: 'grid', gap: 7 }}>
          {displayedRanking.map((player, index) => <div key={player.id} style={{
            display: 'grid', gridTemplateColumns: '34px minmax(0,1fr) auto', gap: 8, alignItems: 'center',
            padding: '9px 10px', border: '1px solid #403725', borderRadius: 8, background: '#101112',
          }}>
            <strong style={{ color: '#e4c77e' }}>#{fa(index + 1)}</strong>
            <div style={{ minWidth: 0 }}>
              <strong dir="ltr" style={{ color: '#f5f0e6', fontSize: 13, overflowWrap: 'anywhere' }}>{player.plato_id}</strong>
              <div style={muted}>{player.registration_status === 'main' ? 'اصلی' : 'رزرو'} · {fa(player.games_played || 0)} بازی · {fa(player.games_won || 0)} برد</div>
            </div>
            <strong style={{ color: '#e4c77e', whiteSpace: 'nowrap' }}>{pct(player.games_played, player.games_won)}</strong>
          </div>)}
        </div>
      </>}
    </div>

    <div style={{ ...card, marginTop: 10 }}>
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8 }}>
        <h3 style={sectionTitle}>۲. تقسیم‌بندی سیدها</h3>
        <button type="button" style={secondaryButton} onClick={() => setPotsExpanded(v => !v)}>{potsExpanded ? 'بستن' : 'نمایش'}</button>
      </div>
      {potsExpanded && <>
        <p style={muted}>تقسیم دقیق بر اساس رتبه؛ هر سید شامل {fa(groupCount)} بازیکن است.</p>
        <div style={{ display: 'grid', gap: 9 }}>
          {displayedPots.map((pot, index) => <details key={index} style={{ border: '1px solid #59472a', borderRadius: 9, padding: 10, background: '#101112' }}>
            <summary style={{cursor:'pointer',color:'#e4c77e',fontWeight:800}}>سید {fa(index + 1)} · {fa(index * groupCount + 1)} تا {fa(index * groupCount + groupCount)} · {fa(pot.length)} بازیکن</summary>
            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(2,minmax(0,1fr))', gap: 6, marginTop: 8 }}>
              {pot.map((player, i) => <div key={player.id} style={{ padding: '6px 7px', borderRadius: 6, background: '#1c1b18', minWidth: 0 }}>
                <span style={{ color: '#c6a45e', fontSize: 11 }}>{fa(index * groupCount + i + 1)}. </span>
                <strong dir="ltr" style={{ fontSize: 12, overflowWrap: 'anywhere' }}>{player.plato_id}</strong>
              </div>)}
            </div>
          </details>)}
        </div>
      </>}
    </div>

    <div style={{ ...card, marginTop: 10 }}>
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8 }}>
        <h3 style={sectionTitle}>۳. قرعه‌کشی {fa(groupCount)} گروه</h3>
        <button type="button" style={secondaryButton} onClick={() => setDrawExpanded(v => !v)}>{drawExpanded ? 'بستن' : 'نمایش'}</button>
      </div>
      {drawExpanded && <>
        {!savedDraw ? <>
          <p style={muted}>برای هر گروه، دقیقاً یک بازیکن از هر سید به‌صورت تصادفی انتخاب می‌شود. پس از ذخیره، نتیجه برای همه ورودهای بعدی ثابت می‌ماند.</p>
          {!validPlayers && <p style={{ color: '#efb27b', fontSize: 12 }}>قرعه‌کشی تا زمانی که دقیقاً {fa(capacity)} بازیکن اصلی با آمار معتبر وجود نداشته باشد فعال نمی‌شود.</p>}
          {!confirmDraw ? <button type="button" style={button} disabled={!validPlayers || loading} onClick={() => setConfirmDraw(true)}>آماده‌سازی و تأیید قرعه‌کشی</button> :
            <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
              <button type="button" style={button} disabled={drawLoading} onClick={() => void runDraw()}>{drawLoading ? 'در حال قرعه‌کشی و ذخیره…' : 'تأیید نهایی و اجرای قرعه‌کشی'}</button>
              <button type="button" style={secondaryButton} disabled={drawLoading} onClick={() => setConfirmDraw(false)}>انصراف</button>
            </div>}
        </> : <>
          <p style={{ ...muted, marginBottom: 10 }}>نتیجه قرعه‌کشی از نسخه ذخیره‌شده دیتابیس خوانده شده است؛ باز و بسته‌کردن این بخش یا Refresh آن را تغییر نمی‌دهد.</p>
          <div style={{ display: 'grid', gap: 9 }}>
            {displayedGroups.map(group => <details key={group.name} style={{ border: '1px solid #806638', borderRadius: 9, padding: 10, background: '#101112' }}>
              <summary style={{cursor:'pointer',color:'#e4c77e',fontSize:15,fontWeight:800}}>گروه {group.name} · {fa(group.players.length)} بازیکن</summary>
              <div style={{ display: 'grid', gap: 6, marginTop: 8 }}>
                {group.players.map((player, index) => <div key={player.id} style={{ display: 'flex', justifyContent: 'space-between', gap: 8, alignItems: 'center', padding: '7px 8px', borderRadius: 6, background: '#1b1a17' }}>
                  <strong dir="ltr" style={{ fontSize: 13, overflowWrap: 'anywhere' }}>{player.plato_id}</strong>
                  <span style={{ color: '#c6a45e', fontSize: 11, whiteSpace: 'nowrap' }}>سید {fa(index + 1)}</span>
                </div>)}
              </div>
            </details>)}
          </div>
        </>}
      </>}
    </div>


    <div style={{ ...card, marginTop: 10 }}>
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8 }}>
        <h3 style={sectionTitle}>ثبت و اصلاح آمار بازیکنان</h3>
        <button type="button" style={secondaryButton} onClick={() => setStatsExpanded(v => !v)}>{statsExpanded ? 'بستن' : 'نمایش'}</button>
      </div>
      {statsExpanded && <>
        <div style={{ display: 'flex', gap: 8, marginTop: 10, flexWrap: 'wrap' }}>
          <input value={search} onChange={e => setSearch(e.target.value)} placeholder="جست‌وجوی Plato ID…" aria-label="جست‌وجوی Plato ID" style={{ ...input, flex: '1 1 180px' }} />
        </div>
        <p style={{ ...muted, margin: '9px 0' }}>فهرست شامل بازیکنان اصلی و رزرو است؛ انصرافی‌ها نمایش داده نمی‌شوند. پس از هر اصلاح آمار، اگر قرعه قبلاً انجام شده باشد، وضعیت مغایرت اعلام می‌شود و نتیجه گروه‌ها خودکار تغییر نمی‌کند.</p>
        {loading ? <p style={muted}>در حال دریافت فهرست بازیکنان…</p> : filtered.length === 0 ? <p style={muted}>بازیکنی با این Plato ID پیدا نشد.</p> :
          <div style={{ display: 'grid', gap: 8, marginTop: 10 }}>
            {filtered.map(player => {
              const draft = drafts[player.id] || { played: '', won: '' };
              return <details key={player.id} style={{padding:11,border:'1px solid #4e422b',borderRadius:10,background:'#141516'}}>
                <summary style={{cursor:'pointer',display:'flex',justifyContent:'space-between',gap:8,alignItems:'center'}}>
                  <strong dir="ltr" style={{color:'#f4f0e8',fontSize:14,overflowWrap:'anywhere'}}>{player.plato_id}</strong>
                  <span style={{color:'#d9bb78',fontSize:12}}>{pct(player.games_played,player.games_won)}</span>
                </summary>
                <div style={{display:'grid',gridTemplateColumns:'minmax(0,1fr) auto',gap:9,alignItems:'center',marginTop:9}}>
                <div style={{ minWidth: 0 }}>
                  <div style={{ display: 'flex', gap: 8, alignItems: 'center', flexWrap: 'wrap' }}>
                    <strong dir="ltr" style={{ color: '#f4f0e8', fontSize: 14, overflowWrap: 'anywhere' }}>{player.plato_id}</strong>
                    <span style={{ color: player.registration_status === 'main' ? '#b8dfa9' : '#e4c77e', fontSize: 11, border: '1px solid currentColor', borderRadius: 6, padding: '2px 6px' }}>{player.registration_status === 'main' ? 'اصلی' : 'رزرو'}</span>
                    <span style={{ color: '#d9bb78', fontSize: 12 }}>{pct(player.games_played, player.games_won)}</span>
                  </div>
                  <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 7, marginTop: 8 }}>
                    <label style={{ ...muted, minWidth: 0 }}>کل بازی
                      <input inputMode="numeric" type="number" min="0" step="1" value={draft.played} onChange={e => setDrafts(prev => ({ ...prev, [player.id]: { ...draft, played: e.target.value } }))} style={input} />
                    </label>
                    <label style={{ ...muted, minWidth: 0 }}>برد
                      <input inputMode="numeric" type="number" min="0" step="1" value={draft.won} onChange={e => setDrafts(prev => ({ ...prev, [player.id]: { ...draft, won: e.target.value } }))} style={input} />
                    </label>
                  </div>
                </div>
                <button type="button" style={{ ...button, alignSelf: 'end', whiteSpace: 'nowrap' }} disabled={savingId !== null} onClick={() => void save(player)}>
                  {savingId === player.id ? '…' : 'ذخیره'}
                </button>
                </div>
              </details>;
            })}
          </div>}
      </>}
    </div>
    </div>
  </details>;
}
