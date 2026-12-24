/** What the app tells the window about itself. */
export interface AppInfo {
  name: string;
  version: string;
  platform: string;
  /** The Microsoft Store's copy. */
  store: boolean;
  electron: string;
  chromium: string;
  node: string;
}

/** One of the menus' keys, as the Keyboard shortcuts window lists it (v2.14 Item 14). */
export interface MenuShortcut {
  /** The key caps pressed together, e.g. ["Ctrl", "O"]. */
  keys: string[];
  what: string;
}

/** What the window can ask the app to do, as window.reader. */
export interface ReaderApi {
  getAppInfo(): Promise<AppInfo>;
  /** The keys the menus carry, for this platform, read from the menu itself. */
  getMenuShortcuts(): Promise<MenuShortcut[]>;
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
  /** The next issue after the comic being read (a comic on this PC that the server has), or null if there is none to offer. Never rejects. */
  findNextIssue(): Promise<NextOffer | null>;
  /** Saves the server offered with the comic being read and opens the comic again, at that server's place. */
  connectOffered(): Promise<void>;
  /** Called when a comic has been opened, by the File menu or [openFile]. */
  onComicOpened(callback: (comic: OpenComic) => void): () => void;
  /** Called when the View menu asks the reader to do something. */
  onMenuAction(callback: (action: ReaderAction) => void): () => void;
  setFullScreen(on: boolean): Promise<void>;
  isFullScreen(): Promise<boolean>;
  /** Called when the window enters or leaves full screen, by any means. */
  onFullScreen(callback: (on: boolean) => void): () => void;
  /** The Libraries tabs for the side menu, and whether the saved server could be reached for them. Never rejects. */
  getNavigation(): Promise<Navigation>;
  /** Tries an address as typed in Settings, without saving it: is there a digib00age library there? */
  testConnection(address: string): Promise<ConnectionResult>;
  /** First run only: a digib00age library answering at localhost:9800, asked about once per run and never when a server is set. Null if none. Never rejects. */
  findLocalServer(): Promise<LocalServer | null>;
  /** The server's library as cards (one per series or single), all of it or one Libraries tab's. Rejects with a message fit to show. */
  getLibrary(scope: LibraryScope): Promise<LibraryCard[]>;
  /** Home's strips of covers, in the server's order. Rejects with a message fit to show. */
  getHomeStrips(): Promise<HomeStrip[]>;
  /** A series (any one of its issues' ids names it) with its issues. Rejects with a message fit to show. */
  getSeries(anchorId: number, scope?: FieldScope): Promise<SeriesDetail>;
  /** One level of a Folder View library: its folders and the comics directly in it. [path] is relative to the library's root ('' is the root). */
  getFolder(tabId: number, path: string): Promise<FolderContents>;
  /** Folder View's search: the comics matching [query] anywhere under the library, each with its folder. */
  getFolderSearch(tabId: number, query: string): Promise<FolderFile[]>;
  /** One issue's details. Rejects with a message fit to show. */
  getIssueDetail(id: number): Promise<IssueDetail>;
  /** Marks issues read or unread on the server. Rejects with a message fit to show; nothing is kept to try again. */
  markRead(ids: number[], read: boolean): Promise<void>;
  setFavourite(id: number, favourite: boolean): Promise<void>;
  /** Adds an issue to the reading queue, or takes it out. */
  setQueued(id: number, queued: boolean): Promise<void>;
  /** 0 clears the rating. */
  setRating(id: number, rating: number): Promise<void>;
  /** Called when the Options menu asks for the Settings screen. */
  onShowSettings(callback: () => void): () => void;

