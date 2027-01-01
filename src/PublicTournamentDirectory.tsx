import {directoryTournamentLink} from './engineNavigation';
import { persianDisplayText } from './persianDisplayText';
import React, { useEffect, useRef, useState } from 'react';
import './publicTournamentDirectory.css';
import { fetchTournamentApi } from './tournamentApi';
import { publicPublicationIds, publicCompletedPublicationIds, publicDirectoryDisplayState } from './publishedTournament';

type TournamentState = 'upcoming' | 'published' | 'registration' | 'active' | 'archive' | 'cancelled';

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
  published: { status: 'ثبت‌نام بسته', action: 'مشاهدهٔ مسابقه' },
  registration: { status: 'ثبت‌نام باز', action: 'ثبت‌نام' },
  active: { status: 'در حال برگزاری', action: 'مشاهدهٔ مسابقه' },
  archive: { status: 'پایان‌یافته', action: 'مشاهدهٔ مسابقه' },
  cancelled: { status: 'لغو شده', action: 'مشاهدهٔ مسابقه' },
};

function TournamentCards({ entries, publicationIds, view }: { entries: readonly PublicTournamentEntry[]; publicationIds: ReadonlySet<string>; view:DirectoryView }) {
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
          <a className="tournament-directory__action" href={directoryTournamentLink(entry.href,entry.knockoutId,entry.state,view,publicationIds)} aria-label={action + '، ' + persianDisplayText(entry.title)}>{action}</a>
        </div>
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

export function TournamentDirectoryEntry({ entries, activePending, activeContent, separateArchive=false, betweenContent }: {
  entries: readonly PublicTournamentEntry[];
  activePending: boolean;
  activeContent?: React.ReactNode;
  separateArchive?: boolean;
  betweenContent?: React.ReactNode;
}) {
  const [view, setView] = useState(viewFromHash);
  const tabs=separateArchive?directoryTabs.filter(t=>t.key!=='archive'):directoryTabs;
  const panelView=separateArchive&&view==='archive'?'active':view;
  const [archiveOpen,setArchiveOpen]=useState(()=>viewFromHash()==='archive');
  const archiveRef=useRef<HTMLDetailsElement>(null);
  const [publicationIds, setPublicationIds] = useState<Set<string>>(new Set());
  const [completedPublicationIds, setCompletedPublicationIds] = useState<Set<string>>(new Set());
  const tabList = useRef<HTMLDivElement>(null);
  const displayEntries = entries.map(entry=>({...entry,state:publicDirectoryDisplayState(entry.state,entry.knockoutId,completedPublicationIds)}));
  const active = displayEntries.filter(entry => entry.state === 'published' || entry.state === 'registration' || entry.state === 'active');
  const upcoming = displayEntries.filter(entry => entry.state === 'upcoming');
  const archive = displayEntries.filter(entry => entry.state === 'archive'||entry.state === 'cancelled');

  useEffect(() => {
    const sync = () => {const next=viewFromHash();setView(next);if(next==='archive')setArchiveOpen(true);};
    window.addEventListener('hashchange', sync);window.addEventListener('popstate', sync);
    return () => {window.removeEventListener('hashchange', sync);window.removeEventListener('popstate', sync);};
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
        const value = await response.json();
        if (active && !controller.signal.aborted) {
          setPublicationIds(publicPublicationIds(value));
          setCompletedPublicationIds(publicCompletedPublicationIds(value));
        }
      } catch {
        if (active && !controller.signal.aborted) { setPublicationIds(new Set()); setCompletedPublicationIds(new Set()); }
      }
    }
    void refreshPublications();
    const refreshVisible=()=>{if(!document.hidden)void refreshPublications();};
    const timer=window.setInterval(refreshVisible,30_000);
    window.addEventListener('focus', refreshVisible);
    return () => { active = false; request?.abort(); window.clearInterval(timer); window.removeEventListener('focus', refreshVisible); };
  }, []);

  function selectTab(next: DirectoryView) {
    setView(next);
    window.history.replaceState(window.history.state, '', '#temporary-' + next);
  }

  function handleArrow(event: React.KeyboardEvent<HTMLButtonElement>, index: number) {
    let nextIndex: number;
    switch (event.key) {
      case 'ArrowLeft': nextIndex = (index + 1) % tabs.length; break;
      case 'ArrowRight': nextIndex = (index + tabs.length - 1) % tabs.length; break;
      case 'Home': nextIndex = 0; break;
      case 'End': nextIndex = tabs.length - 1; break;
      default: return;
    }
    event.preventDefault();
    const next = tabs[nextIndex].key;
    selectTab(next);
    tabList.current?.querySelector<HTMLButtonElement>('#temporary-tab-' + next)?.focus();
  }

  const lists: Record<DirectoryView, readonly PublicTournamentEntry[]> = { active, upcoming, archive };
  const empty: Record<DirectoryView, string> = {
    active: 'فعلاً مسابقهٔ فعالی در این فهرست نمایش داده نمی‌شود.',
    upcoming: 'فعلاً مسابقه‌ای برای این بخش اعلام نشده است.',
    archive: 'فعلاً مسابقه‌ای در آرشیو نمایش داده نمی‌شود.',
  };

  return <section className={'tournament-directory'+(separateArchive?' arena-directory':'')} aria-labelledby="temporary-competition-entry">
    <h1 id="temporary-competition-entry">{separateArchive?'مسابقات فعال و آینده':'مسابقات'}</h1>
    <div className="tournament-directory__tabs" role="tablist" aria-label="وضعیت مسابقات" ref={tabList}>
      {tabs.map(({ key, label }, index) => <button
        type="button"
        role="tab"
        id={'temporary-tab-' + key}
        aria-controls={'temporary-' + key}
        aria-selected={panelView === key}
        tabIndex={panelView === key ? 0 : -1}
        key={key}
        onClick={() => selectTab(key)}
        onKeyDown={event => handleArrow(event, index)}
      >{label}</button>)}
    </div>
    {tabs.map(({ key }) => <section
      key={key}
      role="tabpanel"
      id={'temporary-' + key}
      aria-labelledby={'temporary-tab-' + key}
      aria-busy={key === 'active' && activePending}
      hidden={panelView !== key}
      tabIndex={0}
    >
      {lists[key].length > 0 ? <TournamentCards entries={lists[key]} publicationIds={publicationIds} view={key} /> : key === 'active' && activePending
        ? <p role="status" style={{minHeight:24,margin:'12px 0',textAlign:'center',color:'#c8b58c',fontSize:13}}>در حال بررسی وضعیت مسابقات فعال…</p>
        : <p>{empty[key]}</p>}
      {key === 'active' && panelView === 'active' && activeContent}
    </section>)}
    {separateArchive&&<>{betweenContent}<details ref={archiveRef} id="temporary-archive" className="arena-disclosure" open={archiveOpen} onToggle={e=>{const open=e.currentTarget.open;setArchiveOpen(open)}}><summary>آرشیو مسابقات <span>{archive.length.toLocaleString('fa-IR')} مسابقه</span></summary>{archive.length?<TournamentCards entries={archive} publicationIds={publicationIds} view="archive"/>:<p>{empty.archive}</p>}</details></>}
  </section>;
}
