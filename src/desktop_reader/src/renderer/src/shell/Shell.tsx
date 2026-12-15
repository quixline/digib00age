// The library side of the app: the side menu, the top bar and the screen. While no comic is being read this is
// the whole window. The screens themselves arrive step by step (v2.12 Item 4); until then Home and Folder View show a short note.
import { useEffect, useRef, useState } from 'preact/hooks';
import type { FieldScope, Navigation } from '../../../shared/types.ts';
import { Browse } from '../browse/Browse.tsx';
import { Home } from '../browse/Home.tsx';
import { IssuePage } from '../browse/IssuePage.tsx';
import { FolderView } from '../browse/FolderView.tsx';
import { SeriesPage } from '../browse/SeriesPage.tsx';
import { LocalFiles } from '../local/LocalFiles.tsx';
import { ManageFolders } from '../local/ManageFolders.tsx';
import { useLocal } from '../local/useLocal.ts';
import type { Local } from '../local/useLocal.ts';
import { SettingsDialog } from './SettingsDialog.tsx';
import { SideMenu } from './SideMenu.tsx';
import { TopBar } from './TopBar.tsx';
import { Welcome } from './Welcome.tsx';
import { backFrom, fieldScreen, folderParent, HOME, LOCAL, openingCardOn, resolveScreen, screenKey, searchPlaceholder } from './screens.ts';
import type { Detail, Screen } from './screens.ts';
import { useSettings } from './useSettings.ts';
import './shell.css';

const COLLAPSED_KEY = 'sideMenuCollapsed';
const SEARCH_PAUSE_MS = 260;

interface Props {
  screen: Screen;
  onScreen(screen: Screen): void;
  /** The pages opened over the screen, newest last. Kept by the app so leaving the reader returns to them. */
  detail: Detail[];
  onDetail(detail: Detail[]): void;
  /** Bumped by the app when a comic has been read, so what is shown is asked for again. */
  refresh: number;
}

