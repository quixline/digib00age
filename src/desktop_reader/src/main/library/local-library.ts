// The device library as the app uses it: the watched folders, the files opened on their own, what was read from each and
// the places saved for them. Turns that into the list the Local files page shows, and keeps it up to date as folders
// are listed and covers are made. No Electron in here, so it can be tested; the windows, dialogs and menu are index.ts's.
import { stat } from 'node:fs/promises';
import { basename } from 'node:path';
import type { LocalChange, LocalFile, LocalFolder, LocalSnapshot } from '../../shared/types.ts';
import { isLauncherDownload } from './launcher-downloads.ts';
import type { DeviceStore, FileDetails } from './device-store.ts';
import type { FileDetailsReader } from './file-details.ts';
import type { FolderService } from './folder-service.ts';
import { buildCard, byLastRead, currentDetails, gatherEntries } from './local-files.ts';
import type { Entry, Lookups } from './local-files.ts';
import { canonicalPath, comicEnding } from './location.ts';
import { parseSavedComic } from './matching.ts';
import type { ListedComic } from './matching.ts';
import type { CopyOnPc } from './next-issue.ts';
import { markPlace } from './places.ts';

/** How often cards that were read are reported while a pass runs. */
const REPORT_EVERY_MS = 250;

const parseIssue = (json: string | undefined) => (json === undefined ? null : parseSavedComic(json));

/** Where a cover is served from. */
export const coverUrl = (fingerprint: string): string => `dgb-local://covers/${fingerprint}`;

export interface LocalLibraryOptions {
  /** Told when something on the page changed. */
  onChange: (change: LocalChange) => void;
  now?: () => Date;
  /** Told when a pass that read details has ended: there may be new fingerprints to ask the server about. */
  afterPass?: () => void;
  /** Whether the server couldn't be reached at the last try (what it said may be out of date). */
  unreachable?: () => boolean;
}

export class LocalLibrary {
  readonly #store: DeviceStore;
  readonly #folders: FolderService;
  readonly #details: FileDetailsReader;
  readonly #onChange: LocalLibraryOptions['onChange'];
  readonly #now: () => Date;
  readonly #afterPass: () => void;
  readonly #unreachable: () => boolean;
  // Files tried and found unreadable, by the stamp and size they had: they are tried again only if the file changes.
  readonly #tried = new Map<string, string>();
  #passRunning = false;
  #passAgain = false;
  #pending = 0;
  #reported = new Set<string>();
  #reportTimer: ReturnType<typeof setTimeout> | null = null;

  constructor(store: DeviceStore, folders: FolderService, details: FileDetailsReader, options: LocalLibraryOptions) {
    this.#store = store;
    this.#folders = folders;
    this.#details = details;
    this.#onChange = options.onChange;
    this.#now = options.now ?? (() => new Date());
    this.#afterPass = options.afterPass ?? (() => {});
    this.#unreachable = options.unreachable ?? (() => false);
    // An earlier version listed what the Reader Launcher handed over.
    for (const { location } of store.opened()) if (isLauncherDownload(location)) store.removeOpened(location);
  }

  #entries(): Entry[] {
    return gatherEntries(this.#store.opened(), this.#store.allFolderFiles(), this.#store.folders(), (tree) => this.#folders.isReachable(tree));
  }