  /** Tells the app the window is listening, so a comic named on the command line can be handed over. Call once, after subscribing. */
  rendererReady(): Promise<void>;
  /** Every comic on this PC the app lists (watched folders and files opened on their own), the folders, and the state of the scan. Never rejects. */
  getLocalFiles(): Promise<LocalSnapshot>;
  /** Just the watched folders and what each is doing, without the comics: the cheap thing for Manage folders to ask. */
  getLocalFolders(): Promise<LocalFolder[]>;
  /** Called when the list changes: cards that were read, folders being scanned, or a call to ask for everything again. */
  onLocalChanged(callback: (change: LocalChange) => void): () => void;
  /** Shows the system's folder picker and watches the folder chosen. Rejects with a message fit to show. */
  addFolder(): Promise<AddFolderResult>;
  /** Stops watching a folder. The folder's files and everyone's saved places are untouched. */
  removeFolder(tree: string): Promise<void>;
  /** Lists the watched folders again now. Resolves when that is done. */
  scanNow(): Promise<void>;
  /** Shows the system's file picker and lists the comics chosen, without opening them. */
  addFiles(): Promise<AddFilesResult>;
  /** Opens a listed comic to read. A failure is shown by the app. */
  readLocalFile(location: string): Promise<void>;
  /** Marks a listed comic read or unread (its place goes back to the first page). Resolves with the card as it is now, or null if it can't be marked. */
  markLocalRead(location: string, read: boolean): Promise<LocalFile | null>;
  /** Shows the file in the system's file manager. */
  showInFolder(location: string): Promise<void>;
  /** Takes a comic opened on its own off the list. The file and its saved place are kept. */
  removeOpened(location: string): Promise<void>;
  /** The path of a file the window was given by a drop. Empty if the system can't say. Only the app can ask, so only the app can make it a path. */
  pathForFile(file: File): string;
  /** Opens the first of the dropped comics and lists them all. Resolves with how many were taken. */
  openDropped(paths: string[]): Promise<DropResult>;
  /** Called when the File menu asks for the Local files page. */
  onShowLocalFiles(callback: () => void): () => void;
  /** Called when the Help menu asks for the welcome screen. */
  onShowWelcome(callback: () => void): () => void;
  /** Called when the Help menu asks for the User guide. */
  onShowGuide(callback: () => void): () => void;
  /** Called when the File menu asks for Manage folders. */
  onShowManageFolders(callback: () => void): () => void;
}

/** Whether a listed comic is also on the server (v2.12 Item 7). `notChecked` until the server has answered for it. */
export type LocalStatus = 'serverAndDevice' | 'deviceOnly' | 'notChecked';

/** What the server says about a comic on this PC that is also in its library (the `issues` of `POST /api/match`). */
export interface ServerComic {
  issueId: number;
  series: string | null;
  number: string | null;
  title: string | null;
  publisher: string | null;
  year: number | null;
  pageCount: number | null;
  favourite: boolean;
  /** 1 to 5, or null. */
  rating: number | null;
  queued: boolean;
  flagged: boolean;
  readStatus: ReadStatus;
  /** Counting from 0. */
  currentPage: number;
  /** When it was last read, as the server dates it (ISO, UTC), or null. */
  lastReadAt: string | null;
}

/** What the server last said about a comic on this PC that it has, for the "From your server" box and the star on a card. */
export interface FromServer {
  series: string | null;
  number: string | null;
  publisher: string | null;
  year: number | null;
  favourite: boolean;
  /** 1 to 5, or null. */
  rating: number | null;
  queued: boolean;
  /** When the server last said it (ms since 1970), or null if that wasn't kept. */
  checkedAt: number | null;
  /** The server couldn't be reached at the last try, so this may be out of date. */
  stale: boolean;
}

/** Why a comic can't be read, in the words a card and the details panel say. */
export interface UnreadableNotice {
  short: string;
  sentence: string;
  hint: string | null;
}

/** What a comic's own ComicInfo.xml says (v2.18 Item 6), read on this PC. Null where it says nothing. */
export interface ComicInfo {
  series: string | null;
  number: string | null;
  title: string | null;
  volume: number | null;
  publisher: string | null;
  year: number | null;
  format: string | null;
  genres: string[];
  writer: string | null;
  /** The penciller, as the server calls the artist. */
  artist: string | null;
  summary: string | null;
  ageRating: string | null;
  /** As written, usually an ISO code such as "en". */
  language: string | null;
  pageCount: number | null;
}

