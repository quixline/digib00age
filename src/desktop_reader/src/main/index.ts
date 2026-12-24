// The Electron part: the windows, the menu and the wiring. Behaviour lives in modules beside this one.
import { app, BrowserWindow, clipboard, dialog, ipcMain, Menu, nativeTheme, net, protocol, session, shell } from 'electron';
import { existsSync, mkdirSync } from 'node:fs';
import { stat } from 'node:fs/promises';
import { release, type } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { log, runningLog, startLog } from '../../../electron_shared/error-log.ts';
import { denyAllPermissions, switchOffSpellChecker, guardIpc, isOwnPage, senderIsOwnPage } from '../../../electron_shared/hardening.ts';
import { createJsonFile } from '../../../electron_shared/json-file.ts';
import { downloadsFolder } from '../../../electron_shared/launcher-downloads.ts';
import { reportLink } from '../../../electron_shared/report-link.ts';
import { RELEASES_PAGE, judge, safeReleaseUrl, type UpdateOutcome } from '../../../electron_shared/updates.ts';
import { fetchUpdates, pingDetails, ShownError, useFetch } from '../../../electron_shared/server-request.ts';
import type { AddFilesResult, AddFolderResult, AppInfo, DropResult, FieldScope, LocalFolder, LocalSnapshot, OpenComic } from '../shared/types.ts';
import { comicInArgv } from './library/argv.ts';
import { CoverWindow } from './library/cover-window.ts';
import { COVER_WIDTH, CoverStore } from './library/covers.ts';
import { DeviceStore } from './library/device-store.ts';
import type { DeviceComic } from './library/device-store.ts';
import { FileDetailsReader } from './library/file-details.ts';
import { FolderService } from './library/folder-service.ts';
import { launcherServer, serverToOffer } from './library/launcher-downloads.ts';
import { LocalLibrary } from './library/local-library.ts';
import { MatchService, parseSavedComic } from './library/matching.ts';
import { findNextIssue } from './library/next-issue.ts';
import { SyncQueue } from './progress/sync-queue.ts';
import { canonicalPath, comicEnding } from './library/location.ts';
import { openPlaceFromServer, savePage } from './library/places.ts';
import { buildReport } from './diagnostics.ts';
import { buildMenu, enabledActions, isReaderAction, type MenuAction } from './menu.ts';
import { titleOfFile, whereIsFile } from './pages/comic-info.ts';
import { rememberingFinder } from './archive/rar-unpacker.ts';
import { LocalComics } from './pages/local-pages.ts';
import { handlePageSchemes, registerPageSchemes } from './pages/protocols.ts';
import { ServerPages } from './pages/server-pages.ts';
import { ProgressReporter } from './progress/progress-reporter.ts';
import { testConnection } from './server/connection.ts';
import { createLocalServerFinder } from './server/local-server.ts';
import { menuShortcuts } from './shortcuts.ts';
import { fetchIssue } from './server/issues.ts';
import { fetchLibrary, parseFieldScope, parseScope } from './server/library.ts';
import { fetchHomeStrips } from './server/home.ts';
import { fetchIssueDetail, fetchSeries } from './server/detail.ts';
import { fetchFolder, fetchFolderSearch, parseFolderPath, parseFolderQuery } from './server/folder.ts';
import * as actions from './server/actions.ts';
import { createTabCache, NavigationService } from './server/navigation.ts';
import { applySettingsPatch, createSettingsStore, nativeThemeSource } from './settings.ts';

const TITLE = 'digib00age Reader';
// The Microsoft Store's copy: the Store does its updates, so it offers no download of its own.
const fromStore = process.windowsStore === true;
// Folders are listed again when the window gains focus, unless they were listed this recently.
const FOCUS_SCAN_EVERY_MS = 15_000;
// Coming back to the window asks the server about every comic again no more often than this (so a place read elsewhere shows
// up); new ones are asked about at once.
const MATCH_ALL_EVERY_MS = 60_000;
const webPreferences = {
  preload: join(import.meta.dirname, '../preload/index.cjs'),
  contextIsolation: true,
  sandbox: true,
  nodeIntegration: false,
};

function lockDown(window: BrowserWindow): void {
  window.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
  window.webContents.on('will-navigate', (event) => event.preventDefault());
}

