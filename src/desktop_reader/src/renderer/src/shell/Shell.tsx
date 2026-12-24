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
import { LocalIssuePage } from '../local/LocalIssuePage.tsx';
import { ROOT } from '../local/localfiles.ts';
import type { Place } from '../local/localfiles.ts';
import { ManageFolders } from '../local/ManageFolders.tsx';
import { useLocal } from '../local/useLocal.ts';
import type { Local } from '../local/useLocal.ts';
import type { LocalFile } from '../../../shared/types.ts';
import { Guide } from './Guide.tsx';
import { SettingsDialog } from './SettingsDialog.tsx';
import { SideMenu } from './SideMenu.tsx';
import { TopBar } from './TopBar.tsx';
import { Welcome } from './Welcome.tsx';
import { back as goBack, forward as goForward, replace, returnTo, spotKey, visit } from './history.ts';
import type { History, Spot } from './history.ts';
import { backFrom, detailKey, fieldScreen, folderParent, HOME, LOCAL, localIssueDetail, openingCardOn, resolveScreen, screenKey, searchPlaceholder } from './screens.ts';
import type { Detail, Screen } from './screens.ts';
import { useMouseNav } from './useMouseNav.ts';
import { useSettings } from './useSettings.ts';
import './shell.css';

const COLLAPSED_KEY = 'sideMenuCollapsed';
const SEARCH_PAUSE_MS = 260;

interface Props {
  /** Where you are and have been, kept by the app so leaving the reader returns there. */
  history: History;
  onHistory(change: (history: History) => History): void;
  /** Bumped by the app when a comic has been read, so what is shown is asked for again. */
  refresh: number;
}