/** One comic on this PC, as the Local files page shows it. */
export interface LocalFile {
  /** The file's path. Only a name for the app to look the file up by: the window never opens it. */
  location: string;
  /** The file's name without its ending, or the issue's name once matched. */
  title: string;
  fileName: string;
  /** "On this PC · D:\Comics". */
  where: string;
  /** Null for a comic that can't be read, or one that hasn't been read yet. */
  status: LocalStatus | null;
  /** The server's issue this comic is, when `status` is `serverAndDevice`. */
  issueId: number | null;
  /** What the server last said about it, when `status` is `serverAndDevice`. */
  fromServer: FromServer | null;
  /** The watched folder it is in (its path), or null for a comic opened on its own. */
  folder: string | null;
  /** The folders between the watched folder and the file, joined by "/". */
  path: string;
  /** Opened on its own (and so can be taken off the list one by one). */
  opened: boolean;
  size: number | null;
  pageCount: number | null;
  /** A `dgb-local://covers/<fingerprint>` address, or null while there is none. */
  cover: string | null;
  fingerprint: string | null;
  currentPage: number;
  readState: ReadStatus;
  /** When a page was last turned (ISO), or null. */
  lastReadAt: string | null;
  /** Can be opened to read: a zip, whatever it is called. False for a RAR, a broken file and a file gone from disk. */
  supported: boolean;
  /** Not read yet, so nothing is known about it. */
  checking: boolean;
  /** The file wasn't there when it was last tried. */
  missing: boolean;
  unreadable: UnreadableNotice | null;
  /** What its own ComicInfo.xml says, if it has one (v2.18 Item 6). */
  comicInfo: ComicInfo | null;
  /** When it came onto the list (ms since 1970): opened, or put in its folder. Null where that isn't known (v2.18 Item 7). */
  added: number | null;
}

/** A watched folder, for Manage folders and the Local files page. */
export interface LocalFolder {
  tree: string;
  name: string;
  fileCount: number;
  reachable: boolean;
  scanning: boolean;
  /** Comics found so far in a scan under way. */
  found: number;
  /** When it was last listed in this run (ms since 1970), or null. */
  checkedAt: number | null;
}

export interface LocalSnapshot {
  /** In the order shown: most recently read first, then by title. */
  files: LocalFile[];
  folders: LocalFolder[];
  /** The watched folders are being listed. */
  scanning: boolean;
  /** How many comics are still waiting to be read for their covers and page counts. */
  pending: number;
  /** False if the library's database couldn't be opened: nothing is kept, and the page says so. */
  working: boolean;
}

/** Something on the Local files page changed. */
export interface LocalChange {
  /** Cards to swap in, each by its location. */
  cards: LocalFile[];
  folders: LocalFolder[];
  scanning: boolean;
  pending: number;
  /** Ask for everything again (a scan ended, a folder was added or removed, a file was listed). */
  reload: boolean;
}

export type AddFolderResult = { result: 'added' | 'alreadyIncluded' | 'cancelled' };
export interface AddFilesResult {
  /** Comics newly on the list. */
  added: number;
  /** Chosen files that were already listed. */
  already: number;
  /** Chosen files that aren't .cbz or .cbr. */
  refused: number;
}
export interface DropResult {
  taken: number;
  refused: number;
}

/** A Libraries tab: one of the custom tabs the server shows in its own side menu. */
export interface LibraryTab {
  id: number;
  name: string;
  /** `folder` opens Folder View; anything else opens Browse scoped to the tab. */
  viewMode: 'flat' | 'folder';
  basisType: string;
}

/** What the side menu is built from. */
export interface Navigation {
  tabs: LibraryTab[];
  /** False when no server is set or it couldn't be reached: the menu's entries are then dimmed. */
  online: boolean;
  /** True when [tabs] are the copy saved from the last time the server answered. */
  cached: boolean;
  /** Why the server couldn't be used, in words fit to show, or null. */
  problem: string | null;
}

/** The answer to Test connection. [address] is the address as the app will keep it. */
export type ConnectionResult = { ok: true; address: string; tabs: number } | { ok: false; message: string };

