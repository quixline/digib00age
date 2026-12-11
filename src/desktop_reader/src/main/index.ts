// The Electron part: the windows, the menu and the wiring. Behaviour lives in modules beside this one.
import { app, BrowserWindow, dialog, ipcMain, Menu, nativeTheme, net, protocol, shell } from 'electron';
import { existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { ShownError, useFetch } from '../../../electron_shared/server-request.ts';
import type { AppInfo, OpenComic, ReaderAction } from '../shared/types.ts';
import { buildMenu, type MenuAction } from './menu.ts';
import { titleOfFile, whereIsFile } from './pages/comic-info.ts';
import { LocalComics } from './pages/local-pages.ts';
import { handlePageSchemes, registerPageSchemes } from './pages/protocols.ts';
import { ServerPages } from './pages/server-pages.ts';
import { applySettingsPatch, createSettingsStore, nativeThemeSource } from './settings.ts';

const TITLE = 'digib00age Reader';
// What works so far; the rest of the menu is shown greyed out until its screen exists.
const ALWAYS: readonly MenuAction[] = ['openFile', 'exit', 'fullScreen', 'about'];
// What only means something while a comic is open: the reader acts on these itself.
const READER_ACTIONS: readonly (MenuAction & ReaderAction)[] = [
  'fitPage',
  'fitWidth',
  'fitHeight',
  'fitActual',
  'zoomIn',
  'zoomOut',
  'actualSize',
];
const isReaderAction = (action: MenuAction): action is MenuAction & ReaderAction =>
  (READER_ACTIONS as readonly string[]).includes(action);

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
  let window: BrowserWindow;
  let aboutWindow: BrowserWindow | null = null;
  let recent: string[] = [];
  // The comic being read, if any: its token, for letting go of it.
  let openToken: string | null = null;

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

  function closeComic(): void {
    if (openToken) localComics.close(openToken);
    openToken = null;
    applyMenu();
  }

  // Opens the comic at [path] and hands it to the reader, or says plainly why it can't be.
  async function openComic(path: string): Promise<void> {
    try {
      const opened = await localComics.open(path);
      closeComic();
      openToken = opened.token;
      const comic: OpenComic = {
        kind: 'local',
        key: opened.token,
        title: titleOfFile(path),
        where: whereIsFile(path),
        pageCount: opened.pageCount,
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
    else if (isReaderAction(action)) window.webContents.send('menuAction', action);
  }

  function applyMenu(): void {
    Menu.setApplicationMenu(
      Menu.buildFromTemplate(
        buildMenu({
          platform: process.platform,
          recent,
          enabled: new Set<MenuAction>(openToken ? [...ALWAYS, ...READER_ACTIONS] : ALWAYS),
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
  ipcMain.handle('openFile', () => chooseComic());
  ipcMain.handle('closeComic', () => closeComic());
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

  void app.whenReady().then(() => {
    // Electron's own fetch trusts the certificates the system does.
    useFetch((input, init) => net.fetch(input as string, { ...init, cache: 'no-store' }));
    // The window, its menu and the native dialogs all take the saved theme from the start.
    nativeTheme.themeSource = nativeThemeSource(settings.get().theme);
    handlePageSchemes(protocol, serverPages, localComics);
    createWindow();
    applyMenu();
  });
}

// One copy only: a second one hands over to the first and stops.
if (app.requestSingleInstanceLock()) run();
else app.quit();
