import {directoryPublicationLink,engineExperienceLink} from './engineNavigation';
import { persianDisplayText } from './persianDisplayText';
import React, { useEffect, useRef, useState } from 'react';
import './publicTournamentDirectory.css';
import { supabase } from './supabase';
import PublicTournamentKnockout from './PublicTournamentKnockout';
import { fetchTournamentApi } from './tournamentApi';
import { publicPublicationIds } from './publishedTournament';

type TournamentState = 'upcoming' | 'published' | 'registration' | 'active' | 'archive';

export type PublicTournamentEntry = {
  id: string;
  title: string;
  game: string;
  state: TournamentState;
  href: string;
  format?: string;
  poster?: string;
  description?: string;
  rules?: string;
  prizeDetails?: string;
  registrationStartsAt?: string;
  startsAt?: string;
  capacity?: number | null;
  knockoutId?: string;
};

const statusLabels: Record<TournamentState, { status: string; action: string }> = {
  upcoming: { status: 'به‌زودی', action: 'مشاهدهٔ برنامه' },
  published: { status: 'منتشرشده', action: 'مشاهدهٔ جزئیات' },
  registration: { status: 'ثبت‌نام باز', action: 'ثبت‌نام' },
  active: { status: 'در حال برگزاری', action: 'مشاهدهٔ مسابقه' },
  archive: { status: 'پایان‌یافته', action: 'مشاهدهٔ آرشیو' },
};

function TournamentCards({ entries, knockoutIds, publicationIds, view }: { entries: readonly PublicTournamentEntry[]; knockoutIds: ReadonlySet<string>; publicationIds: ReadonlySet<string>; view:DirectoryView }) {
  return <ul className="tournament-directory__cards">
    {entries.map(entry => {
      const { status, action } = statusLabels[entry.state];
      return <li key={entry.id} className="tournament-directory__card" data-state={entry.state}>
        <div className="tournament-directory__card-body">
          <div className="tournament-directory__summary">
            {entry.poster && <img src={entry.poster} alt="" loading="lazy" />}
            <div className="tournament-directory__text">
              <p className="tournament-directory__status">{status}</p>
              <h3>{persianDisplayText(entry.title)}</h3>
              <p className="tournament-directory__meta">{[entry.game, entry.format].filter(Boolean).join(' · ')}</p>
            </div>
          </div>
          <a className="tournament-directory__action" href={engineExperienceLink(entry.href,view)} aria-label={action + '، ' + persianDisplayText(entry.title)}>{action}</a>
        </div>
        {entry.knockoutId && publicationIds.has(entry.knockoutId) && <a className="outline-button" href={directoryPublicationLink(entry.knockoutId,view)} aria-label={'برنامه و نتایج، '+persianDisplayText(entry.title)}>برنامه و نتایج</a>}
        {entry.knockoutId && entry.knockoutId !== 'd0c00d7d-c544-42d7-9bc6-a49163f3d430' && knockoutIds.has(entry.knockoutId) && <PublicTournamentKnockout tournamentId={entry.knockoutId} title={persianDisplayText(entry.title)}/>}
      </li>;
    })}
  </ul>;
}

const directoryTabs = [
  { key: 'active', label: 'فعال' },
  { key: 'upcoming', label: 'به‌زودی' },
  { key: 'archive', label: 'آرشیو' },
] as const;

type DirectoryView = typeof directoryTabs[number]['key'];

function viewFromHash(): DirectoryView {
  return directoryTabs.find(tab => window.location.hash === '#temporary-' + tab.key)?.key ?? 'active';
}