/** A library found on this PC: its address as the app would keep it, and how many Libraries tabs it has. */
export interface LocalServer {
  address: string;
  tabs: number;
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
  /** A comic on this PC that the server has: the next issue is asked for when the last page is passed (`findNextIssue`). */
  askNext?: boolean;
  /** Something to say once the comic is open (its place couldn't be loaded, so nothing will be saved), or null. */
  notice?: string | null;
  /** The server a Reader Launcher download came from, when the reader isn't connected to it: connecting is offered. */
  offerServer?: string | null;
  /** With [offerServer], the server the reader is connected to instead, or null for none. */
  connectedServer?: string | null;
}

/** What is offered at the end of a comic read from this PC: the next issue from the server, or the next copy on this PC when the server can't be reached. */
export type NextOffer =
  | { source: 'server'; issue: number; label: string | null }
  | { source: 'pc'; location: string; label: string };

/** What the View menu can ask the reader to do. */
export type ReaderAction = 'readingScroll' | 'readingPage' | 'fitPage' | 'fitWidth' | 'fitHeight' | 'fitActual' | 'zoomIn' | 'zoomOut' | 'actualSize';

export type Theme = 'auto' | 'light' | 'dark';
export type ReadingMode = 'scroll' | 'page';
export const TITLES_PER_PAGE = [25, 50, 75, 100] as const;

/** What the app remembers between runs. */
export interface Settings {
  /** The one server this app talks to, as its origin (for example http://library:9800), or null if none is set. */
  server: string | null;
  /**
   * Gone offline from Settings (v2.18 Item 5): the address is kept, but nothing is asked of the server until Go online,
   * even after a restart. Places read meanwhile wait to be sent.
   */
  offline: boolean;
  theme: Theme;
  readingMode: ReadingMode;
  /** How many titles a library page shows at a time. */
  titlesPerPage: (typeof TITLES_PER_PAGE)[number];
}

/** A change to the settings. `server` is the address as typed; the app checks it and keeps its origin. */
export type SettingsPatch = Partial<Omit<Settings, 'server'>> & { server?: string | null };

export type SettingsResult = { ok: true; settings: Settings } | { ok: false; message: string };

/** Which part of the library to fetch: a Libraries tab by its id, or all of it. */
/**
 * One field's one value, as a Home strip the admin added from a field, or a "view all" page, narrows the library
 * (`GET /api/library?field=&value=`). [value] is null only for the reading queue, which has none. [label] is for the
 * screen only: a writer or artist's value is a number, and the server sends their name beside it.
 */
export interface FieldScope {
  field: string;
  value: string | null;
  label?: string | null;
}

export interface LibraryScope {
  tabId: number | null;
  /** Only the comics with this field value. Not with a tab. */
  field?: FieldScope;
  /** Only titles matching this search (the server's `?q=`), so a series counts just its matching issues. Narrows a tab or a field. */
  query?: string;
}

export type ReadStatus = 'unread' | 'reading' | 'read';

/** One issue in a series' list (`GET /api/series/{id}`). */
export interface SeriesIssue {
  id: number;
  number: string | null;
  title: string | null;
  year: number | null;
  month: number | null;
  pageCount: number | null;
  summary: string | null;
  cover: string | null;
  readStatus: ReadStatus;
  currentPage: number;
  /** The file is gone from the server's library, so it can't be opened. */
  missing: boolean;
  favourite: boolean;
  flagged: boolean;
  rating: number | null;
  genres: string[];
  format: string | null;
  blackAndWhite: boolean;
  ageRating: string | null;
  writer: string | null;
  publisher: string | null;
  addedAt: number;
}

/** A folder in Folder View (`GET /api/library/tab/{id}/folder`): counts and years cover everything underneath it. */
export interface FolderEntry {
  name: string;
  issueCount: number;
  /** A `dgb-server://cover/...` address for a comic somewhere under the folder (the server picks a different one each time), or null. */
  cover: string | null;
  /** Some comic under the folder is a favourite. */
  hasFavourite: boolean;
  /** Some comic under the folder is flagged for review. */
  hasFlagged: boolean;
  yearMin: number | null;
  yearMax: number | null;
}

