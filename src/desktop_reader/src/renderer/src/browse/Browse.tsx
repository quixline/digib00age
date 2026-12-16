// Browse: the library's titles as a grid or a list, under the organising bar, a page at a time. Serves All, Series,
// Singles, Unread, Reading, Read and the Libraries tabs that are not Folder View.
import { useEffect, useMemo, useRef, useState } from 'preact/hooks';
import type { LibraryCard } from '../../../shared/types.ts';
import { azLetter, azRail, pageOfLetter } from './az.ts';
import { AzRail, useAzJump } from './AzRail.tsx';
import { GridCard, ListRow } from './CoverCard.tsx';
import { OrganisingBar } from './OrganisingBar.tsx';
import type { View } from './OrganisingBar.tsx';
import { PageBar } from './PageBar.tsx';
import { clearAll, DEFAULT_ORGANISE, filterOptions, groupCards, isFlat, organise, pageCount, screenPool, scopeLabel, titleCount } from './organise.ts';
import { Loading, Trouble } from './States.tsx';
import type { Organise, SortKey } from './organise.ts';
import { useLibrary } from './useLibrary.ts';
import { screenTitle } from '../shell/screens.ts';
import type { Screen } from '../shell/screens.ts';
import lockupForLight from '../images/lockup-dark.png';
import lockupForDark from '../images/lockup-light.png';
import './browse.css';

const VIEW_KEY = 'browseView';

// Grid or list is remembered between runs. The sort and its direction hold from screen to screen while the app is
// open, and start at A–Z each time it is opened. The filters start clear on every screen.
let sortThisRun: { sort: SortKey; desc: boolean } = { sort: DEFAULT_ORGANISE.sort, desc: DEFAULT_ORGANISE.desc };

function recallView(): View {
  return localStorage.getItem(VIEW_KEY) === 'list' ? 'list' : 'grid';
}

interface Props {
  screen: Screen;
  server: string;
  titlesPerPage: number;
  /** What the top bar's search says (already paused for), or an empty string. */
  query: string;
  onClearSearch(): void;
  /** On a "view all" page: leave it for plain All (the chip's ×, Clear All Filters). */
  onLeaveScope(): void;
  /** On a "view all" page: go back to Home. */
  onBack(): void;
  /** Bumped when read states may have changed elsewhere, so the cards are asked for again. */
  refresh: number;
  /** A card was chosen: open its series or issue. */
  onOpen(card: LibraryCard): void;
}

