import { useState } from 'react';
import { rankSeedCandidates, seedPotNumber, seedWinRate, validSeedStats, type SeedMetric, type SeedStats, type SeedCandidate, type SeedSnapshot } from './tournamentSeeding';
import type { AdminCommand } from './adaptiveTournamentContract';

type Draft = Record<string,{games:string;wins:string}>;
const fa = (n:number) => n.toLocaleString('fa-IR');
export function GroupSeedingEditor({ candidates, saved, groupSize, owner, busy, finalized=false, onSubmit }: {
  candidates:SeedCandidate[]; saved?:SeedSnapshot; groupSize:number; owner:boolean; busy:boolean; finalized?:boolean;
  onSubmit:(command:AdminCommand)=>Promise<void>;
}) {
  const [metric,setMetric]=useState<SeedMetric>(saved?.metric??'win_rate');
  const [draft,setDraft]=useState<Draft>(()=>Object.fromEntries(candidates.map(row=>{
    const existing=saved?.stats.find(s=>s.player_id===row.player_id);
    return [row.player_id,{games:existing?.games_played?.toString()??'',wins:existing?.games_won?.toString()??''}];
  })));
  const statsOf=(values:Draft):SeedStats[]=>candidates.map(row=>({player_id:row.player_id,
    games_played:values[row.player_id]?.games===''?null:Number(values[row.player_id]?.games),
    games_won:values[row.player_id]?.wins===''?null:Number(values[row.player_id]?.wins)}));
  const [order,setOrder]=useState(()=>saved?.orderedPlayerIds??rankSeedCandidates(candidates,statsOf(draft),metric));
  const [dirty,setDirty]=useState(false);
  const stats=statsOf(draft), valid=stats.every(validSeedStats);
  const update=(id:string,key:'games'|'wins',value:string)=>{
    const next={...draft,[id]:{...draft[id],[key]:value}};
    setDraft(next);setDirty(true);
    setOrder(rankSeedCandidates(candidates,statsOf(next).filter(validSeedStats),metric));
  };
  const reorder=(index:number,delta:number)=>{
    const next=[...order];[next[index],next[index+delta]]=[next[index+delta],next[index]];setOrder(next);setDirty(true);
  };
  return <section className="p05-seed-editor">
    <h3>رتبه‌بندی و سیدبندی</h3>
    <p>تعداد بازی و برد را از آمار همین بازی وارد کنید. درصد برد خودکار محاسبه می‌شود. بدون آمار، هر دو فیلد را خالی بگذارید.</p>
    <label>معیار رتبه‌بندی<select disabled={busy||!owner} value={metric} onChange={event=>{
      const next=event.target.value as SeedMetric;setMetric(next);setOrder(rankSeedCandidates(candidates,stats,next));setDirty(true);
    }}>
      <option value="win_rate">بیشترین درصد برد</option><option value="wins">بیشترین تعداد برد</option>
      <option value="games">بیشترین تعداد بازی</option>
    </select></label>
    {owner&&<button type="button" className="outline-button" disabled={busy||!valid} onClick={()=>{
      setOrder(rankSeedCandidates(candidates,stats,metric));setDirty(true);
    }}>مرتب‌سازی خودکار</button>}
    <p>{fa(candidates.length)} بازیکن/تیم اصلی · {fa(Math.ceil(candidates.length/groupSize))} گروه</p>
    <small>در درصد برابر: تعداد بازی کمتر، سپس برد بیشتر و شناسه الفبایی. بدون آمار معتبر در انتهای رتبه‌بندی خودکار قرار می‌گیرد.</small>
    {order.map((id,index)=>{
      const c=candidates.find(row=>row.player_id===id);
      if(!c) return null;
      const s=stats.find(row=>row.player_id===id)!;
      const rate=validSeedStats(s)?seedWinRate(s):null;
      return <article key={id} className="p05-seed-row">
        <h4>رتبه {fa(index+1)} · سید {fa(seedPotNumber(index,candidates.length,groupSize))}</h4>
        <strong>{c.display_name||c.plato_id}</strong><small><bdi>{c.plato_id}</bdi></small>
        <div className="p05-fields">
          <label>تعداد بازی<input type="number" inputMode="numeric" min="0" max="1000000000" step="1"
            disabled={busy||!owner} value={draft[id]?.games??''} onChange={event=>update(id,'games',event.target.value)}/></label>
          <label>تعداد برد<input type="number" inputMode="numeric" min="0" max="1000000000" step="1"
            disabled={busy||!owner} value={draft[id]?.wins??''} onChange={event=>update(id,'wins',event.target.value)}/></label>
        </div>
        <p>درصد برد: {rate===null?'—':(rate*100).toLocaleString('fa-IR',{maximumFractionDigits:2})+'٪'}</p>
        {!validSeedStats(s)&&<small role="alert">تعداد برد نباید بیشتر از بازی باشد؛ هر دو مقدار باید عدد صحیح یا هر دو خالی باشند.</small>}
        {owner&&<div className="p05-actions">
          <button type="button" className="outline-button" disabled={busy||index===0} onClick={()=>reorder(index,-1)}>بالا</button>
          <button type="button" className="outline-button" disabled={busy||index===order.length-1} onClick={()=>reorder(index,1)}>پایین</button>
        </div>}
      </article>
    })}
    {owner&&<button type="button" className="gold-button" disabled={busy||!valid||order.length<2||(!dirty&&Boolean(saved))}
      onClick={()=>void onSubmit({kind:'save-group-seeding',expectedRevision:saved?.revision??0,metric,stats,orderedPlayerIds:order})}>ذخیره سیدبندی</button>}
    {!finalized&&<div className="p05-action">
      <button type="button" className="outline-button" disabled={busy||dirty||!saved} onClick={()=>{
        if(saved&&window.confirm('قرعه رسمی بر اساس سیدبندی ذخیره‌شده انجام شود؟'))
          void onSubmit({kind:'groups',orderedPlayerIds:saved.orderedPlayerIds,seedRevision:saved.revision});
      }}>قرعه و برنامهٔ گروهی</button>
      {(!saved||dirty)&&<small>{owner?'ابتدا سیدبندی را ذخیره کنید.':'مالک باید ابتدا سیدبندی را ذخیره کند.'}</small>}
    </div>}
  </section>;
}
