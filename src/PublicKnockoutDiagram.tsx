import { useState } from 'react';
import { Minus, Plus } from 'lucide-react';
import type { PublicKnockoutMatch, PublicKnockoutReadModel } from './publicTournamentReadAdapter';
import './publicTournamentExperience.css';

const stageNames: Record<string, string> = {
  preliminary: 'مقدماتی', R128: 'مرحلهٔ ۱۲۸ نفره', R64: 'مرحلهٔ ۶۴ نفره',
  R32: 'مرحلهٔ ۳۲ نفره', R16: 'یک‌هشتم نهایی', R8: 'یک‌چهارم نهایی',
  R4: 'نیمه‌نهایی', final: 'فینال', third_place: 'رده‌بندی',
};
const columnWidth = 238;
const cardWidth = 190;
const cardHeight = 100;
const rowHeight = 116;
const headerHeight = 50;
const fa = (n: number) => n.toLocaleString('fa-IR');
const label = (stage: string) => stageNames[stage] || stage;

export default function PublicKnockoutDiagram({ bracket }: { bracket: PublicKnockoutReadModel }) {
  const [zoom, setZoom] = useState(100);
  const rounds = new Map<number, PublicKnockoutMatch[]>();
  for (const match of bracket.matches) {
    const round = match.round;
    const group = rounds.get(round) ?? [];
    group.push(match);
    rounds.set(round, group);
  }
  const columns = [...rounds.values()];
  if (!columns.length) return null;
  const bodyHeight = Math.max(...columns.map(column => column.length)) * rowHeight;
  const width = columns.length * columnWidth;
  const height = bodyHeight + headerHeight;
  const positions = new Map(columns.flatMap((column, i) => column.map((match, j) => [
    match.matchId, {
      x: width - (i + 1) * columnWidth + (columnWidth - cardWidth) / 2,
      y: headerHeight + (j + 0.5) * bodyHeight / column.length - cardHeight / 2,
    },
  ] as const)));

  return <section className="r09-bracket" aria-label="نمودار حذفی" dir="rtl">
    <div className="r09-bracket-header">
      <div>
        <h2>نمودار حذفی</h2>
        <p>{fa(bracket.entrantCount)} بازیکن · {fa(bracket.preliminaryCount)} بازی مقدماتی · {fa(bracket.byeCount)} صعود مستقیم</p>
      </div>
      <div className="r09-zoom" role="group" aria-label="بزرگ‌نمایی نمودار">
        <button type="button" aria-label="بزرگ‌نمایی" disabled={zoom >= 150} onClick={() => setZoom(value => value + 25)}><Plus size={18}/></button>
        <output aria-live="polite">{fa(zoom)}٪</output>
        <button type="button" aria-label="کوچک‌نمایی" disabled={zoom <= 75} onClick={() => setZoom(value => value - 25)}><Minus size={18}/></button>
      </div>
    </div>
    <div className="r09-scroll" tabIndex={0} role="region" aria-label="مسیر صعود، پیمایش افقی">
      <div className="r09-extent" style={{ width: width * zoom / 100, height: height * zoom / 100 }}>
        <div className="r09-canvas" style={{ width, height, transform: `scale(${zoom / 100})` }}>
          <svg width={width} height={height} aria-hidden="true" className="r09-feeders">
            {bracket.matches.flatMap(match => match.slots.map((slot, side) => {
              if (slot.kind !== 'winner' && slot.kind !== 'loser') return null;
              const from = positions.get(slot.matchId);
              const to = positions.get(match.matchId);
              if (!from || !to) return null;
              const x1 = from.x, x2 = to.x + cardWidth;
              const y1 = from.y + cardHeight / 2, y2 = to.y + (side ? 79 : 48);
              const middle = x2 + (x1 - x2) / 2;
              return <path key={match.matchId + '-' + side} d={`M${x1} ${y1} H${middle} V${y2} H${x2}`}
                data-outcome={slot.kind}/>;
            }))}
          </svg>
          {columns.map(column => <section key={column[0].round} aria-label={[...new Set(column.map(match => label(match.stage)))].join(' و ')}>
            <h3 style={{ left: positions.get(column[0].matchId)!.x, width: cardWidth }}>
              {[...new Set(column.map(match => label(match.stage)))].join(' و ')}
            </h3>
            {column.map(match => <article key={match.matchId} data-match={match.matchId}
              className="r09-match" style={{ left: positions.get(match.matchId)!.x, top: positions.get(match.matchId)!.y, width: cardWidth, height: cardHeight }}>
              <header><span>{label(match.stage)}</span><bdi>{match.matchId}</bdi></header>
              {match.slots.map((slot, side) => {
                const player = slot.entrant;
                const playerId = player?.publicId;
                const name = player?.displayName || playerId || (slot.kind === 'winner' || slot.kind === 'loser'
                  ? `${slot.kind === 'loser' ? 'بازنده' : 'برنده'}ٔ ${slot.matchId}`
                  : 'در انتظار صعود');
                const score = match.result?.scores[side];
                return <div key={side} className="r09-player" data-winner={Boolean(playerId && playerId === match.result?.winnerPublicId) || undefined}>
                  <bdi title={name}>{name}</bdi>
                  {slot.kind === 'bye' && <small aria-label="صعود مستقیم">BYE</small>}
                  <strong>{score == null ? '—' : fa(score)}</strong>
                </div>;
              })}
            </article>)}
          </section>)}
        </div>
      </div>
    </div>
  </section>;
}
