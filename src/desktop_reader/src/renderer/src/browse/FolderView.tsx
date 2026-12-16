// Folder View: a folder-based Libraries tab, one level at a time. Folders come first (a cover, a name, years and an issue
// count), then the comics directly in the folder, under the organising bar (no Group by, no Pages sort: MENU_BAR_SPEC §3).
// Typing in the search field swaps the level for a flat list of matches from anywhere in the library, each with where it is.
import { useEffect, useMemo, useRef, useState } from 'preact/hooks';
import type { FolderContents, FolderFile, LibraryCard, LibraryTab } from '../../../shared/types.ts';
import { azLetter, azRail, pageOfLetter } from './az.ts';
import { AzRail, useAzJump } from './AzRail.tsx';
import { ChevronLeft } from '../reader/icons.tsx';
import { FolderCard, FolderRow, GridCard, ListRow } from './CoverCard.tsx';
import { OrganisingBar } from './OrganisingBar.tsx';
import type { View } from './OrganisingBar.tsx';
import { PageBar } from './PageBar.tsx';
import { clearAll, DEFAULT_ORGANISE, filterOptions, FOLDER_SORTS, folderFileAsCard, itemCount, organiseFolder, pageCount } from './organise.ts';
import type { Organise, SortKey } from './organise.ts';
import { Loading, Trouble } from './States.tsx';
import { useRemote } from './useRemote.ts';
import { folderChild, folderParent } from '../shell/screens.ts';
import './browse.css';

const VIEW_KEY = 'browseView';

// As Browse: grid or list is remembered between runs; the sort holds while the app is open; filters start clear.
let sortThisRun: { sort: SortKey; desc: boolean } = { sort: DEFAULT_ORGANISE.sort, desc: DEFAULT_ORGANISE.desc };

interface Props {
  tab: LibraryTab;
  /** Where in the library: names joined by "/", '' for the root. */
  path: string;
  server: string;
  titlesPerPage: number;
  /** What the top bar's search says (already paused for), or an empty string. */
  query: string;
  onClearSearch(): void;
  /** Go to a folder in this library. */
  onFolder(path: string): void;
  /** Bumped when read states may have changed elsewhere, so what is shown is asked for again. */
  refresh: number;
  /** A comic was chosen: open its issue page. */
  onOpen(card: LibraryCard): void;
}

