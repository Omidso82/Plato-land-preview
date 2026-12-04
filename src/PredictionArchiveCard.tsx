import { useEffect, useState } from 'react';
import { supabase } from './supabase';

export default function PredictionArchiveCard({ eventKey, href, seriesLabel }: { eventKey: string; href: string; seriesLabel: string }) {
  const [availableKey, setAvailableKey] = useState<string | null>(null);
  useEffect(() => {
    let active = true;
    let sequence = 0;
    async function load() {
      const current = ++sequence;
      try {
        const response = await supabase?.rpc('plato_public_prediction_archive', { p_event_key: eventKey });
        if (active && current === sequence) setAvailableKey(response && !response.error && Array.isArray(response.data) && response.data.length > 0 ? eventKey : null);
      } catch {
        if (active && current === sequence) setAvailableKey(null);
      }
    }
    void load();
    window.addEventListener('focus', load);
    return () => { active = false; window.removeEventListener('focus', load); };
  }, [eventKey]);
  if (availableKey !== eventKey) return null;
  return <a href={href} style={{display:'block',margin:'16px 0',padding:18,border:'1px solid #b18b45',borderRadius:14,background:'#211c14',color:'#f0d99f',textDecoration:'none'}}><strong style={{fontSize:18}}>آرشیو پیش‌بینی‌های {seriesLabel}</strong><div style={{marginTop:8,fontSize:13}}>مشاهده پیش‌بینی‌ها و نتایج منتشرشده ←</div></a>;
}