  // Everything read at once: there may be thousands of files.
  #bulkLookups(): Lookups {
    const details = this.#store.allDetails();
    const comics = this.#store.allComics();
    const answers = this.#store.matchAnswers();
    const issues = this.#store.serverIssues();
    const checked = this.#store.checkedTimes();
    return this.#lookups(
      (location) => details.get(location) ?? null,
      (fingerprint) => comics.get(fingerprint) ?? null,
      (fingerprint) => answers.get(fingerprint),
      (id) => parseIssue(issues.get(id)),
      (id) => checked.get(id) ?? null,
    );
  }

  #lookups(
    details: (location: string) => FileDetails | null,
    comic: Lookups['comic'],
    match: Lookups['match'],
    issue: Lookups['issue'],
    checkedAt: Lookups['checkedAt'],
  ): Lookups {
    return { details, comic, match, issue, checkedAt, unreachable: this.#unreachable, unreadable: (l) => this.#details.unreadable(l), missing: (l) => this.#details.isMissing(l) };
  }

  /** Every comic listed, in the order shown. */
  files(): LocalFile[] {
    const lookups = this.#bulkLookups();
    return this.#entries()
      .map((entry) => buildCard(entry, lookups, coverUrl))
      .sort(byLastRead);
  }

  folders(): LocalFolder[] {
    return this.#folders.states().map((s) => ({
      tree: s.folder.tree,
      name: s.folder.name,
      fileCount: s.fileCount,
      reachable: s.reachable,
      scanning: s.scanning,
      found: s.found,
      checkedAt: s.checkedAt,
    }));
  }

  snapshot(): LocalSnapshot {
    return { files: this.files(), folders: this.folders(), scanning: this.isScanning, pending: this.#pending, working: true };
  }

  get isScanning(): boolean {
    return this.folders().some((f) => f.scanning);
  }

  /** One comic, made fresh; null if the library doesn't list it. */
  card(location: string): LocalFile | null {
    const entry = this.#entries().find((e) => e.location === location);
    if (!entry) return null;
    return buildCard(
      entry,
      this.#lookups(
        (l) => this.#store.details(l),
        (fp) => this.#store.findComic(fp),
        (fp) => this.#store.matchAnswer(fp),
        (id) => parseIssue(this.#store.serverIssue(id) ?? undefined),
        (id) => this.#store.checkedAt(id),
      ),
      coverUrl,
    );
  }

  /** The comics that can be asked about: readable, there, and with pages to tell apart. */
  matchable(): ListedComic[] {
    return this.files()
      .filter((file) => file.fingerprint && file.supported && !file.missing && file.pageCount)
      .map((file) => ({ fingerprint: file.fingerprint as string, name: file.fileName, location: file.location, pageCount: file.pageCount as number }));
  }

  /** The comics here that the server has, for finding the next copy of a series when the server can't be reached. */
  copiesOnPc(): CopyOnPc[] {
    return this.files()
      .filter((file) => file.status === 'serverAndDevice' && file.issueId !== null && file.supported && !file.missing)
      .map((file) => ({ location: file.location, title: file.title, issueId: file.issueId as number, series: file.fromServer?.series ?? null, number: file.fromServer?.number ?? null }));
  }

  /** What the server said about the files changed: the page asks for the list again. */
  matchesChanged(): void {
    this.#changed(true);
  }

  /** Whether the library lists the file at [location]: the only files the window can ask the app to act on. */
  knows(location: string): boolean {
    return this.#store.knowsLocation(location);
  }

  /**
   * Lists comics opened on their own (opening, dropping or adding them), newest last in [paths]. Returns how many were newly listed, and
   * how many weren't comics. A Reader Launcher download is temporary, so it isn't listed.
   */
  async listOpened(paths: readonly string[]): Promise<{ added: number; already: number; refused: number; locations: string[] }> {
    let added = 0;
    let already = 0;
    let refused = 0;
    const locations: string[] = [];
    for (const path of paths) {
      if (!comicEnding(path)) {
        refused++;
        continue;
      }
      const location = await canonicalPath(path);
      if (isLauncherDownload(location)) continue;
      const inFolder = this.#store.allFolderFiles().some((f) => f.file.location === location);
      const known = inFolder || this.#store.opened().some((f) => f.location === location);
      if (known) already++;
      else added++;
      // A comic in a watched folder is the folder's to list: if it is moved or deleted it drops off with the next check, and
      // a separate "opened" entry would keep it on the list greyed out.
      if (!inFolder) this.#store.addOpened({ location, name: basename(location), addedAt: this.#now().getTime() });
      locations.push(location);
    }
    this.#changed(true);
    this.startPass();
    return { added, already, refused, locations };
  }

  removeOpened(location: string): void {
    this.#store.removeOpened(location);
    this.#changed(true);
  }

  clearOpened(): void {
    this.#store.clearOpened();
    this.#changed(true);
  }

  /** Marks a listed comic read or unread. Null if it can't be told apart from other comics yet (it hasn't been read). */
  mark(location: string, read: boolean): LocalFile | null {
    const card = this.card(location);
    if (!card?.fingerprint || card.pageCount === null) return null;
    markPlace(this.#store, { fingerprint: card.fingerprint, name: card.fileName, location, pageCount: card.pageCount }, read, this.#now());
    return this.card(location);
  }

  /** Tells the page that the list changed. */
  #changed(reload: boolean, cards: LocalFile[] = []): void {
    this.#onChange({ cards, folders: this.folders(), scanning: this.isScanning, pending: this.#pending, reload });
  }

  /** Something about the folders (a scan began, advanced or ended) changed. [reload] when the listing may have. */
  foldersChanged(reload: boolean): void {
    this.#changed(reload);
    if (reload) this.startPass();
  }

  /**
   * Reads what the list needs and doesn't have yet: the page count, fingerprint and cover of each comic, one at a time in
   * the order shown, so a first scan of thousands of comics never holds anything up. A call while one is running asks it
   * to look again when it ends.
   */
  startPass(): void {
    if (this.#passRunning) {
      this.#passAgain = true;
      return;
    }
    this.#passRunning = true;
    void this.#pass().finally(() => {
      this.#passRunning = false;
      this.#pending = 0;
      this.#flushReports(true);
      this.#afterPass();
      if (this.#passAgain) {
        this.#passAgain = false;
        this.startPass();
      }
    });
  }

  async #pass(): Promise<void> {
    const lookups = this.#bulkLookups();
    const waiting = this.#entries()
      .filter((entry) => !currentDetails(entry, lookups.details(entry.location)))
      .map((entry) => ({ entry, card: buildCard(entry, lookups, coverUrl) }))
      .sort((a, b) => byLastRead(a.card, b.card))
      .map((w) => w.entry);
    this.#pending = waiting.length;
    // A comic opened on its own has no folder to say it is still there, so ask the disk each pass.
    for (const entry of this.#entries()) {
      if (entry.folder !== null || entry.modified !== null) continue;
      if (await this.#details.checkExists(entry.location)) {
        this.#reported.add(entry.location);
        this.#flushReports(false);
      }
    }
    for (const entry of waiting) {
      this.#pending--;
      await this.#readOne(entry);
      // Let the window, the menu and the pages being read have their turn between comics.
      await new Promise((resolve) => setImmediate(resolve));
    }
  }

  async #readOne(entry: Entry): Promise<void> {
    let stamp = entry.modified;
    let size = entry.size;
    if (stamp === null) {
      // A comic opened on its own: its folder never told us, so ask the disk.
      try {
        const info = await stat(entry.location);
        stamp = Math.floor(info.mtimeMs);
        size = info.size;
      } catch {
        // The read below finds the file gone and says so.
      }
    }
    const key = `${stamp}|${size}`;
    if (this.#tried.get(entry.location) === key && this.#details.unreadable(entry.location)) return;
    const found = await this.#details.read(entry.location, stamp, size);
    if (!found) this.#tried.set(entry.location, key);
    else this.#tried.delete(entry.location);
    this.#reported.add(entry.location);
    this.#flushReports(false);
  }

  #flushReports(now: boolean): void {
    if (this.#reported.size === 0) return;
    if (!now) {
      this.#reportTimer ??= setTimeout(() => this.#flushReports(true), REPORT_EVERY_MS);
      return;
    }
    if (this.#reportTimer) clearTimeout(this.#reportTimer);
    this.#reportTimer = null;
    const cards = [...this.#reported].map((l) => this.card(l)).filter((c): c is LocalFile => c !== null);
    this.#reported.clear();
    this.#onChange({ cards, folders: this.folders(), scanning: this.isScanning, pending: this.#pending, reload: false });
  }
}
