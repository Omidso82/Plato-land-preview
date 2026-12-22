import React, { useEffect, useMemo, useRef, useState } from 'react';
import type { PublicMatch, PublicBracket } from './PublicTournamentKnockout';
import './publicKnockoutDiagram.css';

const W = 168, H = 100, GAP = 24, ROW = 108, HEADING = 32, BOTTOM_PAD = 8;
export function layoutBracket(matches: PublicMatch[]) {
  const stages = [...new Set(matches.map(m => m.stage))].sort((a,b) => {
    const order = (s:string) => s === 'preliminary' ? 10000 : s === 'final' ? 0 : s === 'third_place' ? 0 : Number(s.slice(1)) || 0;
    return order(b)-order(a);
  }).filter(s => s !== 'third_place');
  const byKey = new Map(matches.map(m => [m.key,m]));
  const ys = new Map<string,number>(), visiting = new Set<string>();
  let row = 0;
  function place(key:string):number {
    if (ys.has(key)) return ys.get(key)!;
    const m = byKey.get(key);
    if (!m || visiting.has(key)) return (row++ + .5)*ROW;
    visiting.add(key);
    const children = (m.feeders || []).filter(f => f && byKey.has(f.match_key));
    const childYs = children.map(f => place(f!.match_key));
    // Cards without feeders occupy one row. A BYE is a slot in a card,
    // so it does not reserve a separate row in an earlier round.
    const y = childYs.length ? childYs.reduce((a,b)=>a+b,0)/childYs.length : (row++ + .5)*ROW;
    ys.set(key,y); visiting.delete(key); return y;
  }
  const final = matches.find(m=>m.stage==='final');
  if (final) place(final.key);
  for (const m of matches.filter(m=>m.stage!=='third_place')) if (!ys.has(m.key)) place(m.key);
  for (const [index,m] of matches.filter(m=>m.stage==='third_place').entries()) {
    const finalY = (final && ys.get(final.key)) || ROW/2;
    ys.set(m.key,finalY+(index+1)*ROW);
  }
  const finalColumn = final ? W+GAP : 0;
  const width = Math.max(1,stages.length)*(W+GAP)-GAP+finalColumn;
  const height = Math.max(ROW,row*ROW,...Array.from(ys.values(),y=>y+ROW/2));
  const cards = matches.map(m=>({match:m,x:(stages.length-1-Math.max(0,stages.indexOf(m.stage==='third_place'?'final':m.stage)))*(W+GAP)+finalColumn,y:(ys.get(m.key)||ROW/2)-H/2}));
  const positions = new Map(cards.map(c=>[c.match.key,c]));
  const edges = cards.flatMap(c=>(c.match.feeders||[]).flatMap((f,i)=>{
    const from = f && positions.get(f.match_key);
    if (!from) return [];
    const x1=from.x, y1=from.y+H/2, x2=c.x+W, y2=c.y+(i===0?H*.35:H*.75), mid=(x1+x2)/2;
    return [{key:from.match.key+'-'+c.match.key+'-'+i,path:`M ${x1} ${y1} H ${mid} V ${y2} H ${x2}`}];
  }));
  const finalCard = final && positions.get(final.key);
  return {cards,edges,width,height,stages:finalCard?[...stages,'champion']:stages,finalCard};
}
const labels:Record<string,string> = {preliminary:'مقدماتی',R32:'مرحلهٔ ۳۲ نفره',R16:'یک‌هشتم نهایی',R8:'یک‌چهارم نهایی',R4:'نیمه‌نهایی',final:'فینال',third_place:'رده‌بندی',champion:'قهرمان مسابقات'};
export default function PublicKnockoutDiagram({bracket}:{bracket:PublicBracket}) {
  const matches=bracket.matches;
  const layout=useMemo(()=>layoutBracket(matches),[matches]);
  const final=layout.finalCard?.match;
  const champion=final?.winner_plato_id && final.score_one!=null && final.score_two!=null
    ? [final.player_one,final.player_two].find(player=>player?.plato_id===final.winner_plato_id)
    : undefined;
  const ref=useRef<HTMLDivElement>(null);
  const [scale,setScale]=useState(1);
  const fit=()=>Math.min(1,Math.max(.9,(ref.current?.clientWidth||layout.width)/layout.width));
  const goToStage=(stage:string)=>{
    const scroll=ref.current;
    const heading=scroll?.querySelector<HTMLElement>('[data-stage="'+stage+'"]');
    if(!scroll||!heading)return;
    const offset=heading.getBoundingClientRect().right-scroll.getBoundingClientRect().right;
    scroll.scrollBy({left:offset,behavior:window.matchMedia('(prefers-reduced-motion: reduce)').matches?'instant':'smooth'});
  };
  useEffect(()=>{
    const el=ref.current; if(!el)return;
    let width=el.clientWidth;
    setScale(fit());
    const observer=new ResizeObserver(()=>{
      if(el.clientWidth===width)return;
      width=el.clientWidth;
      setScale(fit());
    });
    observer.observe(el);
    return ()=>observer.disconnect();
  },[layout.width]);
  return <div className="pkd" dir="rtl">
    <div className="pkd-header"><strong>نمودار حذفی</strong><span>{bracket.entrant_count.toLocaleString("fa-IR")} بازیکن · {bracket.preliminary_count.toLocaleString("fa-IR")} بازی مقدماتی · {bracket.bye_count.toLocaleString("fa-IR")} صعود مستقیم</span></div>
    <div className="pkd-controls"><button type="button" onClick={()=>setScale(s=>Math.max(.5,Math.round((s-.1)*10)/10))} aria-label="کوچک‌نمایی">−</button><span>{Math.round(scale*100)}٪</span><button type="button" onClick={()=>setScale(s=>Math.min(1.5,Math.round((s+.1)*10)/10))} aria-label="بزرگ‌نمایی">+</button><button type="button" onClick={()=>setScale(fit())}>اندازهٔ مناسب</button>
      <select aria-label="رفتن به مرحله" value="" onChange={event=>goToStage(event.target.value)}>
        <option value="" disabled>رفتن به مرحله</option>
        {layout.stages.map(stage=><option key={stage} value={stage}>{labels[stage]||stage}</option>)}
      </select>
    </div>
    <div className="pkd-scroll" ref={ref} dir="rtl" tabIndex={0} role="region" aria-label="مراحل نمودار حذفی"><div className="pkd-extent" style={{width:layout.width*scale,height:(layout.height+HEADING+BOTTOM_PAD)*scale}}>
      <div className="pkd-canvas" dir="ltr" style={{width:layout.width,height:layout.height+HEADING+BOTTOM_PAD,transform:`scale(${scale})`}}>
        {layout.stages.map((s,i)=>s!=='champion'&&<div className="pkd-heading" key={s} data-stage={s} style={{left:(layout.stages.length-1-i)*(W+GAP),width:W}}>{labels[s]||s}</div>)}
        <svg className="pkd-lines" width={layout.width} height={layout.height} style={{top:HEADING}} aria-hidden="true">{layout.edges.map(e=><path key={e.key} d={e.path}/>)}
          {layout.finalCard&&<path className="pkd-champion-line" d={`M ${layout.finalCard.x} ${layout.finalCard.y+H/2} H ${W}`}/>}
        </svg>
        {layout.finalCard&&<article className="pkd-champion" data-stage="champion" aria-label="قهرمان مسابقات" aria-live="polite" dir="rtl"
          style={{left:0,top:layout.finalCard.y+HEADING,width:W,height:H}}>
          <strong className="pkd-champion-title"><span className="pkd-trophy" aria-hidden="true">🏆</span> قهرمان مسابقات</strong>
          {champion ? <><bdi className="pkd-champion-name" title={champion.display_name||champion.plato_id}>{champion.display_name||champion.plato_id}</bdi>
            {champion.display_name&&(champion.display_plato_id===undefined?champion.plato_id:champion.display_plato_id)&&<bdi className="pkd-champion-id" dir="ltr">{champion.display_plato_id===undefined?champion.plato_id:champion.display_plato_id}</bdi>}
            <small>مقام اول</small></> : <span>در انتظار تعیین قهرمان</span>}
        </article>}
        {layout.cards.map(({match:m,x,y})=><article className="pkd-card" key={m.key} data-match={m.key} data-stage={m.stage} style={{left:x,top:y+HEADING,width:W,height:H}} dir="rtl">
          <small className="pkd-match-name">{m.stage==='third_place'?'رده‌بندی · ':''}{m.key}</small>
          {([m.player_one,m.player_two] as const).map((p,i)=><div className="pkd-player" key={i} data-player={p?.plato_id} data-winner={!!p?.plato_id && m.winner_plato_id===p.plato_id || undefined}>
            <span className="pkd-name" title={p?.display_name||p?.plato_id||''}><bdi>{p?.display_name||p?.plato_id||(m.feeders?.[i] ? `${m.feeders[i]!.outcome === 'loser' ? 'بازنده' : 'برنده'}ٔ ${m.feeders[i]!.match_key}` : 'در انتظار صعود')}</bdi>{p?.display_name && (p.display_plato_id===undefined?p.plato_id:p.display_plato_id) && <em><bdi dir="ltr">{p.display_plato_id===undefined?p.plato_id:p.display_plato_id}</bdi></em>}</span>
            {!m.feeders?.[i] && p?.plato_id && bracket.bye_entrants.some(b=>b.plato_id===p.plato_id) && <small className="pkd-bye">صعود مستقیم</small>}
            <strong>{(i===0?m.score_one:m.score_two)??'—'}</strong>
          </div>)}
        </article>)}
      </div>
    </div></div>
  </div>;
}