export function FolderView({ tab, path, server, titlesPerPage, query, onClearSearch, onFolder, refresh, onOpen }: Props) {
  const searching = query !== '';
  const level = useRemote<FolderContents>(`${server}|folder|${tab.id}|${path}`, () => window.reader.getFolder(tab.id, path), refresh);
  const found = useRemote<FolderFile[]>(
    `${server}|foldersearch|${tab.id}|${query}`,
    () => (searching ? window.reader.getFolderSearch(tab.id, query) : Promise.resolve([])),
    refresh,
  );

  const [bar, setBarState] = useState<Organise>({ ...DEFAULT_ORGANISE, ...sortThisRun });
  const [view, setViewState] = useState<View>(() => (localStorage.getItem(VIEW_KEY) === 'list' ? 'list' : 'grid'));
  const [page, setPage] = useState(1);
  const root = useRef<HTMLDivElement>(null);
  const jump = useAzJump(root);

  function setBar(next: Organise) {
    setBarState(next);
    setPage(1);
    jump.clear();
    sortThisRun = { sort: next.sort, desc: next.desc };
  }
  function setView(next: View) {
    setViewState(next);
    localStorage.setItem(VIEW_KEY, next);
  }

  function goTo(next: number) {
    setPage(next);
    jump.clear();
    root.current?.closest('.screen')?.scrollTo({ top: 0 });
  }

  // A new folder or search starts at the top of the first page.
  useEffect(() => {
    setPage(1);
    jump.clear();
    root.current?.closest('.screen')?.scrollTo({ top: 0 });
  }, [path, query, tab.id]);

  const data = searching ? found.data : level.data;
  const files = useMemo(() => (searching ? (found.data ?? []).map((f) => folderFileAsCard(f, tab.name)) : (level.data?.files ?? []).map((f) => folderFileAsCard(f))), [searching, found.data, level.data, tab.name]);
  const folders = searching ? [] : (level.data?.folders ?? []);
  const options = useMemo(() => filterOptions(files), [files]);
  const shown = useMemo(() => organiseFolder(folders, files, bar), [folders, files, bar]);

  // Folders first, then comics, a page at a time.
  const total = shown.folders.length + shown.files.length;
  const pages = pageCount(total, titlesPerPage);
  const current = Math.min(page, pages);
  const from = (current - 1) * titlesPerPage;
  const pageFolders = shown.folders.slice(from, from + titlesPerPage);
  const pageFiles = shown.files.slice(Math.max(0, from - shown.folders.length), Math.max(0, from + titlesPerPage - shown.folders.length));
  useEffect(() => {
    if (page !== current) setPage(current);
  }, [page, current]);

  // Folders first, then comics, as they are listed.
  const letters = bar.sort === 'alpha' && !searching ? [...shown.folders, ...shown.files].map((item) => azLetter(item.name)) : [];
  const rail = azRail(letters, bar.desc && shown.folders.length === 0);
  const targetFolder = jump.picked ? pageFolders.find((f) => azLetter(f.name) === jump.picked)?.name : undefined;
  const targetFile = jump.picked && targetFolder === undefined ? pageFiles.find((f) => azLetter(f.name) === jump.picked)?.id : undefined;
  function jumpTo(letter: string) {
    setPage(pageOfLetter(letters, letter, titlesPerPage));
    jump.pick(letter);
  }

  const remote = searching ? found : level;
  if (!data) {
    if (remote.problem) return <Trouble server={server} problem={remote.problem} onRetry={remote.reload} />;
    return <Loading what={searching ? 'Searching…' : 'Loading the folder…'} />;
  }

  const name = path === '' || searching ? tab.name : path.slice(path.lastIndexOf('/') + 1);
  const nothing = searching ? files.length === 0 : folders.length === 0 && files.length === 0;
  const leave = () => {
    setBar(clearAll(bar));
    onClearSearch();
  };

  return (
    <div class="browse folder-view" ref={root}>
      {rail && <AzRail rail={rail} here={new Set([...pageFolders, ...pageFiles].map((item) => azLetter(item.name)))} picked={jump.picked} onJump={jumpTo} />}
      <header class="folder-head">
        <div>
          <div class="folder-eyebrow">{name}</div>
          <div class="folder-count">
            {itemCount(shown.folders.length, shown.files.length)}
            {remote.loading && <span class="spinner small" role="status" aria-label="Updating" />}
          </div>
        </div>
        {path !== '' && !searching && (
          <button type="button" class="folder-back" onClick={() => onFolder(folderParent(path))}>
            <ChevronLeft size={14} />
            Back
          </button>
        )}
      </header>
      {remote.problem && (
        <p class="stale" role="alert">
          Couldn't update from the server, so this is what it showed last time. <button type="button" class="link" onClick={remote.reload}>Retry</button>
        </p>
      )}
      {searching && <p class="folder-note">Search results for “{query}” in {tab.name}, from every folder in this library</p>}
      <OrganisingBar
        value={bar}
        options={options}
        view={view}
        disabled={nothing && !searching}
        search={query}
        onClearSearch={onClearSearch}
        noGroup
        sorts={FOLDER_SORTS}
        onChange={setBar}
        onView={setView}
      />
      {nothing ? (
        <div class="browse-state">
          <h2>{searching ? 'No matches' : path === '' ? `Nothing in ${tab.name} yet` : 'This folder is empty'}</h2>
          <p>{searching ? `Nothing in ${tab.name} matches “${query}”.` : 'Comics will show here once the server has some to show.'}</p>
        </div>
      ) : total === 0 ? (
        <div class="browse-state">
          <h2>No results</h2>
          <p>Nothing matches the filters you have set.</p>
          <button type="button" class="primary" onClick={leave}>Clear All Filters</button>
        </div>
      ) : (
        <>
          {view === 'grid' ? (
            <div class="grid">
              {pageFolders.map((f) => <FolderCard key={`f:${f.name}`} folder={f} onOpen={(folder) => onFolder(folderChild(path, folder.name))} target={f.name === targetFolder} />)}
              {pageFiles.map((card) => <GridCard key={card.id} card={card} onOpen={onOpen} target={card.id === targetFile} />)}
            </div>
          ) : (
            <div class="rows">
              {pageFolders.map((f) => <FolderRow key={`f:${f.name}`} folder={f} onOpen={(folder) => onFolder(folderChild(path, folder.name))} target={f.name === targetFolder} />)}
              {pageFiles.map((card) => <ListRow key={card.id} card={card} onOpen={onOpen} target={card.id === targetFile} />)}
            </div>
          )}
          <PageBar page={current} pages={pages} onPage={goTo} />
        </>
      )}
    </div>
  );
}