/** A comic in Folder View: an issue with its series name. [folder] is where it lives under the library's root, for search results ('' at the root). */
export interface FolderFile extends SeriesIssue {
  series: string;
  folder: string;
  /** As LibraryCard's: set in search results. */
  searchRank: number | null;
}

export interface FolderContents {
  folders: FolderEntry[];
  files: FolderFile[];
}

export interface SeriesDetail {
  name: string;
  publisher: string | null;
  year: number | null;
  formatGroup: string;
  cover: string | null;
  genres: string[];
  issues: SeriesIssue[];
}

/** One issue's page (`GET /api/issue/{id}`). */
/** A writer or artist. [id] is the server's person, which a link to their comics needs; a plain-text credit has none. */
export interface Credit {
  id: number | null;
  name: string;
}

export interface IssueDetail {
  id: number;
  series: string;
  number: string | null;
  title: string | null;
  year: number | null;
  publisher: string | null;
  language: string | null;
  format: string | null;
  formatGroup: string;
  summary: string | null;
  writers: Credit[];
  pencillers: Credit[];
  /** How many issues the series says it has, if it says. */
  count: number | null;
  genres: string[];
  ageRating: string | null;
  pageCount: number | null;
  cover: string | null;
  readStatus: ReadStatus;
  currentPage: number;
  favourite: boolean;
  flagged: boolean;
  /** In the reading queue (v2.18 Item 3). */
  queued: boolean;
  rating: number | null;
  missing: boolean;
  prevIssueId: number | null;
  nextIssueId: number | null;
}

/** One cover on a Home strip: always a single issue (`GET /api/home/strips`). */
export interface HomeCard {
  id: number;
  name: string;
  number: string | null;
  year: number | null;
  genres: string[];
  formatGroup: string;
  /** A `dgb-server://cover/...` address the window can show, or null. */
  cover: string | null;
  readStatus: 'unread' | 'reading' | 'read';
  pageCount: number | null;
  currentPage: number;
  favourite: boolean;
  flagged: boolean;
  rating: number | null;
}

export interface HomeStrip {
  id: number;
  title: string;
  items: HomeCard[];
  /** What the heading opens ("view all"): set for a strip the admin added from a field, null for the rest. */
  scope: FieldScope | null;
}

/**
 * One card of `GET /api/library`: a series, or a single issue. Same fields the web and mobile libraries use, under
 * this app's own names. [cover] is a `dgb-server://cover/...` address the window can show, or null.
 */
export interface LibraryCard {
  /** Folder View search results only: where the comic is, "2000 AD › Judge Dredd › 1980s". */
  where?: string;
  /** `series_anchor_id`: the issue the card stands for (a Single's own issue, a series' first). */
  id: number;
  name: string;
  publisher: string | null;
  year: number | null;
  genres: string[];
  formats: string[];
  ageRatings: string[];
  writers: string[];
  hasBw: boolean;
  issueCount: number;
  unreadCount: number;
  readCount: number;
  readingCount: number;
  /** Which of the Unread / Reading / Read lists the card belongs to, decided by the server. */
  matchUnread: boolean;
  matchReading: boolean;
  matchRead: boolean;
  favourite: boolean;
  flagged: boolean;
  /** The reader's own star rating, 1 to 5. */
  rating: number | null;
  cover: string | null;
  /** `Series` or `Singles`. */
  formatGroup: string;
  summary: string | null;
  /** A Single's page count, and where the reader is in it. */
  pageCount: number | null;
  currentPage: number;
  /** The server's 0 to 100 for a series, part-read issues included; null from an older server. */
  seriesPercent: number | null;
  /** A card for one issue standing in a queue rather than a series: its number. */
  linkAsIssue: boolean;
  number: string | null;
  /** The newest publication date of any issue, for sorting by Newest. */
  latestYear: number | null;
  latestMonth: number | null;
  /** When the newest issue was added, in milliseconds, or 0, for sorting by Recent. */
  addedAt: number;
  /** In search results, how good the match is, lowest first (0 is a name match); null otherwise. */
  searchRank: number | null;
}