export function Shell({ screen, onScreen, detail, onDetail, refresh }: Props) {
  const settings = useSettings();
  const server = settings?.server ?? null;

  // The side menu's tabs. Null while the server is being asked.
  const [navigation, setNavigation] = useState<Navigation | null>(null);
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    if (!settings) return;
    let live = true;
    setNavigation(null);
    void window.reader.getNavigation().then((result) => {
      if (!live) return;
      setNavigation(result);
      // A tab the server no longer has can't stay open.
      if (result.online) {
        const now = resolveScreen(screen, result.tabs);
        if (now !== screen) onScreen(now);
      }
    });
    return () => {
      live = false;
    };
    // The screen is read when the answer arrives; asking again for every click would be wasteful.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [server, attempt, settings === null]);

  // The comics on this PC: needed where there is no server (to know whether there is anything to show) and wherever the
  // Local files page is, which includes a server that doesn't answer.
  const noServer = settings !== null && server === null;
  const offline = server !== null && navigation !== null && !navigation.online;
  const local = useLocal(noServer || screen.kind === 'local' || offline);
  const hasLocal = local.snapshot !== null && (local.snapshot.files.length > 0 || local.snapshot.folders.length > 0);
  // No server: Local files, once there is anything on this PC. A server that doesn't answer lands there too, if there is
  // anything to show; otherwise the page says it can't reach the server.
  const shown: Screen = noServer || screen.kind === 'local' || (offline && (hasLocal || local.snapshot === null)) ? LOCAL : screen;

  // Read states changed here (marked read, say): the lists behind the page ask again. The pages themselves already show it.
  const [changes, setChanges] = useState(0);
  const listRefresh = refresh + changes;

  const top = detail.length > 0 ? detail[detail.length - 1] : null;
  const open = (next: Detail) => onDetail([...detail, next]);
  const back = () => onDetail(detail.slice(0, -1));
  // The welcome screen asked for from the Help menu, shown even though there are comics on this PC.
  const [welcomeAsked, setWelcomeAsked] = useState(false);
  const select = (next: Screen) => {
    setWelcomeAsked(false);
    onDetail([]);
    onScreen(next);
  };

  // The list is left where it was while a page is open over it, and found there again on Back.
  const scroller = useRef<HTMLElement>(null);
  const savedScroll = useRef(0);
  const covered = top !== null;
  useEffect(() => {
    const el = scroller.current;
    if (!el) return;
    if (covered) {
      savedScroll.current = el.scrollTop;
      el.scrollTop = 0;
    } else {
      el.scrollTop = savedScroll.current;
    }
  }, [covered]);

  // A genre, format, writer or artist pressed on a series or issue page, and Back from the list it opens. Both are a
  // new list to the eye, so it starts at the top whatever the one behind it was scrolled to.
  const toTop = () => {
    savedScroll.current = 0;
    if (scroller.current) scroller.current.scrollTop = 0;
  };
  const filter = (scope: FieldScope) => {
    toTop();
    const next = fieldScreen(scope, screen, detail);
    onDetail([]);
    onScreen(next);
  };
  const leaveViewAll = () => {
    toTop();
    const back = backFrom(screen);
    onDetail(back.detail);
    onScreen(back.screen);
  };

  // Esc goes back from a page (or from a "view all" page to Home, or up a folder), unless it is being used to leave a field
  // or close a menu. With a search in the field it clears the search first.
  const onViewAll = screen.kind === 'strip';
  const inFolder = screen.kind === 'library' && (screen.path ?? '') !== '';
  useEffect(() => {
    if (!covered && !onViewAll && !inFolder) return;
    const onKey = (event: KeyboardEvent) => {
      const target = event.target as HTMLElement | null;
      if (event.key === 'Escape' && !event.defaultPrevented && !dialogOpen && target?.tagName !== 'INPUT' && target?.getAttribute('role') !== 'listbox') {
        if (covered) back();
        else if (screen.kind === 'library') {
          if (search !== '') setSearch('');
          else onScreen({ ...screen, path: folderParent(screen.path ?? '') });
        } else leaveViewAll();
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  });

  const [collapsed, setCollapsed] = useState(() => localStorage.getItem(COLLAPSED_KEY) === '1');
  function toggleMenu() {
    setCollapsed(!collapsed);
    localStorage.setItem(COLLAPSED_KEY, collapsed ? '0' : '1');
  }

  const [settingsOpen, setSettingsOpen] = useState(false);
  useEffect(() => window.reader.onShowSettings(() => setSettingsOpen(true)), []);
  useEffect(() => window.reader.onShowLocalFiles(() => select(LOCAL)), []);
  useEffect(() => window.reader.onShowWelcome(() => setWelcomeAsked(true)), []);
  useEffect(() => {
    if (server !== null) setWelcomeAsked(false);
  }, [server]);
  const [foldersOpen, setFoldersOpen] = useState(false);
  useEffect(() => window.reader.onShowManageFolders(() => setFoldersOpen(true)), []);
  const dialogOpen = settingsOpen || foldersOpen;

  // The search field is for the screen you are on, so it starts empty on each one, as the web's filters do.
  const [search, setSearch] = useState('');
  // The one time it carries over: typing on Home opens All with what was typed.
  const keepSearch = useRef(false);
  useEffect(() => {
    if (keepSearch.current) keepSearch.current = false;
    else setSearch('');
  }, [screenKey(shown)]);

  // What the screen searches for: the field, once typing has paused. The web waits about a quarter of a second.
  const [query, setQuery] = useState('');
  useEffect(() => {
    const typed = search.trim();
    if (typed === '') {
      setQuery('');
      return;
    }
    const wait = setTimeout(() => setQuery(typed), SEARCH_PAUSE_MS);
    return () => clearTimeout(wait);
  }, [search]);

  // Searching is for the list, so a page open over it gives way to the list's results.
  useEffect(() => {
    if (query !== '' && detail.length > 0) onDetail([]);
  }, [query]);

  // Home has no titles to narrow, and its field says "Search All", so a search from Home opens All.
  useEffect(() => {
    if (query !== '' && shown.kind === 'home') {
      keepSearch.current = true;
      onScreen({ kind: 'browse', list: 'all' });
    }
  }, [query, shown.kind]);

  // Ctrl+F goes to the search field, as on the web.
  const [focusRequest, setFocusRequest] = useState(0);
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if ((event.ctrlKey || event.metaKey) && !event.shiftKey && !event.altKey && event.key.toLowerCase() === 'f' && !dialogOpen) {
        event.preventDefault();
        setFocusRequest((n) => n + 1);
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [dialogOpen]);

  // Without a server nothing can be chosen; while the server is being asked, the menu is left as it is.
  const usable = server !== null && (navigation === null || navigation.online);

  // No server chosen and nothing on this PC yet (or Help > Welcome was chosen): the welcome screen takes the whole window, with Settings still reachable
  // for typing an address. Until the answer about this PC is in, nothing is drawn (a flash of Welcome would be wrong).
  if (settings && noServer && (!hasLocal || welcomeAsked)) {
    return (
      <div class="shell">
        {local.snapshot !== null && <Welcome onConnect={() => setSettingsOpen(true)} onFolderAdded={() => setWelcomeAsked(false)} />}
        {settingsOpen && <SettingsDialog settings={settings} onClose={() => setSettingsOpen(false)} />}
        {foldersOpen && <ManageFolders onClose={() => setFoldersOpen(false)} />}
      </div>
    );
  }

  return (
    <div class="shell framed">
      <TopBar
        placeholder={searchPlaceholder(shown)}
        value={search}
        enabled={usable || shown.kind === 'local'}
        focusRequest={focusRequest}
        collapsed={collapsed}
        homeEnabled={usable}
        onToggle={toggleMenu}
        onHome={() => select(HOME)}
        onSettings={() => setSettingsOpen(true)}
        onChange={setSearch}
      />
      <div class="shell-body">
      <SideMenu
        collapsed={collapsed}
        active={shown}
        tabs={navigation?.tabs ?? []}
        enabled={usable}
        noServer={noServer}
        offline={offline}
        onConnect={() => setSettingsOpen(true)}
        onSelect={select}
      />
      <div class="main">
        <main class="screen" ref={scroller}>
          {top && (
            <DetailPage
              key={top.kind === 'series' ? `s${top.anchor}${top.scope ? `:${top.scope.field}=${top.scope.value ?? ''}` : ''}` : `i${top.id}`}
              detail={top}
              server={server}
              refresh={refresh}
              onBack={back}
              onOpen={open}
              onReplace={(next) => onDetail([...detail.slice(0, -1), next])}
              onChanged={() => setChanges((n) => n + 1)}
              onFilter={filter}
            />
          )}
          <div hidden={covered}>
          <ScreenBody
            screen={shown}
            local={local}
            server={server}
            navigation={navigation}
            titlesPerPage={settings?.titlesPerPage ?? 25}
            query={query}
            onClearSearch={() => setSearch('')}
            onFolder={(path) => screen.kind === 'library' && onScreen({ ...screen, path })}
            onLeaveScope={() => select({ kind: 'browse', list: 'all' })}
            onBack={leaveViewAll}
            onViewAll={select}
            onRetry={() => setAttempt((n) => n + 1)}
            onSettings={() => setSettingsOpen(true)}
            offline={offline}
            onManageFolders={() => setFoldersOpen(true)}
            refresh={listRefresh}
            onOpen={(card) => open(openingCardOn(screen, card))}
          />
          </div>
        </main>
      </div>
      </div>
      {settingsOpen && settings && <SettingsDialog settings={settings} onClose={() => setSettingsOpen(false)} />}
      {foldersOpen && <ManageFolders onClose={() => setFoldersOpen(false)} />}
    </div>
  );
}

interface BodyProps {
  screen: Screen;
  local: Local;
  offline: boolean;
  onManageFolders(): void;
  server: string | null;
  navigation: Navigation | null;
  titlesPerPage: number;
  query: string;
  onClearSearch(): void;
  onFolder(path: string): void;
  onLeaveScope(): void;
  onBack(): void;
  onViewAll(screen: Screen): void;
  refresh: number;
  onOpen(card: { id: number; formatGroup: string; linkAsIssue?: boolean }): void;
  onRetry(): void;
  onSettings(): void;
}

function ScreenBody({ screen, local, offline, onManageFolders, server, navigation, titlesPerPage, query, onClearSearch, onFolder, onLeaveScope, onBack, onViewAll, refresh, onOpen, onRetry, onSettings }: BodyProps) {
  if (screen.kind === 'local') {
    return (
      <LocalFiles
        local={local}
        server={server}
        offline={offline ? { onRetry, onSettings } : null}
        titlesPerPage={titlesPerPage}
        query={query}
        onClearSearch={onClearSearch}
        onManageFolders={onManageFolders}
      />
    );
  }
  if (!server) return null;
  if (!navigation) return <p class="muted note">Connecting to {server}…</p>;
  if (!navigation.online) {
    return (
      <div class="note">
        <h1>Can't reach {server}</h1>
        <p>{navigation.problem}</p>
        <div class="note-actions">
          <button type="button" class="primary" onClick={onRetry}>Retry</button>
          <button type="button" onClick={onSettings}>Open Settings</button>
        </div>
      </div>
    );
  }
  // Browse serves every list and the Libraries tabs that are not Folder View. A new key per screen starts its
  // filters afresh, as the web's do.
  if (screen.kind === 'browse' || screen.kind === 'strip' || (screen.kind === 'library' && screen.tab.viewMode !== 'folder')) {
    return (
      <Browse
        key={screenKey(screen)}
        screen={screen}
        server={server}
        titlesPerPage={titlesPerPage}
        query={query}
        onClearSearch={onClearSearch}
        onLeaveScope={onLeaveScope}
        onBack={onBack}
        refresh={refresh}
        onOpen={onOpen}
      />
    );
  }
  if (screen.kind === 'home') {
    return (
      <Home
        server={server}
        refresh={refresh}
        onOpen={(card) => onOpen({ id: card.id, formatGroup: card.formatGroup })}
        onViewAll={(strip) => strip.scope && onViewAll({ kind: 'strip', title: strip.title, scope: strip.scope })}
      />
    );
  }
  // The one screen left is a Libraries tab in Folder View.
  if (screen.kind !== 'library') return null;
  return (
    <FolderView
      key={screenKey(screen)}
      tab={screen.tab}
      path={screen.path ?? ''}
      server={server}
      titlesPerPage={titlesPerPage}
      query={query}
      onClearSearch={onClearSearch}
      onFolder={onFolder}
      refresh={refresh}
      onOpen={onOpen}
    />
  );
}

interface DetailProps {
  detail: Detail;
  server: string | null;
  refresh: number;
  onBack(): void;
  onOpen(next: Detail): void;
  onReplace(next: Detail): void;
  onChanged(): void;
  onFilter(scope: FieldScope): void;
}

function DetailPage({ detail, server, refresh, onBack, onOpen, onReplace, onChanged, onFilter }: DetailProps) {
  if (!server) return null;
  if (detail.kind === 'series') {
    return <SeriesPage server={server} anchor={detail.anchor} scope={detail.scope} refresh={refresh} onBack={onBack} onOpenIssue={(id) => onOpen({ kind: 'issue', id })} onChanged={onChanged} onFilter={onFilter} />;
  }
  return <IssuePage server={server} id={detail.id} refresh={refresh} onBack={onBack} onNavigate={(id) => onReplace({ kind: 'issue', id })} onChanged={onChanged} onFilter={onFilter} onOpenSeries={(anchor) => onOpen({ kind: 'series', anchor })} />;
}
