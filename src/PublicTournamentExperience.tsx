import {tournamentExperienceBack} from './engineNavigation';
import { persianDisplayText } from './persianDisplayText';
import { useEffect, useState, type ReactNode } from 'react';
import { supabase } from './supabase';
import PublicKnockoutDiagram from './PublicKnockoutDiagram';
import './publicTournamentExperience.css';
import type { PublicBracket } from './publicTournamentReadAdapter';

export type Experience = {
  title: string;
  game: string | null;
  description: string | null;
  rules: string | null;
  capacity: number | null;
  prize: string | null;
  starts_at: string | null;
  registration_starts_at: string | null;
  status: 'published' | 'ongoing' | 'completed' | 'cancelled';
  registration_available: boolean;
  registration_upcoming: boolean;
  bracket: PublicBracket | null;
};

export async function readTournamentExperience(tournamentId: string): Promise<Experience | null> {
  if (!supabase) throw new Error('Public API unavailable');
  const { data, error } = await supabase.rpc('tournament_public_experience', { p_tournament_id: tournamentId });
  if (error) throw error;
  return data as Experience | null;
}

export const tehranDate = new Intl.DateTimeFormat('fa-IR-u-ca-persian', {
  timeZone: 'Asia/Tehran', dateStyle: 'medium', timeStyle: 'short',
});

export function statusLabel(experience: Experience) {
  if (experience.status === 'cancelled') return 'لغو شده';
  if (experience.status === 'completed') return 'پایان‌یافته';
  if (experience.status === 'ongoing') return 'در حال برگزاری';
  if (experience.bracket) return 'قرعه انجام شده';
  if (experience.registration_available) return 'ثبت‌نام باز';
  return experience.registration_upcoming ? 'ثبت‌نام به‌زودی آغاز می‌شود' : 'ثبت‌نام بسته است';
}

export default function PublicTournamentExperience({ tournamentId, registration }: {
  tournamentId: string;
  registration: ReactNode;
}) {
  const [experience, setExperience] = useState<Experience | null | undefined>();
  const [error, setError] = useState(false);
  const [retry, setRetry] = useState(0);

  useEffect(() => {
    let alive = true;
    let pending = false;
    async function refresh() {
      if (pending) return;
      pending = true;
      try {
        const data = await readTournamentExperience(tournamentId);
        if (alive) { setExperience(data); setError(false); }
      } catch {
        if (alive) { setExperience(undefined); setError(true); }
      } finally {
        pending = false;
      }
    }
    const refreshVisible = () => { if (!document.hidden) void refresh(); };
    void refresh();
    window.addEventListener('focus', refreshVisible);
    document.addEventListener('visibilitychange', refreshVisible);
    const timer = window.setInterval(refreshVisible, 15_000);
    return () => {
      alive = false;
      clearInterval(timer);
      window.removeEventListener('focus', refreshVisible);
      document.removeEventListener('visibilitychange', refreshVisible);
    };
  }, [retry, tournamentId]);

  const params=new URLSearchParams(location.search);
  const parent=tournamentExperienceBack(tournamentId,params.get('from'),params.get('publicationFrom'),experience?.status==='completed'||experience?.status==='cancelled'?'archive':experience?.registration_upcoming?'upcoming':'active');
  return <div className="r09-page" dir="rtl">
    <article>
      <a className="outline-button" href={parent.href}>{parent.label}</a>
      {error ? <><p role="alert">دریافت وضعیت مسابقه ناموفق بود.</p><button className="outline-button" type="button" onClick={() => setRetry(value => value + 1)}>تلاش دوباره</button></>
        : experience === undefined ? <p role="status">در حال دریافت اطلاعات مسابقه…</p>
        : experience === null ? <p role="status">این مسابقه در دسترس نیست.</p>
        : <>
          <p className="r09-state" role="status">{statusLabel(experience)}</p>
          <h1>{persianDisplayText(experience.title)}</h1>
          {experience.game && <p>{experience.game}</p>}
          {experience.description && <p>{persianDisplayText(experience.description)}</p>}
          {experience.registration_upcoming && experience.registration_starts_at && <p>شروع ثبت‌نام: {tehranDate.format(new Date(experience.registration_starts_at))}</p>}
          {experience.starts_at && <p>شروع مسابقه: {tehranDate.format(new Date(experience.starts_at))}</p>}
          <p>ظرفیت: {experience.capacity == null ? 'نامحدود' : experience.capacity.toLocaleString('fa-IR')}</p>
          {experience.prize && <p>جایزه: {persianDisplayText(experience.prize)}</p>}
          {experience.rules && !experience.registration_available && <details><summary>قوانین مسابقه</summary><p>{persianDisplayText(experience.rules)}</p></details>}
        </>}
    </article>
    {experience?.bracket ? <PublicKnockoutDiagram bracket={experience.bracket}/>
      : experience?.registration_available ? registration : null}
  </div>;
}
