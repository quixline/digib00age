// The Electron part: the window, the link scheme and the wiring. The behaviour
// itself is in the modules beside this one.
import { app, BrowserWindow, clipboard, dialog, ipcMain, Menu, nativeImage, nativeTheme, net, Notification, session, shell, Tray } from 'electron';
import { mkdirSync } from 'node:fs';
import { homedir, release, type } from 'node:os';
import { dirname, join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { log, runningLog, startLog } from '../../../electron_shared/error-log.ts';
import { denyAllPermissions, switchOffSpellChecker, guardIpc, senderIsOwnPage } from '../../../electron_shared/hardening.ts';
import { reportLink } from '../../../electron_shared/report-link.ts';
import { pingDetails, pingServer, useFetch } from '../../../electron_shared/server-request.ts';
import { findLinkInArgv } from '../shared/link.ts';
import type { Status, Theme } from '../shared/types.ts';
import { watchForAttention, type AttentionDeps } from './attention.ts';
import { cleanOldDownloads, downloadIssue, downloadsFolder, fetchIssue, removeDownload } from './download.ts';
import { buildReport } from './diagnostics.ts';
import { addServer, changeSettings, createLinkHandler } from './handler.ts';
import { defaultReader, openExternal, programExists } from './launch.ts';
import { createSettingsStore } from './settings.ts';
import { protocolRegistration, rendererTarget } from './startup.ts';
import { comesOutOfTray, keepInTray, trayMenu } from './tray.ts';

const TITLE = 'digib00age Reader Launcher';
// The window's title bar also says which version this is (v2.14 Item 7: one number for every app).
const windowTitle = () => `${TITLE} v${app.getVersion()}`;
// Long enough to read, and for the reader's own window to come up first.
const HIDE_AFTER_MS = 1500;

// The window's CSS and the native dialogs follow this.
const applyTheme = (theme: Theme) => {
  nativeTheme.themeSource = theme === 'auto' ? 'system' : theme;
};

// Held here: a tray icon nothing refers to is removed.
let tray: Tray | undefined;

function run(): void {
  // Only the app's own page may send a message to this process, and no page is given a permission.
  const pagesFolder = join(import.meta.dirname, '../renderer');
  const target = rendererTarget({ packaged: app.isPackaged, devUrl: process.env['ELECTRON_RENDERER_URL'], pagesFolder });
  const pageRules = {
    pageFolderUrl: pathToFileURL(pagesFolder).href + '/',
    ...(target.kind === 'url' && { devOrigin: new URL(target.url).origin }),
  };
  guardIpc(ipcMain, (event) => senderIsOwnPage(event, pageRules));
  app.on('web-contents-created', (_event, contents) => {
    contents.on('will-attach-webview', (event) => event.preventDefault());
    contents.on('console-message', (event) => {
      if (event.level === 'error' || event.level === 'warning') log.warn('window', `${event.message} (${event.sourceId.split(/[\\/]/).pop()}:${event.lineNumber})`);
    });
    contents.on('unresponsive', () => log.warn('window', 'The window stopped responding'));
    contents.on('did-fail-load', (_event, code, description) => log.error('window', `The window's page didn't load (${description}, ${code})`));
  });

  const settings = createSettingsStore(join(app.getPath('userData'), 'settings.json'), () =>
    defaultReader(process.platform, programExists),
  );
  // The error log (v2.14 Item 9): always on, 1 MB and one older copy, in Electron's own per-user logs folder. The addresses of the
  // allowed servers are kept out of it, and out of the diagnostic report.
  const logFile = join(app.getPath('logs'), 'reader-launcher.log');
  startLog(logFile, { home: homedir(), hidden: () => settings.get().trustedServers });
  log.info('app', `Starting ${TITLE} ${app.getVersion()} (${app.isPackaged ? 'installed' : 'run from the code folder'}), ${process.platform} ${process.arch}, Electron ${process.versions.electron}`);
  // Watched, not handled: Electron shows what it always showed.
  process.on('uncaughtExceptionMonitor', (error) => log.error('app', 'An error nothing caught', error));
  process.on('unhandledRejection', (reason) => log.error('app', 'A promise failed and nothing was waiting for it', reason));
  app.on('render-process-gone', (_event, _contents, details) => log.error('window', `The window's process ended unexpectedly (${details.reason}, code ${details.exitCode})`));
  app.on('child-process-gone', (_event, details) => log.error('app', `A helper process ended unexpectedly: ${details.type} (${details.reason}, code ${details.exitCode})`));
  const downloads = downloadsFolder({
    platform: process.platform,
    temp: app.getPath('temp'),
    home: homedir(),
    env: process.env,
  });

  let window: BrowserWindow;
  let status: Status = { kind: 'idle' };
  let hiding: NodeJS.Timeout | undefined;
  let inTray = false;
  let quitting = false;

  function report(next: Status): void {
    status = next;
    clearTimeout(hiding);
    if (window.isDestroyed()) return;
    window.webContents.send('status', next);
    if (next.kind === 'done') hiding = setTimeout(() => window.hide(), HIDE_AFTER_MS);
    else if (inTray && comesOutOfTray(next.kind)) bringForward();
  }

  function bringForward(): void {
    clearTimeout(hiding);
    if (window.isMinimized()) window.restore();
    window.show();
    window.focus();
  }

  const attention: AttentionDeps = {
    isInFront: () => !window.isDestroyed() && window.isVisible() && !window.isMinimized() && window.isFocused(),
    raise: bringForward,
    notify(title, body, onClick) {
      if (!Notification.isSupported()) return null;
      const notification = new Notification({ title, body });
      notification.on('click', onClick);
      notification.show();
      return notification;
    },
    later(run, ms) {
      const timer = setTimeout(run, ms);
      return () => clearTimeout(timer);
    },
  };

  const handle = createLinkHandler({
    settings,
    async confirmServer(origin) {
      bringForward();
      // GNOME may leave the window, and this question with it, behind other windows (BUG-080).
      const answered = watchForAttention(attention, TITLE, `Allow comics from ${origin}?`);
      try {
        const { response } = await dialog.showMessageBox(window, {
          type: 'question',
          title: TITLE,
          message: `Allow comics from ${origin}?`,
          detail: 'A web page asked to open a comic from this server. Only allow servers you run.',
          buttons: ['Don’t allow', 'Allow'],
          defaultId: 0,
          cancelId: 0,
          noLink: true,
        });
        return response === 1;
      } finally {
        answered();
      }
    },
    fetchIssue,
    download: (server, issueId, issue, onProgress) => downloadIssue(server, issueId, issue, downloads, onProgress),
    openExternal,
    programExists,
    discard: removeDownload,
    report,
    applyTheme,
  });

  function createWindow(): void {
    window = new BrowserWindow({
      title: windowTitle(),
      width: 600,
      height: 760,
      useContentSize: true,
      show: false,
      webPreferences: {
        preload: join(import.meta.dirname, '../preload/index.cjs'),
        contextIsolation: true,
        sandbox: true,
        nodeIntegration: false,
      },
    });
    // The page's own <title> would replace the one with the version in it.
    window.on('page-title-updated', (event) => event.preventDefault());
    window.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    window.webContents.on('will-navigate', (event) => event.preventDefault());
    window.once('ready-to-show', () => window.show());
    keepInTray(window, () => quitting);
    window.on('hide', () => (inTray = true));
    window.on('show', () => (inTray = false));
    if (target.kind === 'url') void window.loadURL(target.url);
    else void window.loadFile(target.file);
  }

  function createTray(): void {
    const icon = join(import.meta.dirname, '../../assets', process.platform === 'win32' ? 'icon.ico' : 'icon.png');
    const picture = nativeImage.createFromPath(icon);
    // The .ico holds its own small sizes; a Linux panel is given one it doesn't have to shrink.
    tray = new Tray(process.platform === 'win32' ? picture : picture.resize({ width: 24, height: 24 }));
    tray.setToolTip(TITLE);
    tray.setContextMenu(Menu.buildFromTemplate(trayMenu(bringForward, () => app.quit())));
    tray.on('click', bringForward);
  }

  // Builds the diagnostic report and puts it on the clipboard; nothing is sent anywhere.
  ipcMain.handle('copyReport', async () => {
    const current = settings.get();
    const answers = await Promise.all(current.trustedServers.map((server) => pingDetails(server)));
    const text = buildReport({
      name: TITLE,
      version: app.getVersion(),
      platform: process.platform,
      arch: process.arch,
      system: `${type()} ${release()}`,
      electron: process.versions.electron,
      installed: app.isPackaged,
      theme: current.theme,
      reader: {
        chosen: current.externalReader !== null,
        isDefault: current.defaultReader === true,
        exists: current.externalReader !== null && programExists(current.externalReader),
      },
      servers: answers,
      settingsDamaged: settings.damaged(),
      logLines: runningLog()?.recent() ?? [],
      now: new Date(),
      home: homedir(),
      hidden: current.trustedServers,
    });
    clipboard.writeText(text);
    return 'The report is copied. Paste it into your message. Nothing was sent anywhere.';
  });
  // The website's contact form in the system browser, with the app, version and platform in the address.
  ipcMain.handle('reportProblem', async () => {
    try {
      await shell.openExternal(reportLink('reader-launcher', app.getVersion(), process.platform));
      return 'The contact page is open in your browser.';
    } catch (error) {
      log.warn('app', `Couldn't open the report-a-problem page`, error);
      return "The contact page couldn't be opened.";
    }
  });
  ipcMain.handle('showLogs', async () => {
    const folder = dirname(logFile);
    mkdirSync(folder, { recursive: true });
    const problem = await shell.openPath(folder);
    if (problem) {
      log.warn('app', `Couldn't open the log folder: ${problem}`);
      return "The log folder couldn't be opened.";
    }
    return 'The log folder is open.';
  });
  ipcMain.handle('getState', () => ({ settings: settings.get(), status }));
  ipcMain.handle('chooseReader', async () => {
    const { filePaths } = await dialog.showOpenDialog(window, {
      title: 'Choose a reader program',
      properties: ['openFile'],
      filters: process.platform === 'win32' ? [{ name: 'Programs', extensions: ['exe'] }] : [],
    });
    if (!filePaths[0]) return settings.get();
    const saved = changeSettings(() => settings.setExternalReader(filePaths[0]), settings.get, report);
    // The offer to choose one has been taken up.
    if (saved.externalReader === filePaths[0] && status.kind === 'placeholder') report({ kind: 'idle' });
    return saved;
  });
  ipcMain.handle('clearReader', () => changeSettings(() => settings.setExternalReader(null), settings.get, report));
  ipcMain.handle('addServer', (_event, text: unknown) =>
    typeof text === 'string' ? addServer(text, settings) : { ok: false, message: "That isn't a server address." },
  );
  ipcMain.handle('removeServer', (_event, origin: string) =>
    changeSettings(() => settings.remove(origin), settings.get, report),
  );
  // Only an allowed server is ever contacted.
  ipcMain.handle('testServer', (_event, origin: string) =>
    settings.get().trustedServers.includes(origin) ? pingServer(origin) : false,
  );

  app.on('second-instance', (_event, argv) => {
    bringForward();
    const link = findLinkInArgv(argv);
    if (link) void handle(link);
  });
  app.on('before-quit', () => {
    quitting = true;
    runningLog()?.flush();
  });
  app.on('window-all-closed', () => app.quit());

  void app.whenReady().then(async () => {
    denyAllPermissions(session.defaultSession);
    switchOffSpellChecker(session.defaultSession);
    // The installed app registers the link as itself; a code folder run points it back at the folder (Windows) or leaves
    // it to the dev script (Linux).
    const registration = protocolRegistration(app.isPackaged, process.platform);
    if (registration === 'plain') app.setAsDefaultProtocolClient('digib00age');
    else if (registration === 'with-code-folder') app.setAsDefaultProtocolClient('digib00age', process.execPath, [app.getAppPath()]);

    useFetch((input, init) => net.fetch(input as string, { ...init, cache: 'no-store' }));
    Menu.setApplicationMenu(null);
    applyTheme(settings.get().theme);
    if (settings.damaged()) log.warn('app', "The settings file couldn't be read and was set aside; the defaults are used");
    createWindow();
    createTray();
    if (settings.get() && settings.damaged()) {
      report({
        kind: 'error',
        text: "Your saved settings couldn't be read, so they've been reset. The old file is kept as settings.json.damaged in the app's settings folder.",
      });
    }
    await cleanOldDownloads(downloads);

    const link = findLinkInArgv(process.argv);
    if (link) void handle(link);
  });
}

// One copy only: a second one hands its link to the first and stops.
if (app.requestSingleInstanceLock()) run();
else app.quit();