function run(): void {
  // The window reads pages through these two schemes only; they have to be named before the app is ready.
  registerPageSchemes(protocol);
  // Only the app's own page may send a message to this process, and no page is given a permission.
  const pageRules = { pageFolderUrl: pathToFileURL(join(import.meta.dirname, '../renderer')).href + '/' };
  guardIpc(ipcMain, (event) => senderIsOwnPage(event, pageRules));
  app.on('web-contents-created', (_event, contents) => {
    contents.on('will-attach-webview', (event) => event.preventDefault());
    // What the window itself complains of ends up in the same log.
    contents.on('console-message', (event) => {
      if (event.level === 'error' || event.level === 'warning') log.warn('window', `${event.message} (${basename(event.sourceId)}:${event.lineNumber})`);
    });
    contents.on('unresponsive', () => log.warn('window', "A window stopped responding"));
    contents.on('did-fail-load', (_event, code, description) => log.error('window', `A window's page didn't load (${description}, ${code})`));
  });
  const settings = createSettingsStore(join(app.getPath('userData'), 'settings.json'));
  // The server to talk to: none while the app has gone offline (v2.18 Item 5). The saved address stays, so places and matches
  // kept for it aren't dropped, and what waits is sent on Go online.
  const connected = (): string | null => {
    const saved = settings.get();
    return saved.offline ? null : saved.server;
  };
  const goneOffline = (): boolean => settings.get().offline && settings.get().server !== null;
  const noServerMessage = (): string => (goneOffline() ? 'You have gone offline. Go online in the settings first.' : 'Choose a server in the settings first.');
  // The error log (v2.14 Item 9): always on, 1 MB and one older copy, in Electron's own per-user logs folder. The server's address
  // is kept out of it, and out of the diagnostic report.
  const logFile = join(app.getPath('logs'), 'desktop-reader.log');
  startLog(logFile, { home: app.getPath('home'), hidden: () => [settings.get().server] });
  log.info('app', `Starting ${TITLE} ${app.getVersion()} (${fromStore ? 'from the Microsoft Store' : app.isPackaged ? 'installed' : 'run from the code folder'}), ${process.platform} ${process.arch}, Electron ${process.versions.electron}`);
  // Watched, not handled: Electron shows what it always showed.
  process.on('uncaughtExceptionMonitor', (error) => log.error('app', 'An error nothing caught', error));
  process.on('unhandledRejection', (reason) => log.error('app', 'A promise failed and nothing was waiting for it', reason));
  app.on('render-process-gone', (_event, _contents, details) => log.error('window', `A window's process ended unexpectedly (${details.reason}, code ${details.exitCode})`));
  app.on('child-process-gone', (_event, details) => log.error('app', `A helper process ended unexpectedly: ${details.type} (${details.reason}, code ${details.exitCode})`));
  // The server is read from the saved settings at every request, so a change of address applies at once.
  const serverPages = new ServerPages({ getServer: connected });
  // The program that unpacks a .cbr is looked for once and shared by reading and by covers.
  const bsdtar = rememberingFinder();
  const localComics = new LocalComics({ bsdtar });
  // Pages a solid .cbr had unpacked when the app last stopped are no use to anyone.
  void LocalComics.deleteLeftovers();
  // The side menu's Libraries tabs, kept between runs so their names still show when the server can't be reached.
  const navigation = new NavigationService({
    getServer: connected,
    cache: createTabCache(join(app.getPath('userData'), 'libraries-cache.json')),
  });
  // The places read in comics on this PC that the server has, waiting to be sent. Defined with the library, below.
  let matching: MatchService | null = null;
  const syncQueue = new SyncQueue({
    getServer: () => settings.get().server,
    isOffline: goneOffline,
    file: join(app.getPath('userData'), 'sync-queue.json'),
    confirm: async (place) => (matching ? matching.confirm(place) : 'unknown'),
    onServerKept: (place, kept) => matching?.adoptServerPlace(place, kept),
    onNotFound: (place) => matching?.breakLink(place),
  });
  // Sends the place in [comic] to the server if the file is linked to one of its issues. A page turn waits a moment for the next;
  // the last page and a mark as read or unread go at once.
  const queuePlace = (comic: DeviceComic, issue?: number, atOnce = false): void => {
    const server = settings.get().server;
    if (!store || !server || !comic.lastReadAt || store.matchServer() !== server) return;
    const linked = issue ?? store.matchAnswer(comic.fingerprint);
    if (typeof linked !== 'number') return;
    matching?.placeTurned(comic.fingerprint);
    syncQueue.queue({ server, issue: linked, fingerprint: comic.fingerprint, page: comic.currentPage, status: comic.status, updatedAt: comic.lastReadAt }, atOnce);
  };
  let window: BrowserWindow;
  let aboutWindow: BrowserWindow | null = null;
  let shortcutsWindow: BrowserWindow | null = null;
  const recentFiles = (): string[] => {
    try {
      return store?.opened().map((file) => file.location) ?? [];
    } catch {
      return [];
    }
  };
  const progress = new ProgressReporter({
    getServer: () => settings.get().server,
    isOffline: goneOffline,
    file: join(app.getPath('userData'), 'progress-queue.json'),
  });
  // The comic being read, if any: a local one by its token (and its saved place, if the library can keep one), a server one by its issue.
  let current:
    | { kind: 'local'; token: string; place: DeviceComic | null; path: string; offer: string | null }
    | { kind: 'server'; issue: number; pageCount: number }
    | null = null;
  // Where the Reader Launcher puts what it hands over.
  const launcherRoot = downloadsFolder({ platform: process.platform, temp: app.getPath('temp'), home: app.getPath('home'), env: process.env });

  // The device library: this PC's comics and where the reader was in each. If its database can't be opened the app still
  // reads comics, only without a place saved for them.
  let store: DeviceStore | null = null;
  try {
    store = new DeviceStore(join(app.getPath('userData'), 'device-library.db'));
  } catch (error) {
    log.error('library', "The device library couldn't be opened; no places are kept for comics on this PC", error);
    store = null;
  }
  // A cover's picture is decoded in a hidden, sandboxed window, never here (security review, 21 December 2026, finding 3).
  const coverWindow = new CoverWindow({ preload: join(import.meta.dirname, '../preload/cover.cjs'), lockDown });
  const covers = new CoverStore(join(app.getPath('userData'), 'covers'), (page) => coverWindow.shrink(page, COVER_WIDTH));
  let folderService: FolderService | null = null;
  let library: LocalLibrary | null = null;
  if (store) {
    const opened = store;
    folderService = new FolderService(opened, { onChange: () => library?.foldersChanged(!folderService?.busy) });
    library = new LocalLibrary(opened, folderService, new FileDetailsReader(opened, { makeCover: (fingerprint, page) => covers.make(fingerprint, page), bsdtar }), {
      onChange: (change) => {
        if (window && !window.isDestroyed()) window.webContents.send('localChanged', change);
      },
      // Comics just read have fingerprints the server hasn't been asked about.
      afterPass: () => void matching?.checkNew(),
      unreachable: () => matching?.unreachable ?? false,
    });
    // Which of this PC's comics the server has: asked at start-up, when the window is come back to, when the server changes, and
    // for what each details pass finds.
    matching = new MatchService({
      store: opened,
      getServer: () => settings.get().server,
      isOffline: goneOffline,
      listed: () => library?.matchable() ?? [],
      onChanged: () => library?.matchesChanged(),
      hasWaiting: (fingerprint) => syncQueue.hasWaiting(fingerprint),
      queuePlace: (comic, issue) => queuePlace(comic, issue, true),
      dropWaiting: (server, issue) => syncQueue.drop(server, issue),
    });
  }
  // The window says when it is listening; a comic named on the command line waits until then.
  let rendererReady = false;
  let pendingOpen: string | null = comicInArgv(process.argv, process.cwd());

  function createWindow(): void {
    window = new BrowserWindow({
      title: TITLE,
      width: 1280,
      height: 800,
      minWidth: 640,
      minHeight: 480,
      show: false,
      webPreferences,
    });
    lockDown(window);
    window.once('ready-to-show', () => window.show());
    // The hidden window that shrinks covers must not keep the app running once this one has gone.
    window.on('closed', () => coverWindow.close());
    // Full screen is changed from the menu, a key or a button; the reader follows whichever.
    window.on('enter-full-screen', () => window.webContents.send('fullScreen', true));
    window.on('leave-full-screen', () => window.webContents.send('fullScreen', false));
    window.loadFile(join(import.meta.dirname, '../renderer/index.html'));
  }

  // Counts the comics opened and closed, so one overtaken while the server was being asked for its place is let go.
  let moves = 0;

  // Lets go of the comic being read. A server comic's place is sent first, so Back never loses a page.
  async function closeComic(): Promise<void> {
    moves++;
    const was = current;
    current = null;
    if (was?.kind === 'local') {
      localComics.close(was.token);
      await syncQueue.flush(2000);
    }
    if (was?.kind === 'server') {
      serverPages.forget(was.issue);
      await progress.flush(2000);
      // The comic may also be on this PC, where its place is now out of date.
      void matching?.checkAll();
    }
    applyMenu();
  }

  // Whether a comic on this PC could have a next issue: a server is set and hasn't said the file isn't one of its comics.
  function mayHaveNext(place: DeviceComic | null): boolean {
    if (!store || !place || !connected()) return false;
    return store.matchAnswer(place.fingerprint) !== null;
  }

  // Opens the comic at [path] and hands it to the reader, or says plainly why it can't be. The comic is listed with the
  // others opened on their own, and opens at the page it was left on, here or (if the server has it) anywhere else.
  async function openComic(path: string): Promise<void> {
    try {
      if (library && comicEnding(path) && (await stat(path).then((info) => info.isFile(), () => false))) {
        await library.listOpened([path]);
        applyMenu();
      }
      const opened = await localComics.open(path);
      // The comic on screen stays as it is until the server has been asked for this one's place.
      const mine = ++moves;
      let place: DeviceComic | null = null;
      let startPage = 0;
      let notice: string | null = null;
      try {
        if (!store) throw new Error('No library.');
        const identity = { fingerprint: opened.fingerprint, name: opened.fileName, location: await canonicalPath(path), pageCount: opened.pageCount };
        const server = matching && connected() ? matching : null;
        const kept = await openPlaceFromServer(store, identity, new Date(), server && { send: (ms) => syncQueue.flush(ms), ask: (comic) => server.refresh(comic) });
        place = kept.comic;
        startPage = kept.startPage;
      } catch (error) {
        // Read from the first page, and nothing is saved.
        log.warn('open', "Couldn't load the saved place for a comic", error);
        notice = "Couldn't load your saved place for this file.";
      }
      // A comic the Launcher downloaded from a server the reader isn't connected to: offer to (BUG-086).
      // The saved server, offline or not: going offline isn't a reason to offer another.
      const saved = settings.get().server;
      const answer = store && place && saved && store.matchServer() === saved ? store.matchAnswer(place.fingerprint) : undefined;
      const offer = serverToOffer(await launcherServer(path, launcherRoot), saved, answer);
      if (moves !== mine) return localComics.close(opened.token);
      await closeComic();
      current = { kind: 'local', token: opened.token, place, path, offer };
      const comic: OpenComic = {
        kind: 'local',
        key: opened.token,
        title: titleOfFile(path),
        where: whereIsFile(path),
        pageCount: opened.pageCount,
        startPage,
        nextIssue: null,
        askNext: mayHaveNext(place),
        notice,
        offerServer: offer,
        connectedServer: saved,
      };
      window.webContents.send('comicOpened', comic);
      applyMenu();
      library?.startPass();
    } catch (error) {
      log.warn('open', `Can't open ${basename(path)}`, error);
      await dialog.showMessageBox(window, {
        type: 'error',
        title: TITLE,
        message: `Can't open ${titleOfFile(path)}`,
        detail: error instanceof ShownError ? error.message : "That file couldn't be opened.",
        buttons: ['OK'],
      });
    }
  }

  // Opens issue [id] of the saved server's library, at the page the server has the reader up to.
  async function openIssue(id: number): Promise<void> {
    try {
      const server = connected();
      if (!server) throw new ShownError(noServerMessage());
      const [info, pageCount] = await Promise.all([fetchIssue(server, id), serverPages.pageCount(id)]);
      await closeComic();
      current = { kind: 'server', issue: id, pageCount };
      const comic: OpenComic = {
        kind: 'server',
        key: String(id),
        title: info.label,
        where: 'Streaming from your server',
        pageCount,
        startPage: Math.min(info.currentPage, Math.max(pageCount - 1, 0)),
        nextIssue: info.nextIssueId,
      };
      window.webContents.send('comicOpened', comic);
      applyMenu();
    } catch (error) {
      log.warn('open', `Can't open issue ${id} from the server`, error);
      await dialog.showMessageBox(window, {
        type: 'error',
        title: TITLE,
        message: "Can't open that comic",
        detail: error instanceof ShownError ? error.message : "The server couldn't be reached.",
        buttons: ['OK'],
      });
    }
  }

  async function chooseComic(): Promise<void> {
    const chosen = await dialog.showOpenDialog(window, {
      title: 'Open a comic',
      properties: ['openFile'],
      filters: [{ name: 'Comics', extensions: ['cbz', 'cbr'] }, { name: 'All files', extensions: ['*'] }],
    });
    if (!chosen.canceled && chosen.filePaths[0]) await openComic(chosen.filePaths[0]);
  }

  function showAbout(): void {
    if (aboutWindow && !aboutWindow.isDestroyed()) {
      aboutWindow.focus();
      return;
    }
    const about = new BrowserWindow({
      title: `About ${TITLE}`,
      parent: window,
      modal: true,
      width: 560,
      height: 680,
      minimizable: false,
      maximizable: false,
      show: false,
      webPreferences,
    });
    about.setMenu(null);
    lockDown(about);
    about.once('ready-to-show', () => about.show());
    about.on('closed', () => (aboutWindow = null));
    about.loadFile(join(import.meta.dirname, '../renderer/index.html'), { hash: 'about' });
    aboutWindow = about;
  }

  // The Keyboard shortcuts window (v2.14 Item 14): a modal like About, over whatever is open, the reader included.
  function showShortcuts(): void {
    if (shortcutsWindow && !shortcutsWindow.isDestroyed()) {
      shortcutsWindow.focus();
      return;
    }
    const list = new BrowserWindow({
      title: 'Keyboard shortcuts',
      parent: window,
      modal: true,
      width: 660,
      height: 720,
      minimizable: false,
      maximizable: false,
      show: false,
      webPreferences,
    });
    list.setMenu(null);
    lockDown(list);
    list.once('ready-to-show', () => list.show());
    list.on('closed', () => (shortcutsWindow = null));
    list.loadFile(join(import.meta.dirname, '../renderer/index.html'), { hash: 'shortcuts' });
    shortcutsWindow = list;
  }

  // Builds the diagnostic report, puts it on the clipboard and says so. Nothing is sent anywhere (v2.14 Item 9).
  async function copyReport(): Promise<void> {
    const snapshot = library?.snapshot() ?? null;
    const files = snapshot?.files ?? [];
    const folders = snapshot?.folders ?? [];
    const server = settings.get().server;
    // Offline, the server isn't asked even for this.
    const answer = server && !goneOffline() ? await pingDetails(server) : { reachable: false, version: null };
    const text = buildReport({
      name: TITLE,
      version: app.getVersion(),
      platform: process.platform,
      arch: process.arch,
      system: `${type()} ${release()}`,
      electron: process.versions.electron,
      chromium: process.versions.chrome,
      node: process.versions.node,
      installed: app.isPackaged,
      store: fromStore,
      settings: settings.get(),
      settingsDamaged: settings.damaged(),
      server: { set: server !== null, ...answer },
      library: {
        working: snapshot?.working ?? false,
        folders: folders.length,
        foldersUnreachable: folders.filter((f) => !f.reachable).length,
        files: files.length,
        openedOnTheirOwn: files.filter((f) => f.opened).length,
        matchedToServer: files.filter((f) => f.status === 'serverAndDevice').length,
        waitingToBeRead: snapshot?.pending ?? 0,
      },
      logLines: runningLog()?.recent() ?? [],
      now: new Date(),
      home: app.getPath('home'),
      hidden: server ? [server] : [],
    });
    clipboard.writeText(text);
    await dialog.showMessageBox(window, {
      type: 'info',
      title: TITLE,
      message: 'The diagnostic report is on the clipboard',
      detail:
        'Paste it into your message when you report a problem. It has the version, your system, a few settings, counts of the comics on this PC and the last lines of the log, and not the address of your server. Nothing was sent anywhere.',
      buttons: ['OK'],
    });
  }

  // The website's contact form in the system browser, with the app, version and platform in the address.
  async function reportProblem(): Promise<void> {
    try {
      await shell.openExternal(reportLink('desktop-reader', app.getVersion(), process.platform));
    } catch (error) {
      log.warn('app', `Couldn't open the report-a-problem page`, error);
    }
  }

  // Update notices (v2.14 Item 13). The app asks its own server, which answers from the release list it keeps, so this never
  // contacts GitHub. Pressed by hand (Help > Check for updates) it always says something; at startup it speaks once per
  // newer version and is otherwise silent. With no server it can only open the releases page.
  const noticeFile = createJsonFile<{ seen: string | null }>(join(app.getPath('userData'), 'update-notice.json'), (data) => ({
    seen: typeof data?.seen === 'string' ? data.seen : null,
  }));

  async function offerDownload(message: string, detail: string, url: string): Promise<void> {
    const { response } = await dialog.showMessageBox(window, {
      type: 'info',
      title: TITLE,
      message,
      detail,
      buttons: ['Open download page', 'Later'],
      defaultId: 0,
      cancelId: 1,
    });
    if (response === 0) {
      try {
        await shell.openExternal(safeReleaseUrl(url));
      } catch (error) {
        log.warn('app', "Couldn't open the download page", error);
      }
    }
  }

  async function checkForUpdates(byHand: boolean): Promise<void> {
    if (goneOffline()) {
      if (byHand) await dialog.showMessageBox(window, { type: 'info', title: TITLE, message: 'You have gone offline.', detail: 'Go online in the settings to ask your server.', buttons: ['OK'] });
      return;
    }
    const server = settings.get().server;
    if (!server) {
      if (byHand) {
        try {
          await shell.openExternal(RELEASES_PAGE);
        } catch (error) {
          log.warn('app', "Couldn't open the releases page", error);
        }
      }
      return;
    }
    const answer = await fetchUpdates(server);
    if (!answer) {
      if (byHand) await dialog.showMessageBox(window, { type: 'info', title: TITLE, message: "The server didn't answer.", detail: "Check that it is running, then try again.", buttons: ['OK'] });
      return;
    }
    const outcome: UpdateOutcome = judge(answer.desktop_reader, app.getVersion());
    if (outcome.kind === 'newer') {
      if (!byHand && noticeFile.read().seen === outcome.version) return;
      noticeFile.write({ seen: outcome.version });
      await offerDownload(`${TITLE} ${outcome.version} is available.`, `You have ${app.getVersion()}.`, outcome.url);
    } else if (byHand) {
      await dialog.showMessageBox(window, {
        type: 'info',
        title: TITLE,
        message: outcome.kind === 'current' ? 'You have the newest version.' : "Your server doesn't know of a newer version.",
        detail:
          outcome.kind === 'current'
            ? `You have ${app.getVersion()}.`
            : `You have ${app.getVersion()}. The server only knows once it has checked for updates: the person who runs it can do that in Admin > Updates.`,
        buttons: ['OK'],
      });
    }
  }

  async function showLogFolder(): Promise<void> {
    const folder = dirname(logFile);
    mkdirSync(folder, { recursive: true });
    const problem = await shell.openPath(folder);
    if (problem) log.warn('app', `Couldn't open the log folder: ${problem}`);
  }

  function perform(action: MenuAction): void {
    if (action === 'exit') app.quit();
    else if (action === 'about') showAbout();
    else if (action === 'shortcuts') showShortcuts();
    else if (action === 'reportProblem') void reportProblem();
    else if (action === 'checkUpdates') void checkForUpdates(true);
    else if (action === 'copyReport') void copyReport();
    else if (action === 'showLogs') void showLogFolder();
    else if (action === 'fullScreen') window.setFullScreen(!window.isFullScreen());
    else if (action === 'openFile') void chooseComic();
    else if (action === 'clearRecent') {
      library?.clearOpened();
      applyMenu();
    } else if (action === 'welcome') void closeComic().then(() => window.webContents.send('showWelcome'));
    else if (action === 'userGuide') void closeComic().then(() => window.webContents.send('showGuide'));
    else if (action === 'localFiles') void closeComic().then(() => window.webContents.send('showLocalFiles'));
    else if (action === 'manageFolders') void closeComic().then(() => window.webContents.send('showManageFolders'));
    else if (action === 'settings') window.webContents.send('showSettings');
    else if (isReaderAction(action)) window.webContents.send('menuAction', action);
  }

  function applyMenu(): void {
    Menu.setApplicationMenu(
      Menu.buildFromTemplate(
        buildMenu({
          platform: process.platform,
          store: fromStore,
          recent: recentFiles(),
          enabled: enabledActions(current !== null),
          run: perform,
          openRecent: (file) => void openComic(file),
        }),
      ),
    );
  }

  ipcMain.handle('getSettings', () => ({ settings: settings.get(), damaged: settings.damaged() }));
  function changeSettings(patch: unknown) {
    const serverBefore = connected();
    const result = applySettingsPatch(settings, patch);
    if (result.ok) {
      nativeTheme.themeSource = nativeThemeSource(result.settings.theme);
      applyMenu(); // Welcome in the Help menu depends on whether a server is set
      // A different server has other answers; with none set the old ones are dropped.
      const serverNow = connected();
      if (serverNow !== serverBefore) void matching?.checkAll();
      // Back online, what waited is sent.
      if (serverNow !== null && serverBefore === null) {
        void syncQueue.flush(10_000);
        void progress.flush(10_000);
      }
      for (const open of BrowserWindow.getAllWindows()) open.webContents.send('settings', result.settings);
    }
    return result;
  }
  ipcMain.handle('updateSettings', (_event, patch: unknown) => changeSettings(patch));
  // The window only says yes: the address is the one this process read and offered.
  ipcMain.handle('connectOffered', async () => {
    const was = current;
    if (was?.kind !== 'local' || !was.offer) return;
    if (changeSettings({ server: was.offer }).ok) await openComic(was.path);
  });
  ipcMain.handle('getNavigation', () => navigation.get());
  ipcMain.handle('getLibrary', async (_event, scope: unknown) => {
    const wanted = parseScope(scope);
    const server = connected();
    // Errors cross to the window as plain messages, so what is shown is exactly what was meant to be.
    if (!wanted) throw new Error("That isn't part of the library.");
    if (!server) throw new Error(noServerMessage());
    try {
      return await fetchLibrary(server, wanted);
    } catch (error) {
      log.warn('server', "Couldn't get the library list", error);
      throw new Error(error instanceof ShownError ? error.message : `The server at ${server} couldn't be reached.`);
    }
  });
  ipcMain.handle('getHomeStrips', async () => {
    const server = connected();
    if (!server) throw new Error(noServerMessage());
    try {
      return await fetchHomeStrips(server);
    } catch (error) {
      log.warn('server', "Couldn't get the home strips", error);
      throw new Error(error instanceof ShownError ? error.message : `The server at ${server} couldn't be reached.`);
    }
  });
  // What the Series and Issue screens ask for and change. Errors cross as plain messages, as above.
  const idOf = (value: unknown): number => {
    if (typeof value !== 'number' || !Number.isSafeInteger(value) || value <= 0) throw new Error("That isn't a comic in the library.");
    return value;
  };
  async function onServer<T>(work: (server: string) => Promise<T>): Promise<T> {
    const server = connected();
    if (!server) throw new Error(noServerMessage());
    try {
      return await work(server);
    } catch (error) {
      log.warn('server', 'A request to the server failed', error);
      throw new Error(error instanceof ShownError ? error.message : `The server at ${server} couldn't be reached.`);
    }
  }
  ipcMain.handle('getSeries', (_event, anchor: unknown, scope?: unknown) => {
    const id = idOf(anchor);
    let field: FieldScope | undefined;
    if (scope !== undefined) {
      const raw = typeof scope === 'object' && scope !== null ? (scope as Record<string, unknown>) : {};
      const parsed = parseFieldScope(raw.field, raw.value);
      // A folder scope is for the list, not a series (the series route has no such filter).
      if (!parsed || parsed.field === 'folder') throw new Error("That isn't part of the library.");
      field = parsed;
    }
    return onServer((server) => fetchSeries(server, id, field));
  });
  ipcMain.handle('getFolder', (_event, tab: unknown, path: unknown) => {
    const id = idOf(tab);
    const folder = parseFolderPath(path);
    if (folder === null) throw new Error("That isn't a folder in the library.");
    return onServer((server) => fetchFolder(server, id, folder));
  });
  ipcMain.handle('getFolderSearch', (_event, tab: unknown, query: unknown) => {
    const id = idOf(tab);
    const wanted = parseFolderQuery(query);
    if (wanted === null) throw new Error("That isn't something to search for.");
    return onServer((server) => fetchFolderSearch(server, id, wanted));
  });
  ipcMain.handle('getIssueDetail', (_event, issue: unknown) => {
    const id = idOf(issue);
    return onServer((server) => fetchIssueDetail(server, id));
  });
  ipcMain.handle('markRead', (_event, ids: unknown, read: unknown) => {
    if (!Array.isArray(ids) || ids.length === 0 || ids.length > actions.MAX_IDS || typeof read !== 'boolean') throw new Error("That isn't a list of comics.");
    const wanted = ids.map(idOf);
    return onServer((server) => actions.markRead(server, wanted, read));
  });
  ipcMain.handle('setFavourite', (_event, issue: unknown, favourite: unknown) => {
    const id = idOf(issue);
    if (typeof favourite !== 'boolean') throw new Error("That isn't a choice.");
    return onServer((server) => actions.setFavourite(server, id, favourite));
  });
  ipcMain.handle('setQueued', (_event, issue: unknown, queued: unknown) => {
    const id = idOf(issue);
    if (typeof queued !== 'boolean') throw new Error("That isn't a choice.");
    return onServer((server) => actions.setQueued(server, id, queued));
  });
  ipcMain.handle('setRating', (_event, issue: unknown, rating: unknown) => {
    const id = idOf(issue);
    if (typeof rating !== 'number' || !Number.isInteger(rating) || rating < 0 || rating > 5) throw new Error("That isn't a rating.");
    return onServer((server) => actions.setRating(server, id, rating));
  });
  ipcMain.handle('testConnection', (_event, address: unknown) => testConnection(address));
  const findLocalServer = createLocalServerFinder(() => settings.get().server);
  ipcMain.handle('findLocalServer', () => findLocalServer());
  ipcMain.handle('openFile', () => chooseComic());
  ipcMain.handle('closeComic', () => closeComic());
  ipcMain.handle('openIssue', async (_event, id: unknown) => {
    if (typeof id === 'number' && Number.isSafeInteger(id) && id > 0) await openIssue(id);
  });
  ipcMain.handle('pageChanged', (_event, page: unknown) => {
    if (!current || typeof page !== 'number' || !Number.isSafeInteger(page)) return;
    if (current.kind === 'local') {
      // The place is kept on this PC; a database that won't take it must not interrupt reading.
      const { place } = current;
      if (store && place && page >= 0 && page < place.pageCount) {
        try {
          current.place = savePage(store, place, page, new Date());
          queuePlace(current.place, undefined, current.place.status === 'read');
        } catch (error) {
          // Reading goes on; the next page turn tries again.
          log.warn('library', "Couldn't save the place in a comic on this PC", error);
        }
      }
      return;
    }
    if (page >= 0 && page < current.pageCount) progress.report(current.issue, page, current.pageCount);
  });
  ipcMain.handle('getIssueLabel', async (_event, id: unknown) => {
    const server = connected();
    if (!server || typeof id !== 'number' || !Number.isSafeInteger(id) || id <= 0) return null;
    return fetchIssue(server, id).then((info) => info.label, () => null);
  });
  // The issue after the comic being read from this PC: the server's if it answers in time, else the next copy here.
  ipcMain.handle('findNextIssue', async () => {
    const was = current;
    const server = connected();
    if (!store || !server || was?.kind !== 'local' || !was.place) return null;
    const { fingerprint, location } = was.place;
    const linked = store.matchServer() === server ? store.matchAnswer(fingerprint) : undefined;
    const saved = typeof linked === 'number' ? store.serverIssue(linked) : null;
    const details = saved ? parseSavedComic(saved) : null;
    const offer = await findNextIssue({
      server,
      reading: typeof linked === 'number' ? { issueId: linked, location, series: details?.series ?? null, number: details?.number ?? null } : null,
      copies: () => library?.copiesOnPc() ?? [],
      fetchIssue,
    });
    // The reader moved on to another comic while the server was asked.
    return current === was ? offer : null;
  });
  ipcMain.handle('setFullScreen', (_event, on: unknown) => window.setFullScreen(on === true));
  ipcMain.handle('isFullScreen', () => window.isFullScreen());
  // --- the device library: this PC's comics ---
  const noLibrary: LocalSnapshot = { files: [], folders: [], scanning: false, pending: 0, working: false };
  const knownLocation = (value: unknown): string | null => (typeof value === 'string' && library?.knows(value) ? value : null);
  const isFile = (path: string) => stat(path).then((info) => info.isFile(), () => false);
  ipcMain.handle('rendererReady', () => {
    rendererReady = true;
    const wanted = pendingOpen;
    pendingOpen = null;
    if (wanted) void openComic(wanted);
  });
  ipcMain.handle('getLocalFiles', (): LocalSnapshot => (library ? library.snapshot() : noLibrary));
  ipcMain.handle('getLocalFolders', (): LocalFolder[] => library?.folders() ?? []);
  ipcMain.handle('addFolder', async (): Promise<AddFolderResult> => {
    if (!folderService) throw new Error("The library can't be kept on this PC right now.");
    const chosen = await dialog.showOpenDialog(window, { title: 'Add a folder of comics', properties: ['openDirectory'] });
    if (chosen.canceled || !chosen.filePaths[0]) return { result: 'cancelled' };
    return { result: await folderService.add(chosen.filePaths[0]) };
  });
  ipcMain.handle('removeFolder', (_event, tree: unknown) => {
    if (typeof tree === 'string' && store?.folders().some((folder) => folder.tree === tree)) folderService?.remove(tree);
  });
  ipcMain.handle('scanNow', () => folderService?.scan());
  ipcMain.handle('addFiles', async (): Promise<AddFilesResult> => {
    const none = { added: 0, already: 0, refused: 0 };
    if (!library) return none;
    const chosen = await dialog.showOpenDialog(window, {
      title: 'Add comics',
      properties: ['openFile', 'multiSelections'],
      filters: [{ name: 'Comics', extensions: ['cbz', 'cbr'] }, { name: 'All files', extensions: ['*'] }],
    });
    if (chosen.canceled) return none;
    const result = await library.listOpened(chosen.filePaths);
    applyMenu();
    return { added: result.added, already: result.already, refused: result.refused };
  });
  ipcMain.handle('readLocalFile', async (_event, location: unknown) => {
    const known = knownLocation(location);
    if (known) await openComic(known);
  });
  ipcMain.handle('markLocalRead', (_event, location: unknown, read: unknown) => {
    const known = knownLocation(location);
    const card = known && typeof read === 'boolean' ? library?.mark(known, read) ?? null : null;
    const marked = card?.fingerprint ? store?.findComic(card.fingerprint) : null;
    if (marked) queuePlace(marked, undefined, true);
    return card;
  });
  ipcMain.handle('showInFolder', (_event, location: unknown) => {
    const known = knownLocation(location);
    if (known) shell.showItemInFolder(known);
  });
  ipcMain.handle('removeOpened', (_event, location: unknown) => {
    const known = knownLocation(location);
    if (known) library?.removeOpened(known);
    applyMenu();
  });
  // A drop gives paths; each is checked here, since the window could say anything.
  ipcMain.handle('openDropped', async (_event, paths: unknown): Promise<DropResult> => {
    if (!Array.isArray(paths) || paths.length === 0 || paths.length > 200) return { taken: 0, refused: 0 };
    const wanted = paths.filter((p): p is string => typeof p === 'string' && p !== '');
    const comics: string[] = [];
    for (const path of wanted) if (comicEnding(path) && (await isFile(path))) comics.push(path);
    if (comics.length === 0) return { taken: 0, refused: paths.length };
    if (library) await library.listOpened([...comics].reverse());
    applyMenu();
    await openComic(comics[0]);
    return { taken: comics.length, refused: paths.length - comics.length };
  });
  ipcMain.handle(
    'getAppInfo',
    (): AppInfo => ({
      name: TITLE,
      version: app.getVersion(),
      platform: process.platform,
      store: fromStore,
      electron: process.versions.electron,
      chromium: process.versions.chrome,
      node: process.versions.node,
    }),
  );
  ipcMain.handle('getMenuShortcuts', () => menuShortcuts(process.platform));
  // Electron and Chromium ship their own notices beside the program (Windows and the .deb alike).
  ipcMain.handle('openRuntimeLicences', async () => {
    const file = join(dirname(process.execPath), 'LICENSES.chromium.html');
    return existsSync(file) && (await shell.openPath(file)) === '';
  });

  // A second copy hands over to the first: bring its window forward.
  app.on('second-instance', (_event, argv, workingDirectory) => {
    if (!window || window.isDestroyed()) return;
    if (window.isMinimized()) window.restore();
    window.show();
    window.focus();
    // `digib00age-reader a.cbz` (or a double-click on a comic once the app is its opener) opens it in the copy that is running.
    const comic = comicInArgv(argv, workingDirectory);
    if (comic) void openComic(comic);
  });
  app.on('window-all-closed', () => app.quit());
  app.on('will-quit', () => {
    runningLog()?.flush();
    localComics.closeAll();
    store?.close();
  });
  // Whatever the server hasn't heard yet is sent, or saved for next time, before the app goes.
  let quitting = false;
  app.on('before-quit', (event) => {
    if (quitting) return;
    event.preventDefault();
    quitting = true;
    void Promise.all([progress.stop(2000), syncQueue.stop(2000)]).finally(() => app.quit());
    matching?.stop();
  });

  void app.whenReady().then(() => {
    denyAllPermissions(session.defaultSession);
    switchOffSpellChecker(session.defaultSession);
    // Electron's own fetch trusts the certificates the system does.
    useFetch((input, init) => net.fetch(input as string, { ...init, cache: 'no-store' }));
    // The window, its menu and the native dialogs all take the saved theme from the start.
    nativeTheme.themeSource = nativeThemeSource(settings.get().theme);
    if (settings.damaged()) log.warn('app', "The settings file couldn't be read and was set aside; the defaults are used");
    handlePageSchemes(protocol, serverPages, localComics, covers);
    // The page comes from a file, and to its policy 'self' means any file: address, a network share's included (loading one on
    // Windows sends the person's network sign-in to whoever runs it). Only the app's own files are given out (security review,
    // 21 December 2026, finding 8).
    protocol.handle('file', (request) =>
      isOwnPage(request.url, pageRules) ? net.fetch(request, { bypassCustomProtocolHandlers: true }) : new Response(null, { status: 404 }),
    );
    progress.start();
    syncQueue.start();
    createWindow();
    applyMenu();
    // Coming back to the window finds what changed in the watched folders while it was away.
    window.on('focus', () => {
      void folderService?.scanIfStale(FOCUS_SCAN_EVERY_MS);
      void matching?.checkAllIfStale(MATCH_ALL_EVERY_MS);
    });
    // Covers of comics no longer listed go first, before any file is read and a cover is being written.
    const keep = new Set([...(store?.allDetails().values() ?? [])].flatMap((details) => (details.fingerprint ? [details.fingerprint] : [])));
    void (store ? covers.sweep(keep) : Promise.resolve(0)).then((removed) => {
      if (removed) log.info('library', `${removed} cover(s) of comics no longer listed were deleted`);
      void folderService?.scan();
      library?.startPass();
    });
    void matching?.checkAll();
    // A little after start, once the window has settled: say so if a newer version is out, once per version.
    if (!fromStore) setTimeout(() => void checkForUpdates(false), 8000);
  });
}

// One copy only: a second one hands over to the first and stops.
if (app.requestSingleInstanceLock()) run();
else app.quit();
