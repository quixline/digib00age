// The Electron part: the windows, the menu and the wiring. Behaviour lives in modules beside this one.
import { app, BrowserWindow, dialog, ipcMain, Menu, nativeTheme, net, protocol, shell } from 'electron';
import { existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { ShownError, useFetch } from '../../../electron_shared/server-request.ts';
import type { AppInfo, FieldScope, OpenComic, ReadingMode } from '../shared/types.ts';
import { buildMenu, enabledActions, isReaderAction, type MenuAction } from './menu.ts';
import { titleOfFile, whereIsFile } from './pages/comic-info.ts';
import { LocalComics } from './pages/local-pages.ts';
import { handlePageSchemes, registerPageSchemes } from './pages/protocols.ts';
import { ServerPages } from './pages/server-pages.ts';
import { ProgressReporter } from './progress/progress-reporter.ts';
import { testConnection } from './server/connection.ts';
import { createLocalServerFinder } from './server/local-server.ts';
import { fetchIssue } from './server/issues.ts';
import { fetchLibrary, parseFieldScope, parseScope } from './server/library.ts';
import { fetchHomeStrips } from './server/home.ts';
import { fetchIssueDetail, fetchSeries } from './server/detail.ts';
import { fetchFolder, fetchFolderSearch, parseFolderPath, parseFolderQuery } from './server/folder.ts';
import * as actions from './server/actions.ts';
import { createTabCache, NavigationService } from './server/navigation.ts';
import { applySettingsPatch, createSettingsStore, nativeThemeSource } from './settings.ts';

const TITLE = 'digib00age Reader';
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
  const settings = createSettingsStore(join(app.getPath('userData'), 'settings.json'));
  // The server is read from the saved settings at every request, so a change of address applies at once.
  const serverPages = new ServerPages({ getServer: () => settings.get().server });
  const localComics = new LocalComics();
  // The side menu's Libraries tabs, kept between runs so their names still show when the server can't be reached.
  const navigation = new NavigationService({
    getServer: () => settings.get().server,
    cache: createTabCache(join(app.getPath('userData'), 'libraries-cache.json')),
  });
  let window: BrowserWindow;
  let aboutWindow: BrowserWindow | null = null;
  let recent: string[] = [];
  const progress = new ProgressReporter({
    getServer: () => settings.get().server,
    file: join(app.getPath('userData'), 'progress-queue.json'),
  });
  // The comic being read, if any: a local one by its token, a server one by its issue.
  let current: { kind: 'local'; token: string } | { kind: 'server'; issue: number; pageCount: number } | null = null;
  let readerMode: ReadingMode = 'page';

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
    // Full screen is changed from the menu, a key or a button; the reader follows whichever.
    window.on('enter-full-screen', () => window.webContents.send('fullScreen', true));
    window.on('leave-full-screen', () => window.webContents.send('fullScreen', false));
    window.loadFile(join(import.meta.dirname, '../renderer/index.html'));
  }

  // Lets go of the comic being read. A server comic's place is sent first, so Back never loses a page.
  async function closeComic(): Promise<void> {
    const was = current;
    current = null;
    if (was?.kind === 'local') localComics.close(was.token);
    if (was?.kind === 'server') {
      serverPages.forget(was.issue);
      await progress.flush(2000);
    }
    applyMenu();
  }

  // Opens the comic at [path] and hands it to the reader, or says plainly why it can't be.
  async function openComic(path: string): Promise<void> {
    try {
      const opened = await localComics.open(path);
      await closeComic();
      current = { kind: 'local', token: opened.token };
      const comic: OpenComic = {
        kind: 'local',
        key: opened.token,
        title: titleOfFile(path),
        where: whereIsFile(path),
        pageCount: opened.pageCount,
        startPage: 0,
        nextIssue: null,
      };
      window.webContents.send('comicOpened', comic);
      applyMenu();
    } catch (error) {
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
      const server = settings.get().server;
      if (!server) throw new ShownError('Choose a server in the settings first.');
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

  function perform(action: MenuAction): void {
    if (action === 'exit') app.quit();
    else if (action === 'about') showAbout();
    else if (action === 'fullScreen') window.setFullScreen(!window.isFullScreen());
    else if (action === 'openFile') void chooseComic();
    else if (action === 'settings') window.webContents.send('showSettings');
    else if (isReaderAction(action)) window.webContents.send('menuAction', action);
  }

  function applyMenu(): void {
    Menu.setApplicationMenu(
      Menu.buildFromTemplate(
        buildMenu({
          platform: process.platform,
          recent,
          enabled: enabledActions(current !== null, readerMode),
          run: perform,
          openRecent: () => {},
        }),
      ),
    );
  }

  ipcMain.handle('getSettings', () => ({ settings: settings.get(), damaged: settings.damaged() }));
  ipcMain.handle('updateSettings', (_event, patch: unknown) => {
    const result = applySettingsPatch(settings, patch);
    if (result.ok) {
      nativeTheme.themeSource = nativeThemeSource(result.settings.theme);
      for (const open of BrowserWindow.getAllWindows()) open.webContents.send('settings', result.settings);
    }
    return result;
  });
  ipcMain.handle('getNavigation', () => navigation.get());
  ipcMain.handle('getLibrary', async (_event, scope: unknown) => {
    const wanted = parseScope(scope);
    const server = settings.get().server;
    // Errors cross to the window as plain messages, so what is shown is exactly what was meant to be.
    if (!wanted) throw new Error("That isn't part of the library.");
    if (!server) throw new Error('Choose a server in the settings first.');
    try {
      return await fetchLibrary(server, wanted);
    } catch (error) {
      throw new Error(error instanceof ShownError ? error.message : `The server at ${server} couldn't be reached.`);
    }
  });
  ipcMain.handle('getHomeStrips', async () => {
    const server = settings.get().server;
    if (!server) throw new Error('Choose a server in the settings first.');
    try {
      return await fetchHomeStrips(server);
    } catch (error) {
      throw new Error(error instanceof ShownError ? error.message : `The server at ${server} couldn't be reached.`);
    }
  });
  // What the Series and Issue screens ask for and change. Errors cross as plain messages, as above.
  const idOf = (value: unknown): number => {
    if (typeof value !== 'number' || !Number.isSafeInteger(value) || value <= 0) throw new Error("That isn't a comic in the library.");
    return value;
  };
  async function onServer<T>(work: (server: string) => Promise<T>): Promise<T> {
    const server = settings.get().server;
    if (!server) throw new Error('Choose a server in the settings first.');
    try {
      return await work(server);
    } catch (error) {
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
    if (current?.kind !== 'server' || typeof page !== 'number' || !Number.isSafeInteger(page)) return;
    if (page >= 0 && page < current.pageCount) progress.report(current.issue, page, current.pageCount);
  });
  ipcMain.handle('getIssueLabel', async (_event, id: unknown) => {
    const server = settings.get().server;
    if (!server || typeof id !== 'number' || !Number.isSafeInteger(id) || id <= 0) return null;
    return fetchIssue(server, id).then((info) => info.label, () => null);
  });
  ipcMain.handle('setReaderMode', (_event, mode: unknown) => {
    readerMode = mode === 'scroll' ? 'scroll' : 'page';
    applyMenu();
  });
  ipcMain.handle('setFullScreen', (_event, on: unknown) => window.setFullScreen(on === true));
  ipcMain.handle('isFullScreen', () => window.isFullScreen());
  ipcMain.handle(
    'getAppInfo',
    (): AppInfo => ({
      name: TITLE,
      version: app.getVersion(),
      platform: process.platform,
      electron: process.versions.electron,
      chromium: process.versions.chrome,
      node: process.versions.node,
    }),
  );
  // Electron and Chromium ship their own notices beside the program (Windows and the .deb alike).
  ipcMain.handle('openRuntimeLicences', async () => {
    const file = join(dirname(process.execPath), 'LICENSES.chromium.html');
    return existsSync(file) && (await shell.openPath(file)) === '';
  });

  // A second copy hands over to the first: bring its window forward.
  app.on('second-instance', () => {
    if (!window || window.isDestroyed()) return;
    if (window.isMinimized()) window.restore();
    window.show();
    window.focus();
  });
  app.on('window-all-closed', () => app.quit());
  app.on('will-quit', () => localComics.closeAll());
  // Whatever the server hasn't heard yet is sent, or saved for next time, before the app goes.
  let quitting = false;
  app.on('before-quit', (event) => {
    if (quitting) return;
    event.preventDefault();
    quitting = true;
    void progress.stop(2000).finally(() => app.quit());
  });

  void app.whenReady().then(() => {
    // Electron's own fetch trusts the certificates the system does.
    useFetch((input, init) => net.fetch(input as string, { ...init, cache: 'no-store' }));
    // The window, its menu and the native dialogs all take the saved theme from the start.
    nativeTheme.themeSource = nativeThemeSource(settings.get().theme);
    handlePageSchemes(protocol, serverPages, localComics);
    progress.start();
    createWindow();
    applyMenu();
  });
}

// One copy only: a second one hands over to the first and stops.
if (app.requestSingleInstanceLock()) run();
else app.quit();
