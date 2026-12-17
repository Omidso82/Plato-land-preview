import React, { useEffect, useRef, useState } from 'react';
import { supabase } from './supabase';
import {
  FOOTBALL_S1_ID, drawFootballGroups, footballDrawAllowed, footballFixtures, parseFootballResult,
  rankFootballGroup, validSeed, winRate, type FootballResults, type FootballSeed,
} from './footballS1';

type Player = { id: string; name: string; platoId: string; wins: number; level: number };
type Group = { name: string; players: Player[] };
type Snapshot = {
  groups?: Group[];
  drawReady?: boolean;
  footballResults?: FootballResults;
  footballSeeds?: Record<string, FootballSeed>;
  scores?: Record<string, unknown>;
  knockoutRounds?: unknown[];
};

export default function FootballS1Groups({ players, registrationClosed, rosterReady, shuffle }: {
  players: Player[];
  registrationClosed: boolean;
  rosterReady: boolean;
  shuffle: (players: Player[]) => Player[];
}) {
  const [record, setRecord] = useState<{ snapshot: Snapshot; version: string | null }>();
  const [seeds, setSeeds] = useState<Record<string, FootballSeed>>({});
  const [message, setMessage] = useState('');
  const [busy, setBusy] = useState(false);
  const writing = useRef(false);

  useEffect(() => {
    let active = true;
    if (supabase) void supabase.from('competition_snapshots').select('snapshot,updated_at')
      .eq('tournament_id', FOOTBALL_S1_ID).maybeSingle().then(({ data, error }) => {
        if (!active) return;
        if (error || (data && !data.updated_at)) {
          setMessage('خواندن نسخه معتبر قرعه ناموفق بود. صفحه را تازه‌سازی کنید.');
          return;
        }
        const snapshot: Snapshot = data?.snapshot ?? {};
        setRecord({ snapshot, version: data?.updated_at ?? null });
        setSeeds(snapshot.footballSeeds ?? {});
      });
    return () => { active = false; };
  }, []);

  const snapshot = record?.snapshot;
  const groups = snapshot?.groups ?? [];
  const results = snapshot?.footballResults ?? {};
  const rankings = groups.map(group => rankFootballGroup(group.players, results));
  const hasKnockout = Boolean(snapshot?.knockoutRounds?.length);
  const hasLegacyScores = !snapshot?.footballResults && Object.keys(snapshot?.scores ?? {}).length > 0;
  const canDraw = Boolean(record && rosterReady && footballDrawAllowed(
    registrationClosed, players.length, Object.keys(results).length > 0 || hasKnockout || hasLegacyScores,
  ));
  const rankedSeeds = [...players].sort((a, b) => {
    const first = winRate(seeds[a.id] ?? { wins: 0, played: 0 });
    const second = winRate(seeds[b.id] ?? { wins: 0, played: 0 });
    return first === null ? (second === null ? 0 : 1) : second === null ? -1 : second - first;
  });

  async function save(next: Snapshot, drawing = false) {
    if (!supabase || !record || writing.current) return;
    writing.current = true;
    setBusy(true);
    setMessage('');
    try {
      const { data: { user }, error: authError } = await supabase.auth.getUser();
      if (authError || !user) throw new Error('نشست مدیر معتبر نیست.');
      if (drawing) {
        const { data, error } = await supabase.from('tournaments')
          .select('status,registration_open,registration_ends_at').eq('id', FOOTBALL_S1_ID).single();
        if (error || data.status !== 'published' || (data.registration_open &&
          !(data.registration_ends_at && Date.parse(data.registration_ends_at) <= Date.now()))) {
          throw new Error('بسته‌بودن ثبت‌نام در سرور تأیید نشد.');
        }
        const { data: roster, error: rosterError } = await supabase.from('registrations').select('id')
          .eq('tournament_id', FOOTBALL_S1_ID).in('status', ['approved', 'registered']).eq('is_reserve', false);
        const expected = new Set(players.map(player => player.id));
        if (rosterError || roster.length !== expected.size || roster.some(row => !expected.has(row.id))) {
          throw new Error('فهرست تأییدشدگان تغییر کرده است. فهرست را دوباره بارگیری کنید.');
        }
      }
      const updated_at = new Date(Math.max(Date.now(), record.version ? Date.parse(record.version) + 1 : 0)).toISOString();
      const payload = { snapshot: next, updated_by: user.id, updated_at };
      const table = supabase.from('competition_snapshots');
      const query = record.version
        ? table.update(payload).eq('tournament_id', FOOTBALL_S1_ID).eq('updated_at', record.version)
        : table.insert({ ...payload, tournament_id: FOOTBALL_S1_ID });
      const { data, error } = await query.select('updated_at').maybeSingle();
      if (error || !data) throw new Error('ذخیره انجام نشد. مجوز و نسخه جاری را با تازه‌سازی صفحه بررسی کنید.');
      setRecord({ snapshot: next, version: data.updated_at });
      setMessage('ذخیره شد.');
    } catch (error) {
      setMessage(error instanceof Error ? error.message : 'ذخیره انجام نشد.');
    } finally {
      writing.current = false;
      setBusy(false);
    }
  }

  function draw() {
    if (!canDraw || busy || rankedSeeds.some(player => seeds[player.id] && !validSeed(seeds[player.id]))) return;
    const eligibleSeeds = Object.fromEntries(rankedSeeds.flatMap(player => seeds[player.id] ? [[player.id, seeds[player.id]]] : []));
    void save({
      ...snapshot, drawReady: true, groups: drawFootballGroups(rankedSeeds, shuffle),
      footballSeeds: eligibleSeeds, footballResults: {},
    }, true);
  }

  return <section className="live-section">
    <h3>قرعه و جدول گروهی فوتبال سری اول</h3>
    {message && <p role="status">{message}</p>}
    {!record && !message && <p>در حال دریافت قرعه…</p>}
    <div className="seed-table">
      {rankedSeeds.map(player => {
        const seed = seeds[player.id] ?? { wins: 0, played: 0 };
        const rate = validSeed(seed) ? winRate(seed) : null;
        return <div className="seed-row" key={player.id}>
          <span>{player.name}</span>
          {(['wins', 'played'] as const).map(field => <label key={field}>{field === 'wins' ? 'برد' : 'بازی'}
            <input type="number" min="0" step="1" value={seed[field]} disabled={busy || !canDraw}
              onChange={event => {
                const value = Number(event.target.value);
                setSeeds(previous => ({ ...previous, [player.id]: { ...seed, [field]: value } }));
              }} />
          </label>)}
          <span>{rate === null ? '—' : new Intl.NumberFormat('fa', { style: 'percent', maximumFractionDigits: 1 }).format(rate)}</span>
        </div>;
      })}
    </div>
    {!registrationClosed && <p>قرعه پس از بسته‌شدن ثبت‌نام فعال می‌شود.</p>}
    {hasKnockout || hasLegacyScores || Object.keys(results).length > 0
      ? <p>برای حفظ نتایج موجود، قرعهٔ مجدد غیرفعال است.</p> : null}
    {hasLegacyScores && <p>نتایج قدیمی حفظ شده‌اند. برای استفاده از جدول جدید، نتایج بازی‌به‌بازی باید ابتدا تطبیق داده شوند.</p>}
    <button type="button" className="gold-button"
      disabled={!canDraw || busy || rankedSeeds.some(player => seeds[player.id] && !validSeed(seeds[player.id]))}
      onClick={draw}>{snapshot?.drawReady ? 'قرعه‌کشی مجدد' : 'اجرای قرعه‌کشی'}</button>
    <div className="group-grid">
      {groups.map((group, index) => {
        const ranking = rankings[index];
        return <section className="standings-card" key={group.name}>
          <h4>گروه {group.name}</h4>
          <table><thead><tr>{['رتبه', 'بازیکن', 'برد', 'مساوی', 'باخت', 'گل زده', 'تفاضل', 'امتیاز'].map(title =>
            <th key={title} scope="col">{title}</th>)}</tr></thead>
            <tbody>{ranking.rows.map(row => <tr key={row.player.id}>
              <td>{row.rank}</td><td>{row.player.name}</td><td>{row.won}</td><td>{row.drawn}</td><td>{row.lost}</td>
              <td>{row.goals}</td><td>{row.goals - row.conceded}</td><td>{row.points}</td>
            </tr>)}</tbody></table>
          {footballFixtures(group.players).map(match => {
            const result = results[match.key];
            return <form key={JSON.stringify([match.key, result])} className="form-grid" onSubmit={event => {
              event.preventDefault();
              const data = new FormData(event.currentTarget);
              const score = parseFootballResult(String(data.get('home')), String(data.get('away')));
              if (!score || busy || hasLegacyScores || hasKnockout) return;
              const nextResults = { ...results, [match.key]: score };
              const scores = Object.fromEntries(groups.flatMap(item => rankFootballGroup(item.players, nextResults).rows
                .map(({ player, played, won, lost, points }) => [player.id, { played, won, lost, points }])));
              void save({ ...snapshot, footballResults: nextResults, scores });
            }}>
              <label>{match.home.name}<input name="home" required type="number" min="0" step="1" defaultValue={result?.home} /></label>
              <label>{match.away.name}<input name="away" required type="number" min="0" step="1" defaultValue={result?.away} /></label>
              <button type="submit" className="outline-button" disabled={busy || hasLegacyScores || hasKnockout}>ثبت نتیجه</button>
            </form>;
          })}
          <p>{ranking.qualifiers.length ? 'صعودکنندگان: ' + ranking.qualifiers.map(player => player.name).join('، ')
            : ranking.complete ? 'تساوی در مرز صعود حل نشده است.' : 'صعود پس از ثبت همه نتایج گروه مشخص می‌شود.'}</p>
        </section>;
      })}
    </div>
  </section>;
}