export function Browse({ screen, server, titlesPerPage, query, onClearSearch, onLeaveScope, onBack, refresh, onOpen }: Props) {
  const tabId = screen.kind === 'library' ? screen.tab.id : null;
  const field = screen.kind === 'strip' ? screen.scope : undefined;
  // The server searches every list, so a series counts only its matching issues.
  const { cards, loading, problem, reload } = useLibrary(server, tabId, query, refresh, field);

  const [state, setState] = useState(() => {
    return { bar: { ...DEFAULT_ORGANISE, ...sortThisRun } as Organise, view: recallView() };
  });
  const [page, setPage] = useState(1);
  const root = useRef<HTMLDivElement>(null);
  const jump = useAzJump(root);

  function setBar(bar: Organise) {
    setState({ ...state, bar });
    setPage(1);
    jump.clear();
    sortThisRun = { sort: bar.sort, desc: bar.desc };
  }
  function setView(view: View) {
    setState({ ...state, view });
    localStorage.setItem(VIEW_KEY, view);
  }
  function goTo(next: number) {
    setPage(next);
    jump.clear();
    root.current?.closest('.screen')?.scrollTo({ top: 0 });
  }

  const flat = isFlat(screen);
  const pool = useMemo(() => (cards ? screenPool(screen, cards) : []), [cards, screen]);
  const options = useMemo(() => filterOptions(pool), [pool]);
  const shown = useMemo(() => organise(pool, state.bar), [pool, state.bar]);

  const pages = pageCount(shown.length, titlesPerPage);
  // A page that is gone (fewer titles after a refresh, or a bigger page size) falls back to the last one.
  const current = Math.min(page, pages);
  const onPage = useMemo(() => shown.slice((current - 1) * titlesPerPage, current * titlesPerPage), [shown, current, titlesPerPage]);
  const groups = useMemo(() => groupCards(onPage, state.bar.groupBy), [onPage, state.bar.groupBy]);

  // The rail only while the list runs by name: not while searching, where name matches lead.
  const letters = useMemo(() => (state.bar.sort === 'alpha' && query === '' ? shown.map((c) => azLetter(c.name)) : []), [shown, state.bar.sort, query]);
  const rail = azRail(letters, state.bar.desc);
  const target = jump.picked ? groups.flatMap((g) => g.cards).find((c) => azLetter(c.name) === jump.picked)?.id : undefined;
  function jumpTo(letter: string) {
    setPage(pageOfLetter(letters, letter, titlesPerPage));
    jump.pick(letter);
  }

  // A new search starts again at the first page.
  useEffect(() => {
    setPage(1);
    jump.clear();
  }, [query]);

  // Moving to another page of a library that has just been refreshed should not leave the reader mid-scroll.
  useEffect(() => {
    if (page !== current) setPage(current);
  }, [page, current]);

  if (!cards) {
    if (problem) return <Trouble server={server} problem={problem} onRetry={reload} />;
    return <Loading what="Loading the library…" />;
  }

  const filtered = shown.length === 0;
  return (
    <div class="browse" ref={root}>
      {rail && <AzRail rail={rail} here={new Set(onPage.map((c) => azLetter(c.name)))} picked={jump.picked} onJump={jumpTo} />}
      {field && (
        <div class="back-row">
          <button type="button" class="pill-btn" onClick={onBack}>
            ← {screen.kind === 'strip' && screen.from ? 'Back' : 'Home'}
          </button>
        </div>
      )}
      <header class="browse-head">
        <h1>{screenTitle(screen)}</h1>
        <span class="browse-count">{titleCount(shown, flat)}</span>
        {loading && <span class="spinner small" role="status" aria-label="Updating" />}
      </header>
      {problem && (
        <p class="stale" role="alert">
          Couldn't update from the server, so these are the titles from the last time it answered. <button type="button" class="link" onClick={reload}>Retry</button>
        </p>
      )}
      <OrganisingBar
        value={state.bar}
        options={options}
        view={state.view}
        disabled={pool.length === 0 && query === ''}
        search={query}
        onClearSearch={onClearSearch}
        scope={field ? { label: scopeLabel(field), onClear: onLeaveScope } : undefined}
        onChange={setBar}
        onView={setView}
      />
      {pool.length === 0 && query === '' ? (
        <div class="browse-state">
          <h2>{screen.kind === 'browse' && screen.list === 'all' ? 'Your library is empty' : `Nothing in ${screenTitle(screen)} yet`}</h2>
          <p>Titles will show here once the server has some to show.</p>
        </div>
      ) : filtered ? (
        <div class="browse-state">
          <picture>
            <source srcset={lockupForDark} media="(prefers-color-scheme: dark)" />
            <img class="state-logo" src={lockupForLight} alt="" />
          </picture>
          <h2>No results</h2>
          <p>{query === '' ? 'Nothing matches the filters you have set.' : 'Nothing matches your search and the filters you have set.'}</p>
          <button type="button" class="primary" onClick={() => {
            setBar(clearAll(state.bar));
            onClearSearch();
            if (field) onLeaveScope();
          }}>Clear All Filters</button>
        </div>
      ) : (
        <>
          {groups.map((group) => (
            <section key={group.name || 'all'} class="group">
              {state.bar.groupBy && (
                <h2 class="group-head">
                  {group.name}
                  <span>{titleCount(group.cards, flat).toLowerCase()}</span>
                </h2>
              )}
              {state.view === 'grid' ? (
                <div class="grid">{group.cards.map((card) => <GridCard key={card.id} card={card} onOpen={onOpen} target={card.id === target} />)}</div>
              ) : (
                <div class="rows">{group.cards.map((card) => <ListRow key={card.id} card={card} onOpen={onOpen} target={card.id === target} />)}</div>
              )}
            </section>
          ))}
          <PageBar page={current} pages={pages} onPage={goTo} />
        </>
      )}
    </div>
  );
}
