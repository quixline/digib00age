// The Local files page (boards 09, 10, 26 to 30): the comics on this PC as a grid, a list or Folder view, with the pills,
// the search the top bar sends it and the details panel. It works with no server, and with one that can't be reached.
import { useEffect, useMemo, useRef, useState } from 'preact/hooks';
import type { LocalFile, LocalFolder } from '../../../shared/types.ts';
import { PageBar } from '../browse/PageBar.tsx';
import { pageCount } from '../browse/organise.ts';
import { Loading } from '../browse/States.tsx';
import { Icon } from '../reader/icons.tsx';
import { FileIcon, FolderIcon, GridIcon } from '../shell/icons.tsx';
import { DetailsPanel } from './DetailsPanel.tsx';
import { LocalSortBar } from './LocalSortBar.tsx';
import { clearLocalAll, LOCAL_ORGANISE_KEY, localFilterOptions, organiseLocal, recallLocalOrganise } from './localsort.ts';
import type { LocalOrganise } from './localsort.ts';
import { FolderLine, FolderTile, LocalCard, LocalRow } from './LocalCards.tsx';
import { addFilesMessage, plainError } from './folders.ts';
import {
  fileCount,
  filterFiles,
  itemCount,
  levelAt,
  parentOf,
  pillsFor,
  placeName,
  ROOT,
  trail,
} from './localfiles.ts';
import type { FolderItem, LevelItem, PillId, Place } from './localfiles.ts';
import type { Local } from './useLocal.ts';
import './local.css';

type View = 'grid' | 'list' | 'folder';
const VIEW_KEY = 'localView';
const recallView = (): View => {
  const saved = localStorage.getItem(VIEW_KEY);
  return saved === 'list' || saved === 'folder' ? saved : 'grid';
};

const NOTICE_MS = 7000;

interface Props {
  local: Local;
  /** The server's address, or null when none is set. */
  server: string | null;
  /**
   * The server was set but didn't answer, or the app has gone offline from Settings ([gone], v2.18 Item 5): a bar over the
   * page says so. Gone offline, its button goes back online.
   */
  offline: { onRetry(): void; onSettings(): void; gone?: boolean; onGoOnline?(): void } | null;
  titlesPerPage: number;
  /** What the top bar's search says (already paused for), or an empty string. */
  query: string;
  onClearSearch(): void;
  onManageFolders(): void;
  /** Where Folder view stands, kept with the app's screens so the mouse's Back and Forward go through folders. */
  place: Place;
  onPlace(place: Place): void;
  /** The folder stood in is gone: the root is shown, and that is not a step. */
  onPlaceGone(): void;
  /** Opens a comic's issue page over this one (v2.18 Item 6); the panel is still open on Back. */
  onIssuePage(file: LocalFile): void;
  /** A page is open over this one: Esc is that page's. */
  covered: boolean;
}