export function TournamentDirectoryEntry({ entries, activePending, activeContent }: {
  entries: readonly PublicTournamentEntry[];
  activePending: boolean;
  activeContent?: React.ReactNode;
}) {
  const [view, setView] = useState(viewFromHash);
  const [publicationIds, setPublicationIds] = useState<Set<string>>(new Set());
  const [knockoutIds, setKnockoutIds] = useState<Set<string>>(new Set());
  const tabList = useRef<HTMLDivElement>(null);
  const active = entries.filter(entry => entry.state === 'published' || entry.state === 'registration' || entry.state === 'active');
  const upcoming = entries.filter(entry => entry.state === 'upcoming');
  const archive = entries.filter(entry => entry.state === 'archive');

  useEffect(() => {
    const sync = () => setView(viewFromHash());
    window.addEventListener('hashchange', sync);
    return () => window.removeEventListener('hashchange', sync);
  }, []);

  useEffect(() => {
    if (!supabase) return;
    let active = true;
    async function refreshKnockouts() {
      try {
        const { data, error } = await supabase!.rpc('tournament_knockout_public_index');
        if (!active || error || !Array.isArray(data)) return;
        setKnockoutIds(new Set(data.filter((id): id is string => typeof id === 'string')));
      } catch { if (active) setKnockoutIds(new Set()); }
    }
    void refreshKnockouts();
    window.addEventListener('focus', refreshKnockouts);
    return () => { active = false; window.removeEventListener('focus', refreshKnockouts); };
  }, []);

  useEffect(() => {
    if (import.meta.env.VITE_P06_PUBLICATION !== 'true') return;
    let active = true;
    let request: AbortController | undefined;
    async function refreshPublications() {
      request?.abort();
      const controller = new AbortController();
      request = controller;
      try {
        const response = await fetchTournamentApi('/api/published-tournaments', { signal: controller.signal });
        if (!response.ok) throw new Error('Publications unavailable');
        const ids = publicPublicationIds(await response.json());
        if (active && !controller.signal.aborted) setPublicationIds(ids);
      } catch {
        if (active && !controller.signal.aborted) setPublicationIds(new Set());
      }
    }
    void refreshPublications();
    window.addEventListener('focus', refreshPublications);
    return () => { active = false; request?.abort(); window.removeEventListener('focus', refreshPublications); };
  }, []);

  function selectTab(next: DirectoryView) {
    setView(next);
    window.history.replaceState(window.history.state, '', '#temporary-' + next);
  }

  function handleArrow(event: React.KeyboardEvent<HTMLButtonElement>, index: number) {
    let nextIndex: number;
    switch (event.key) {
      case 'ArrowLeft': nextIndex = (index + 1) % directoryTabs.length; break;
      case 'ArrowRight': nextIndex = (index + directoryTabs.length - 1) % directoryTabs.length; break;
      case 'Home': nextIndex = 0; break;
      case 'End': nextIndex = directoryTabs.length - 1; break;
      default: return;
    }
    event.preventDefault();
    const next = directoryTabs[nextIndex].key;
    selectTab(next);
    tabList.current?.querySelector<HTMLButtonElement>('#temporary-tab-' + next)?.focus();
  }

  const lists: Record<DirectoryView, readonly PublicTournamentEntry[]> = { active, upcoming, archive };
  const empty: Record<DirectoryView, string> = {
    active: 'فعلاً مسابقهٔ فعالی در این فهرست نمایش داده نمی‌شود.',
    upcoming: 'فعلاً مسابقه‌ای برای این بخش اعلام نشده است.',
    archive: 'فعلاً مسابقه‌ای در آرشیو نمایش داده نمی‌شود.',
  };

  return <section className="tournament-directory" aria-labelledby="temporary-competition-entry">
    <h1 id="temporary-competition-entry">مسابقات</h1>
    <div className="tournament-directory__tabs" role="tablist" aria-label="وضعیت مسابقات" ref={tabList}>
      {directoryTabs.map(({ key, label }, index) => <button
        type="button"
        role="tab"
        id={'temporary-tab-' + key}
        aria-controls={'temporary-' + key}
        aria-selected={view === key}
        tabIndex={view === key ? 0 : -1}
        key={key}
        onClick={() => selectTab(key)}
        onKeyDown={event => handleArrow(event, index)}
      >{label}</button>)}
    </div>
    {directoryTabs.map(({ key }) => <section
      key={key}
      role="tabpanel"
      id={'temporary-' + key}
      aria-labelledby={'temporary-tab-' + key}
      aria-busy={key === 'active' && activePending}
      hidden={view !== key}
      tabIndex={0}
    >
      {lists[key].length > 0 ? <TournamentCards entries={lists[key]} knockoutIds={knockoutIds} publicationIds={publicationIds} view={key} /> : key === 'active' && activePending
        ? <p role="status" style={{minHeight:24,margin:'12px 0',textAlign:'center',color:'#c8b58c',fontSize:13}}>در حال بررسی وضعیت مسابقات فعال…</p>
        : <p>{empty[key]}</p>}
      {key === 'active' && view === 'active' && activeContent}
    </section>)}
  </section>;
}
