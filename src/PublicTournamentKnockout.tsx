import React, { useEffect, useState } from 'react';
import PublicKnockoutDiagram from './PublicKnockoutDiagram';
import { supabase } from './supabase';
import { ChevronDown, ChevronUp, Trophy } from 'lucide-react';
import { knockoutRankings, type KnockoutPlan, type KnockoutSlot } from './tournamentKnockout';

export type PublicMatch = { feeders?: Array<{ match_key: string; outcome: string } | null>; key: string; round: number; stage: string; player_one: { display_name?: string; plato_id?: string } | null; player_two: { display_name?: string; plato_id?: string } | null; score_one: number | null; score_two: number | null; winner_plato_id: string | null };
export type PublicBracket = { entrant_count: number; main_round_size: number; preliminary_count: number; bye_count: number; bye_entrants: Array<{ display_name: string; plato_id: string }>; matches: PublicMatch[] };

export default function PublicTournamentKnockout({ tournamentId, title }: { tournamentId: string; title: string }) {
  const [open, setOpen] = useState(false);
  const [bracket, setBracket] = useState<PublicBracket | null>(null);
  const [loaded, setLoaded] = useState(false);
  const [error, setError] = useState('');
  useEffect(() => {
    if (!open || loaded) return;
    if (!supabase) { setError('اتصال به جدول حذفی برقرار نیست.'); setLoaded(true); return; }
    let alive = true;
    void (async () => {
      try {
        const { data, error: resultError } = await supabase!.rpc('tournament_knockout_public_bracket', { p_tournament_id: tournamentId });
        if (!alive) return;
        if (resultError) setError('نمایش جدول حذفی در حال حاضر در دسترس نیست.');
        else if (data) setBracket(data as PublicBracket);
        else setError('جدول حذفی این مسابقه هنوز منتشر نشده است.');
        setLoaded(true);
      } catch { if (alive) { setError('نمایش جدول حذفی در حال حاضر در دسترس نیست.'); setLoaded(true); } }
    })();
    return () => { alive = false; };
  }, [loaded, open, tournamentId]);
  const asSlot = (player: PublicMatch['player_one'], matchKey: string, side: string): KnockoutSlot => player?.plato_id
    ? { kind: 'entrant', entrant: { registrationId: player.plato_id, displayName: player.display_name || player.plato_id, platoId: player.plato_id } }
    : { kind: 'winner', matchId: `${matchKey}-${side}-pending` };
  const plan: KnockoutPlan | null = bracket ? {
    entrantCount: bracket.entrant_count, mainRoundSize: bracket.main_round_size,
    preliminaryCount: bracket.preliminary_count, byeCount: bracket.bye_count, byeEntrants: [],
    matches: bracket.matches.map(match => ({
      id: match.key, round: match.round, stage: match.stage,
      slotOne: asSlot(match.player_one, match.key, 'one'), slotTwo: asSlot(match.player_two, match.key, 'two'),
      scoreOne: match.score_one, scoreTwo: match.score_two, winnerRegistrationId: match.winner_plato_id,
    })),
  } : null;
  const rankings = plan ? knockoutRankings(plan) : [];
  return <div className="public-knockout">
    <button type="button" className="public-knockout__toggle" aria-expanded={open} onClick={() => setOpen(value => !value)}>
      <span><Trophy size={15}/> مشاهدهٔ جدول مرحلهٔ حذفی</span>{open ? <ChevronUp size={16}/> : <ChevronDown size={16}/>}
    </button>
    {open && <div className="public-knockout__body" aria-label={`جدول حذفی ${title}`}>
      {error && <><p role="status">{error}</p><button type="button" className="outline-button" onClick={() => { setError(''); setLoaded(false); }}>تلاش دوباره</button></>}
      {!error && !bracket && <p role="status">در حال دریافت جدول…</p>}
      {bracket && <>
        <p className="public-knockout__summary">{bracket.entrant_count} بازیکن · {bracket.preliminary_count} مسابقهٔ مقدماتی · {bracket.bye_count} صعود مستقیم · مرحلهٔ اصلی {bracket.main_round_size} نفره</p>
        {bracket.bye_entrants.length > 0 && <details className="public-knockout__byes"><summary>بازیکنان دارای صعود مستقیم</summary><ul>{bracket.bye_entrants.map(player => <li key={player.plato_id}>{player.display_name} · {player.plato_id}</li>)}</ul></details>}
        <PublicKnockoutDiagram matches={bracket.matches}/>
      <section className="public-knockout__rankings"><h4>رتبه‌بندی نهایی</h4>{rankings.length ? <ol>{rankings.map(group => <li key={group.placement}><strong>رتبهٔ {group.placement}</strong><span>{group.entrants.map(player => `${player.displayName} · ${player.platoId}`).join('، ')}</span></li>)}</ol> : <p>پس از پایان فینال، رتبه‌بندی اینجا نمایش داده می‌شود.</p>}</section>
      </>}
    </div>}
  </div>;
}