export function LocalFiles({ local, server, offline, titlesPerPage, query, onClearSearch, onManageFolders, place, onPlace, onPlaceGone, onIssuePage, covered }: Props) {
  const snap = local.snapshot;
  const [view, setViewState] = useState<View>(recallView);
  const [pill, setPill] = useState<PillId>('all');
  // The sort bar (v2.18 Item 7), kept on this PC until changed.
  const [bar, setBarState] = useState<LocalOrganise>(() => recallLocalOrganise(localStorage.getItem(LOCAL_ORGANISE_KEY)));
  const setBar = (next: LocalOrganise) => {
    setBarState(next);
    localStorage.setItem(LOCAL_ORGANISE_KEY, JSON.stringify(next));
  };
  const [page, setPage] = useState(1);
  const [selected, setSelected] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const root = useRef<HTMLDivElement>(null);
  const noticeTimer = useRef<ReturnType<typeof setTimeout> | null>(null);

  const say = (text: string | null) => {
    if (noticeTimer.current) clearTimeout(noticeTimer.current);
    setNotice(text);
    if (text) noticeTimer.current = setTimeout(() => setNotice(null), NOTICE_MS);
  };
  useEffect(() => () => void (noticeTimer.current && clearTimeout(noticeTimer.current)), []);

  const files = snap?.files ?? [];
  const folders = snap?.folders ?? [];
  const hasServer = server !== null;
  const pills = useMemo(() => pillsFor(files, hasServer), [files, hasServer]);
  const activePill: PillId = pills.some((p) => p.id === pill) ? pill : 'all';
  // Favourites are the server's: with none set, the button isn't there and keeps nothing out.
  const shownBar = hasServer ? bar : { ...bar, favourites: false };
  const options = useMemo(() => localFilterOptions(files), [files]);
  const filtered = useMemo(() => organiseLocal(filterFiles(files, activePill, query), shownBar), [files, activePill, query, shownBar.sort, shownBar.desc, shownBar.favourites, shownBar.format, shownBar.genre, shownBar.year]);

  // Folder view shows one level at a time; a search looks through every folder, so it shows a plain list.
  const inFolderView = view === 'folder' && query === '';
  const items: LevelItem[] = useMemo(
    () => (inFolderView ? levelAt(filtered, folders, place) : filtered.map((file) => ({ kind: 'file' as const, file }))),
    [inFolderView, filtered, folders, place],
  );
  // A folder that is gone (taken off the list, or empty now) can't be stood in.
  useEffect(() => {
    if (snap && place.tree !== null && !folders.some((f) => f.tree === place.tree)) onPlaceGone();
  }, [folders, place]);
  // A card picked in one folder isn't kept in another.
  useEffect(() => setSelected(null), [place.tree, place.sub]);

  const pages = pageCount(items.length, titlesPerPage);
  const current = Math.min(page, pages);
  const shown = useMemo(() => items.slice((current - 1) * titlesPerPage, current * titlesPerPage), [items, current, titlesPerPage]);
  useEffect(() => setPage(1), [query, activePill, view, place.tree, place.sub, bar]);

  const selectedFile = selected ? filtered.find((f) => f.location === selected) ?? null : null;

  function setView(next: View) {
    setViewState(next);
    localStorage.setItem(VIEW_KEY, next);
    if (next === 'folder') onPlace(ROOT);
  }
  function goTo(next: number) {
    setPage(next);
    root.current?.closest('.screen')?.scrollTo({ top: 0 });
  }
  function openFolder(folder: FolderItem) {
    onPlace(folder.to);
  }

  // Esc closes the panel, then goes up a folder; Back does the same.
  const up = inFolderView ? parentOf(place) : null;
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      const target = event.target as HTMLElement | null;
      if (covered || event.key !== 'Escape' || event.defaultPrevented || target?.tagName === 'INPUT' || document.querySelector('.overlay')) return;
      if (selected) setSelected(null);
      else if (up) onPlace(up);
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [selected, up, onPlace, covered]);

  // --- what the panel and the buttons do ---
  const read = (file: LocalFile) => void window.reader.readLocalFile(file.location);
  async function mark(file: LocalFile, readIt: boolean) {
    const card = await window.reader.markLocalRead(file.location, readIt);
    if (card) local.replace(card);
  }
  async function addFiles() {
    try {
      say(addFilesMessage(await window.reader.addFiles()));
    } catch (error) {
      say(plainError(error));
    }
  }
  async function addFolder() {
    try {
      const { result } = await window.reader.addFolder();
      if (result === 'alreadyIncluded') say('That folder is already included, or is inside one that is.');
    } catch (error) {
      say(plainError(error));
    }
  }

  if (!snap) return <Loading what="Looking at this PC…" />;
  if (!snap.working) {
    return (
      <div class="browse-state">
        <h2>This PC's list can't be kept</h2>
        <p>The place digib00age keeps its list of comics on this PC couldn't be opened, so nothing can be listed or remembered right now. Reading a comic with File &gt; Open file still works.</p>
      </div>
    );
  }

  const scanningFolders = snap.folders.filter((f) => f.scanning);
  const foundSoFar = scanningFolders.reduce((n, f) => n + f.found, 0);
  const away = snap.folders.filter((f) => !f.reachable);
  const empty = files.length === 0;

  let heading = fileCount(filtered.length);
  let eyebrow = 'LOCAL FILES';
  if (inFolderView) {
    eyebrow = trail(place);
    heading = place.tree === null ? fileCount(files.length) : `${placeName(place)} · ${itemCount(items.length)}`;
  }

  return (
    <div class="browse local" ref={root}>
      {offline && server && (
        <div class="offline-bar" role="alert">
          <span class="offline-icon"><Icon size={18}><circle cx="12" cy="12" r="9" /><path d="M12 7v6M12 16.5v.01" /></Icon></span>
          {offline.gone ? (
            <>
              <span class="offline-text">You have gone offline. Showing the comics on this PC.</span>
              <button type="button" class="pill outline small" onClick={offline.onGoOnline}>Go online</button>
            </>
          ) : (
            <>
              <span class="offline-text">Can’t reach <b>{server}</b>. Showing the comics on this PC.</span>
              <button type="button" class="pill outline small" onClick={offline.onRetry}>
                <Icon size={14}><path d="M21 12a9 9 0 1 1-3-6.7L21 8" /><path d="M21 3v5h-5" /></Icon>
                Retry
              </button>
            </>
          )}
          <button type="button" class="pill quiet link small" onClick={offline.onSettings}>Settings…</button>
        </div>
      )}
      <div class="local-body">
        <div class="local-main">
          <header class="folder-head">
            <div>
              <div class="folder-eyebrow">{eyebrow}</div>
              <div class="folder-count">
                {heading}
                {(snap.scanning || snap.pending > 0) && !empty && <span class="spinner small" role="status" aria-label="Checking" />}
              </div>
            </div>
            <div class="head-actions">
              {up && (
                <button type="button" class="folder-back" onClick={() => onPlace(up)}>
                  <Icon size={14} width={2}><path d="M15 6l-6 6 6 6" /></Icon>
                  Back
                </button>
              )}
              <button type="button" class="pill outline small" onClick={() => void addFiles()}>
                <FileIcon size={15} />
                Add file
              </button>
              <button type="button" class="pill outline small" onClick={onManageFolders}>
                <FolderIcon size={15} />
                Manage folders
              </button>
              <div class="view-toggle" role="radiogroup" aria-label="View">
                <ViewButton label="Grid" on={view === 'grid'} onClick={() => setView('grid')}><GridIcon /></ViewButton>
                <ViewButton label="List" on={view === 'list'} onClick={() => setView('list')}>
                  <Icon size={16}><path d="M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01" /></Icon>
                </ViewButton>
                <ViewButton label="Folders" on={view === 'folder'} onClick={() => setView('folder')}><FolderIcon size={16} /></ViewButton>
              </div>
            </div>
          </header>

          {!empty && <LocalSortBar value={shownBar} options={options} server={hasServer} disabled={false} onChange={setBar} />}

          {pills.length > 0 && (
            <div class="pill-row" role="radiogroup" aria-label="Show">
              {pills.map((p) => (
                <button key={p.id} type="button" role="radio" aria-checked={p.id === activePill} class={`status-pill${p.id === activePill ? ' on' : ''}`} onClick={() => setPill(p.id)}>
                  {p.label}
                  <span>{p.count.toLocaleString('en-GB')}</span>
                </button>
              ))}
            </div>
          )}

          {notice && <p class="folder-note" role="status">{notice}</p>}
          {away.length > 0 && (
            <p class="stale" role="status">
              {away.length === 1 ? "One folder can't be reached" : `${away.length} folders can't be reached`}, so {away.length === 1 ? 'its' : 'their'} comics aren't listed. Is the drive connected?{' '}
              <button type="button" class="link" onClick={onManageFolders}>Manage folders</button>
            </p>
          )}

          {empty ? (
            <EmptyState scanning={snap.scanning} found={foundSoFar} folder={scanningFolders[0]} onAddFolder={() => void addFolder()} onAddFiles={() => void addFiles()} />
          ) : items.length === 0 ? (
            <div class="browse-state">
              <h2>{query === '' ? 'Nothing here' : 'No matches'}</h2>
              <p>{query === '' ? 'No comics fit that filter.' : `Nothing on this PC matches “${query}”.`}</p>
              <button type="button" class="primary" onClick={() => {
                if (query !== '') return onClearSearch();
                setPill('all');
                setBar(clearLocalAll(bar));
              }}>
                {query === '' ? 'Show all' : 'Clear search'}
              </button>
            </div>
          ) : (
            <>
              {view === 'list' ? (
                <div class="rows">{shown.map((item) => (item.kind === 'file' ? <LocalRow key={item.file.location} file={item.file} server={hasServer} selected={item.file.location === selected} onSelect={(f) => setSelected(f.location)} onRead={read} showPath /> : <FolderLine key={item.name} folder={item} onOpen={openFolder} />))}</div>
              ) : (
                <div class="grid">
                  {shown.map((item) =>
                    item.kind === 'file' ? (
                      <LocalCard key={item.file.location} file={item.file} server={hasServer} selected={item.file.location === selected} onSelect={(f) => setSelected(f.location)} onRead={read} showPath={view === 'folder' && query !== ''} />
                    ) : (
                      <FolderTile key={item.name} folder={item} onOpen={openFolder} />
                    ),
                  )}
                </div>
              )}
              <PageBar page={current} pages={pages} onPage={goTo} />
            </>
          )}
        </div>
        {selectedFile && (
          <DetailsPanel
            key={selectedFile.location}
            file={selectedFile}
            server={hasServer}
            onRead={read}
            onIssuePage={onIssuePage}
            onMark={mark}
            onShowInFolder={(f) => void window.reader.showInFolder(f.location)}
            onRemove={(f) => {
              setSelected(null);
              void window.reader.removeOpened(f.location);
            }}
            onCheck={() => void window.reader.scanNow()}
            onManageFolders={onManageFolders}
            onClose={() => setSelected(null)}
          />
        )}
      </div>
    </div>
  );
}

