/** What the app tells the window about itself. */
export interface AppInfo {
  name: string;
  version: string;
  platform: string;
  electron: string;
  chromium: string;
  node: string;
}

/** What the window can ask the app to do, as window.reader. */
export interface ReaderApi {
  getAppInfo(): Promise<AppInfo>;
  /** Opens the licence notices that Electron and Chromium ship with the app. False if they can't be found. */
  openRuntimeLicences(): Promise<boolean>;
  /** The saved settings, and whether the file had to be set aside because it couldn't be read. */
  getSettings(): Promise<{ settings: Settings; damaged: boolean }>;
  /** Saves a change. A server address that isn't one, or a file that can't be written, comes back as a message. */
  updateSettings(patch: SettingsPatch): Promise<SettingsResult>;
  /** Called with the new settings whenever they change, from any window. Returns a way to stop listening. */
  onSettings(callback: (settings: Settings) => void): () => void;
  /** Asks for the file dialog. The comic, if one is chosen, arrives through [onComicOpened]; a failure is shown by the app. */
  openFile(): Promise<void>;
  /** Tells the app the reader has been left, so it can let go of the comic. */
  closeComic(): Promise<void>;
  /** Opens an issue of the server's library to read (the next issue, or a Read button). A failure is shown by the app. */
  openIssue(id: number): Promise<void>;
  /** Tells the app which page of the open comic is being read, so it can keep the server's place. Local comics keep none yet. */
  pageChanged(page: number): Promise<void>;
  /** An issue's name for the "Up next" line, or null if the server can't say. */
  getIssueLabel(id: number): Promise<string | null>;
  /** Called when a comic has been opened, by the File menu or [openFile]. */
  onComicOpened(callback: (comic: OpenComic) => void): () => void;
  /** Called when the View menu asks the reader to do something. */
  onMenuAction(callback: (action: ReaderAction) => void): () => void;
  /** Tells the app which mode the reader is in, so the menu can grey out what doesn't apply (the Fit items in scroll mode). */
  setReaderMode(mode: ReadingMode): Promise<void>;
  setFullScreen(on: boolean): Promise<void>;
  isFullScreen(): Promise<boolean>;
  /** Called when the window enters or leaves full screen, by any means. */
  onFullScreen(callback: (on: boolean) => void): () => void;
}

/** A comic the reader has been given. Its pages are read through the page address for its [kind] and [key]. */
export interface OpenComic {
  /** `local`: a file opened here (`dgb-local://<key>/<page>`). `server`: an issue on the server (`dgb-server://page/<key>/<page>`). */
  kind: 'local' | 'server';
  key: string;
  title: string;
  /** Where it is from, for the line under the title. */
  where: string;
  pageCount: number;
  /** The page to open at, counting from 0: where the server has the reader up to. */
  startPage: number;
  /** The issue that follows, if the server has one; offered when the last page is passed. */
  nextIssue: number | null;
}

/** What the View menu can ask the reader to do. */
export type ReaderAction = 'readingScroll' | 'readingPage' | 'fitPage' | 'fitWidth' | 'fitHeight' | 'fitActual' | 'zoomIn' | 'zoomOut' | 'actualSize';

export type Theme = 'auto' | 'light' | 'dark';
export type ReadingMode = 'scroll' | 'page';
export const TITLES_PER_PAGE = [25, 50, 75, 100] as const;

/** What the app remembers between runs. */
export interface Settings {
  /** The one server this app talks to, as its origin (for example http://library:9800), or null if none is set. */
  server: string | null;
  theme: Theme;
  readingMode: ReadingMode;
  /** How many titles a library page shows at a time. */
  titlesPerPage: (typeof TITLES_PER_PAGE)[number];
}

/** A change to the settings. `server` is the address as typed; the app checks it and keeps its origin. */
export type SettingsPatch = Partial<Omit<Settings, 'server'>> & { server?: string | null };

export type SettingsResult = { ok: true; settings: Settings } | { ok: false; message: string };