export function Shell({ history, onHistory, refresh }: Props) {
  const settings = useSettings();
  const server = settings?.server ?? null;
  // Gone offline from Settings (v2.18 Item 5): the app behaves as with a server that doesn't answer, and says why.
  const goneOffline = server !== null && settings?.offline === true;
  const goOnline = () => void window.reader.updateSettings({ offline: false });
  const { screen, detail } = history.now;
  const welcomeAsked = history.now.welcome === true;
  const guideAsked = history.now.guide === true;
  // Ways of moving: a new step, a Back shown on the page, and a change that is not a step at all.
  const go = (to: Spot) => onHistory((h) => visit(h, to));
  const goBackTo = (to: Spot) => onHistory((h) => returnTo(h, to));
  const swap = (to: Spot) => onHistory((h) => replace(h, to));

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
        onHistory((h) => {
          const now = resolveScreen(h.now.screen, result.tabs);
          return now === h.now.screen ? h : replace(h, { ...h.now, screen: now });
        });
      }
    });
    return () => {
      live = false;
    };
    // The screen is read when the answer arrives; asking again for every click would be wasteful.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [server, goneOffline, attempt, settings === null]);

  // The comics on this PC: needed where there is no server (to know whether there is anything to show) and wherever the
  // Local files page is, which includes a server that doesn't answer.
  const noServer = settings !== null && server === null;
  const offline = server !== null && navigation !== null && !navigation.online;
  const local = useLocal(noServer || screen.kind === 'local' || offline || detail.some((d) => d.kind === 'local'));
  const hasLocal = local.snapshot !== null && (local.snapshot.files.length > 0 || local.snapshot.folders.length > 0);
  // No server: Local files, once there is anything on this PC. A server that doesn't answer lands there too, if there is
  // anything to show; otherwise the page says it can't reach the server.
  const shown: Screen = screen.kind === 'local' ? screen : noServer || (offline && (hasLocal || local.snapshot === null)) ? LOCAL : screen;

  // Read states changed here (marked read, say): the lists behind the page ask again. The pages themselves already show it.
  const [changes, setChanges] = useState(0);
  const listRefresh = refresh + changes;

  const top = detail.length > 0 ? detail[detail.length - 1] : null;
  const open = (next: Detail) => go({ screen, detail: [...detail, next] });
  const back = () => goBackTo({ screen, detail: detail.slice(0, -1) });
  // Choosing what is already on the page (Local files, when it is standing in for Home) is no step.
  const select = (next: Screen) => {
    const to = { screen: next, detail: [] };
    if (spotKey({ ...history.now, screen: shown, detail }) === spotKey(to)) swap(to);
    else go(to);
  };
  const openFolder = (path: string) => screen.kind === 'library' && goBackTo({ screen: { ...screen, path }, detail: [] });
  const openLocalFolder = (folder: Place) => goBackTo({ screen: { kind: 'local', folder }, detail: [] });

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
    go({ screen: fieldScreen(scope, screen, detail), detail: [] });
  };
  const leaveViewAll = () => {
    toTop();
    goBackTo(backFrom(screen));
  };

  // Esc goes back from a page (or from a "view all" page to Home, or up a folder), unless it is being used to leave a field
  // or close a menu. With a search in the field it clears the search first.
  const onViewAll = screen.kind === 'strip';
  const inFolder = screen.kind === 'library' && (screen.path ?? '') !== '';
  useEffect(() => {
    if (welcomeAsked || guideAsked || (!covered && !onViewAll && !inFolder)) return;
    const onKey = (event: KeyboardEvent) => {
      const target = event.target as HTMLElement | null;
      if (event.key === 'Escape' && !event.defaultPrevented && !dialogOpen && target?.tagName !== 'INPUT' && target?.getAttribute('role') !== 'listbox') {
        if (covered) back();
        else if (screen.kind === 'library') {
          if (search !== '') setSearch('');
          else openFolder(folderParent(screen.path ?? ''));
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
  const [foldersOpen, setFoldersOpen] = useState(false);
  useEffect(() => window.reader.onShowManageFolders(() => setFoldersOpen(true)), []);
  const dialogOpen = settingsOpen || foldersOpen;

  // The mouse's Back closes a dialog before it goes anywhere; neither button moves on while one is open.
  useMouseNav(
    () => {
      if (settingsOpen) setSettingsOpen(false);
      else if (foldersOpen) setFoldersOpen(false);
      else onHistory(goBack);
    },
    () => {
      if (!dialogOpen) onHistory(goForward);
    },
  );

  // The Welcome screen asked for while there is a server goes back with its Back button or Esc. Without a server it is
  // where the app starts, and File > Local files leaves it.
  const leaveWelcome = server === null ? undefined : () => goBackTo({ ...history.now, welcome: false });
  useEffect(() => {
    if (!welcomeAsked || guideAsked || !leaveWelcome) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape' && !event.defaultPrevented && !dialogOpen) leaveWelcome();
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  });

  // The User guide goes back with its Back button or Esc, to whatever it was asked for over.
  const leaveGuide = () => goBackTo({ ...history.now, guide: false });
  useEffect(() => {
    if (!guideAsked) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape' && !event.defaultPrevented && !dialogOpen) leaveGuide();
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  });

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
    if (query !== '' && detail.length > 0) swap({ screen, detail: [] });
  }, [query]);

  // Home has no titles to narrow, and its field says "Search All", so a search from Home opens All.
  useEffect(() => {
    if (query !== '' && shown.kind === 'home') {
      keepSearch.current = true;
      go({ screen: { kind: 'browse', list: 'all' }, detail: [] });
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

  // No server chosen and nothing on this PC yet, or Help > Welcome was chosen: the welcome screen takes the whole window,
  // with Settings still reachable for typing an address. With no server, nothing is drawn until the answer about this
  // PC is in (a flash of Welcome would be wrong).
  // The guide, asked for while nothing is set up, takes the window the same way: there is no menu to put beside it.
  const nothingYet = noServer && !hasLocal;
  if (settings && (nothingYet || (welcomeAsked && !guideAsked))) {
    return (
      <div class="shell">
        {(!noServer || local.snapshot !== null) &&
          (guideAsked ? (
            <Guide onBack={leaveGuide} />
          ) : (
            <Welcome
              onBack={leaveWelcome}
              onConnect={() => setSettingsOpen(true)}
              onFolderAdded={() => welcomeAsked && swap({ ...history.now, welcome: false })}
            />
          ))}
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
        enabled={!guideAsked && (usable || shown.kind === 'local')}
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
        active={guideAsked ? null : shown}
        tabs={navigation?.tabs ?? []}
        enabled={usable}
        noServer={noServer}
        offline={offline}
        onConnect={() => setSettingsOpen(true)}
        onSelect={select}
      />
      <div class="main">
        {guideAsked && <Guide onBack={leaveGuide} />}
        {/* Kept, hidden, under the guide: its filters and place are there on Back. */}
        <main class="screen" ref={scroller} hidden={guideAsked}>
          {top && (
            <DetailPage
              key={detailKey(top)}
              detail={top}
              local={local}
              server={server}
              refresh={refresh}
              onBack={back}
              onOpen={open}
              onReplace={(next) => swap({ screen, detail: [...detail.slice(0, -1), next] })}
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
            onFolder={openFolder}
            onLocalFolder={openLocalFolder}
            onLocalFolderGone={() => swap({ screen: { kind: 'local' }, detail })}
            onLeaveScope={() => select({ kind: 'browse', list: 'all' })}
            onBack={leaveViewAll}
            onViewAll={select}
            onRetry={() => setAttempt((n) => n + 1)}
            onSettings={() => setSettingsOpen(true)}
            offline={offline}
            goneOffline={goneOffline}
            onGoOnline={goOnline}
            onManageFolders={() => setFoldersOpen(true)}
            onIssuePage={(file) => open(localIssueDetail(file, server !== null && navigation?.online === true))}
            covered={covered}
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
  goneOffline: boolean;
  onGoOnline(): void;
  onManageFolders(): void;
  onIssuePage(file: LocalFile): void;
  covered: boolean;
  server: string | null;
  navigation: Navigation | null;
  titlesPerPage: number;
  query: string;
  onClearSearch(): void;
  onFolder(path: string): void;
  onLocalFolder(folder: Place): void;
  onLocalFolderGone(): void;
  onLeaveScope(): void;
  onBack(): void;
  onViewAll(screen: Screen): void;
  refresh: number;
  onOpen(card: { id: number; formatGroup: string; linkAsIssue?: boolean }): void;
  onRetry(): void;
  onSettings(): void;
}

function ScreenBody({ screen, local, offline, goneOffline, onGoOnline, onManageFolders, onIssuePage, covered, server, navigation, titlesPerPage, query, onClearSearch, onFolder, onLocalFolder, onLocalFolderGone, onLeaveScope, onBack, onViewAll, refresh, onOpen, onRetry, onSettings }: BodyProps) {
  if (screen.kind === 'local') {
    return (
      <LocalFiles
        local={local}
        server={server}
        offline={offline ? { onRetry, onSettings, gone: goneOffline, onGoOnline } : null}
        titlesPerPage={titlesPerPage}
        query={query}
        onClearSearch={onClearSearch}
        onManageFolders={onManageFolders}
        place={screen.folder ?? ROOT}
        onPlace={onLocalFolder}
        onPlaceGone={onLocalFolderGone}
        onIssuePage={onIssuePage}
        covered={covered}
      />
    );
  }
  if (!server) return null;
  if (!navigation) return <p class="muted note">Connecting to {server}…</p>;
  if (!navigation.online && goneOffline) {
    return (
      <div class="note">
        <h1>You have gone offline</h1>
        <p>The app won't contact your server until you go online again.</p>
        <div class="note-actions">
          <button type="button" class="primary" onClick={onGoOnline}>Go online</button>
          <button type="button" onClick={onSettings}>Open Settings</button>
        </div>
      </div>
    );
  }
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
  local: Local;
  server: string | null;
  refresh: number;
  onBack(): void;
  onOpen(next: Detail): void;
  onReplace(next: Detail): void;
  onChanged(): void;
  onFilter(scope: FieldScope): void;
}

function DetailPage({ detail, local, server, refresh, onBack, onOpen, onReplace, onChanged, onFilter }: DetailProps) {
  if (detail.kind === 'local') {
    const file = local.snapshot?.files.find((f) => f.location === detail.location) ?? null;
    return (
      <LocalIssuePage
        file={file}
        server={server !== null}
        onBack={onBack}
        onRead={(f) => void window.reader.readLocalFile(f.location)}
        onMark={async (f, read) => {
          const card = await window.reader.markLocalRead(f.location, read);
          if (card) local.replace(card);
        }}
      />
    );
  }
  if (!server) return null;
  if (detail.kind === 'series') {
    return <SeriesPage server={server} anchor={detail.anchor} scope={detail.scope} refresh={refresh} onBack={onBack} onOpenIssue={(id) => onOpen({ kind: 'issue', id })} onChanged={onChanged} onFilter={onFilter} />;
  }
  return <IssuePage server={server} id={detail.id} refresh={refresh} onBack={onBack} onNavigate={(id) => onReplace({ kind: 'issue', id })} onChanged={onChanged} onFilter={onFilter} onOpenSeries={(anchor) => onOpen({ kind: 'series', anchor })} />;
}