function ViewButton({ label, on, onClick, children }: { label: string; on: boolean; onClick(): void; children: preact.ComponentChildren }) {
  return (
    <button type="button" role="radio" aria-checked={on} aria-label={label} title={label} class={on ? 'on' : ''} onClick={onClick}>
      {children}
    </button>
  );
}

function EmptyState({ scanning, found, folder, onAddFolder, onAddFiles }: { scanning: boolean; found: number; folder: LocalFolder | undefined; onAddFolder(): void; onAddFiles(): void }) {
  if (scanning) {
    return (
      <div class="browse-state" role="status">
        <span class="spinner" aria-hidden="true" />
        <h2>Looking through your folders…</h2>
        <p>
          {found.toLocaleString('en-GB')} {found === 1 ? 'comic' : 'comics'} found so far{folder ? ` in ${folder.tree}` : ''}. They appear here as they are found, and you can start reading now.
        </p>
      </div>
    );
  }
  return (
    <div class="browse-state">
      <h2>No comics on this PC yet</h2>
      <p>Add a folder and digib00age lists the comics in it, with covers, where they are. Or add a single file. Nothing is copied or moved.</p>
      <div class="note-actions">
        <button type="button" class="primary" onClick={onAddFolder}>Add a folder…</button>
        <button type="button" onClick={onAddFiles}>Add file</button>
      </div>
    </div>
  );
}

