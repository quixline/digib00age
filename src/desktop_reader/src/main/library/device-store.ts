// The device library's database: what this PC knows about comics that aren't on a server. Saved places are kept by
// the fingerprint of a comic's pages, so a place follows a file that is renamed or moved; the listing of each
// watched folder and what was read from each file are kept so that the page can show at once.
//
// The same seven tables as the mobile app's schema 4 (device_library.dart); schema 5 adds what a file's ComicInfo.xml says
// to its details (v2.18 Item 6). The two answer tables hold what the server
// said about the files (v2.12 Item 7); `match_state` (this app's own, no schema bump) says which server said it. Built on Node's own `node:sqlite`, and nothing else
// in the app touches it, so it can be swapped for another engine in this one file.
import { DatabaseSync } from 'node:sqlite';
import type { SQLInputValue } from 'node:sqlite';
import type { ComicInfo } from '../../shared/types.ts';
import { readSavedComicInfo, savedComicInfo } from './comic-info.ts';

export const SCHEMA_VERSION = 5;

/** The most files opened one at a time that stay listed. */
export const OPENED_LIMIT = 100;

export type ReadStatus = 'unread' | 'reading' | 'read';

/** A comic's place, kept by the fingerprint of its pages. */
export interface DeviceComic {
  fingerprint: string;
  /** Labels only, as last seen: the comic may be renamed or moved. */
  name: string;
  location: string;
  pageCount: number;
  currentPage: number;
  status: ReadStatus;
  /** When a page was last turned (ISO, UTC); opening is not reading. */
  lastReadAt: string | null;
}

/** This comic after its reader moved to [page]: read on the last page, otherwise reading. */
export function turnedTo(comic: DeviceComic, page: number, at: Date): DeviceComic {
  return { ...comic, currentPage: page, status: page === comic.pageCount - 1 ? 'read' : 'reading', lastReadAt: at.toISOString() };
}

/** A file picked, dropped or sent to the app that can be opened again. */
export interface OpenedFile {
  location: string;
  name: string;
  /** Milliseconds since 1970. */
  addedAt: number;
}

/** A folder the user added. */
export interface AddedFolder {
  /** The folder's path. */
  tree: string;
  name: string;
  addedAt: number;
}

/** A comic as a folder's listing last had it. */
export interface FoundFile {
  location: string;
  name: string;
  /** The folders between the added folder and the file, joined by "/"; empty at the top. */
  path: string;
  size: number;
  /** Milliseconds since 1970. */
  modified: number;
}

/** What was read from a file, so that it needn't be read again. */
export interface FileDetails {
  location: string;
  size: number | null;
  /** Changes when the file is replaced: its modified time, where that is known. */
  stamp: number | null;
  pageCount: number | null;
  fingerprint: string | null;
  coverPath: string | null;
  /** What its ComicInfo.xml says, if it has one (v2.18 Item 6). */
  comicInfo?: ComicInfo | null;
  /**
   * Whether the file was looked at for a ComicInfo.xml. Details kept before schema 5 weren't, and are looked at once
   * more for it. Taken as true when left out.
   */
  comicInfoRead?: boolean;
}

type Row = Record<string, unknown>;

const text = (v: unknown): string => String(v);
const num = (v: unknown): number => Number(v);
const maybeNum = (v: unknown): number | null => (v === null || v === undefined ? null : Number(v));
const maybeText = (v: unknown): string | null => (v === null || v === undefined ? null : String(v));

const SCHEMA = `
  CREATE TABLE IF NOT EXISTS comics (
    fingerprint TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    location TEXT NOT NULL,
    page_count INTEGER NOT NULL,
    current_page INTEGER NOT NULL,
    status TEXT NOT NULL,
    last_read_at TEXT
  );
  CREATE TABLE IF NOT EXISTS opened_files (
    location TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    provider TEXT,
    added_at INTEGER NOT NULL
  );
  CREATE TABLE IF NOT EXISTS file_details (
    location TEXT PRIMARY KEY,
    size INTEGER,
    stamp INTEGER,
    page_count INTEGER,
    fingerprint TEXT,
    cover_path TEXT,
    comic_info TEXT
  );
  CREATE TABLE IF NOT EXISTS folders (
    tree TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    added_at INTEGER NOT NULL
  );
  CREATE TABLE IF NOT EXISTS folder_files (
    location TEXT PRIMARY KEY,
    tree TEXT NOT NULL,
    name TEXT NOT NULL,
    path TEXT NOT NULL,
    size INTEGER NOT NULL,
    modified INTEGER NOT NULL
  );
  CREATE INDEX IF NOT EXISTS folder_files_tree ON folder_files (tree);
  CREATE TABLE IF NOT EXISTS file_matches (
    fingerprint TEXT PRIMARY KEY,
    issue_id INTEGER
  );
  CREATE TABLE IF NOT EXISTS server_issues (
    issue_id INTEGER PRIMARY KEY,
    details TEXT NOT NULL
  );
  CREATE TABLE IF NOT EXISTS match_state (
    key TEXT PRIMARY KEY,
    value TEXT
  );
`;

export class DeviceStore {
  readonly #db: DatabaseSync;

  /** Opens (or creates) the database at [file], or in memory with ':memory:'. Throws if it can't be opened. */
  constructor(file: string) {
    this.#db = new DatabaseSync(file);
    try {
      const version = num(this.#all('PRAGMA user_version')[0]?.user_version ?? 0);
      // A newer app's database is left as it is rather than read as if it were this one.
      if (version > SCHEMA_VERSION) throw new Error(`The device library was made by a newer version of the app (schema ${version}).`);
      // Every table is created if it is missing; what is there is left as it is.
      this.#db.exec(SCHEMA);
      // A table from before schema 5 gains the column; its rows say they weren't looked at for a ComicInfo.
      const columns = this.#all('PRAGMA table_info(file_details)').map((row) => text(row.name));
      if (!columns.includes('comic_info')) this.#db.exec('ALTER TABLE file_details ADD COLUMN comic_info TEXT');
      if (version < SCHEMA_VERSION) this.#db.exec(`PRAGMA user_version = ${SCHEMA_VERSION}`);
    } catch (error) {
      this.#db.close();
      throw error;
    }
  }

  close(): void {
    if (this.#db.isOpen) this.#db.close();
  }

  get schemaVersion(): number {
    return num(this.#all('PRAGMA user_version')[0]?.user_version ?? 0);
  }

  #all(sql: string, ...params: SQLInputValue[]): Row[] {
    return this.#db.prepare(sql).all(...params) as Row[];
  }

  #run(sql: string, ...params: SQLInputValue[]): void {
    this.#db.prepare(sql).run(...params);
  }

  /** Runs [work] as one change: all of it is kept or none. */
  #transaction<T>(work: () => T): T {
    this.#db.exec('BEGIN IMMEDIATE');
    try {
      const result = work();
      this.#db.exec('COMMIT');
      return result;
    } catch (error) {
      this.#db.exec('ROLLBACK');
      throw error;
    }
  }

  // --- saved places ---

  #comic(row: Row): DeviceComic {
    return {
      fingerprint: text(row.fingerprint),
      name: text(row.name),
      location: text(row.location),
      pageCount: num(row.page_count),
      currentPage: num(row.current_page),
      status: text(row.status) as ReadStatus,
      lastReadAt: maybeText(row.last_read_at),
    };
  }

  findComic(fingerprint: string): DeviceComic | null {
    const row = this.#all('SELECT * FROM comics WHERE fingerprint = ?', fingerprint)[0];
    return row ? this.#comic(row) : null;
  }

  /** Every saved comic, by fingerprint. */
  allComics(): Map<string, DeviceComic> {
    return new Map(this.#all('SELECT * FROM comics').map((row) => [text(row.fingerprint), this.#comic(row)]));
  }

  /** Adds the comic, or replaces the one with the same fingerprint. */
  saveComic(comic: DeviceComic): void {
    this.#run(
      `INSERT OR REPLACE INTO comics (fingerprint, name, location, page_count, current_page, status, last_read_at)
       VALUES (?, ?, ?, ?, ?, ?, ?)`,
      comic.fingerprint,
      comic.name,
      comic.location,
      comic.pageCount,
      comic.currentPage,
      comic.status,
      comic.lastReadAt,
    );
  }

  // --- what the server said about the files (v2.12 Item 7) ---

  /** The server's answer for each fingerprint asked about: an issue id, or null for "not in the library". No row: not asked, or not answered. */
  matchAnswers(): Map<string, number | null> {
    return new Map(this.#all('SELECT fingerprint, issue_id FROM file_matches').map((row) => [text(row.fingerprint), maybeNum(row.issue_id)]));
  }

  /** One answer: an issue id, null, or undefined if there is none. */
  matchAnswer(fingerprint: string): number | null | undefined {
    const row = this.#all('SELECT issue_id FROM file_matches WHERE fingerprint = ?', fingerprint)[0];
    return row ? maybeNum(row.issue_id) : undefined;
  }

  /** One issue's saved details (JSON text), or null. */
  serverIssue(id: number): string | null {
    const row = this.#all('SELECT details FROM server_issues WHERE issue_id = ?', id)[0];
    return row ? text(row.details) : null;
  }

  /** The server's details for the issues the files matched, as saved (JSON text), by issue id. */
  serverIssues(): Map<number, string> {
    return new Map(this.#all('SELECT issue_id, details FROM server_issues').map((row) => [num(row.issue_id), text(row.details)]));
  }

  /**
   * Keeps one reply: [answers] are set, [unanswered] lose any answer they had (the server hasn't looked at everything yet),
   * [issues] are set, and details no answer points at any more are dropped.
   */
  saveMatches(answers: ReadonlyMap<string, number | null>, unanswered: readonly string[], issues: ReadonlyMap<number, string>): void {
    this.#transaction(() => {
      const setAnswer = this.#db.prepare('INSERT OR REPLACE INTO file_matches (fingerprint, issue_id) VALUES (?, ?)');
      for (const [fingerprint, issue] of answers) setAnswer.run(fingerprint, issue);
      const drop = this.#db.prepare('DELETE FROM file_matches WHERE fingerprint = ?');
      for (const fingerprint of unanswered) drop.run(fingerprint);
      const setIssue = this.#db.prepare('INSERT OR REPLACE INTO server_issues (issue_id, details) VALUES (?, ?)');
      for (const [id, details] of issues) setIssue.run(id, details);
      this.#run('DELETE FROM server_issues WHERE issue_id NOT IN (SELECT issue_id FROM file_matches WHERE issue_id IS NOT NULL)');
      this.#run("DELETE FROM match_state WHERE key LIKE 'checked:%' AND CAST(substr(key, 9) AS INTEGER) NOT IN (SELECT issue_id FROM server_issues)");
    });
  }

  /** Notes that the server said these issues' details at [at] (ms since 1970). Kept apart from the details, which only change when the server's answer does. */
  markChecked(issues: Iterable<number>, at: number): void {
    this.#transaction(() => {
      const set = this.#db.prepare('INSERT OR REPLACE INTO match_state (key, value) VALUES (?, ?)');
      for (const issue of issues) set.run(`checked:${issue}`, String(at));
    });
  }

  /** When the server last said each issue's details (ms since 1970), by issue id. */
  checkedTimes(): Map<number, number> {
    const times = new Map<number, number>();
    for (const row of this.#all("SELECT key, value FROM match_state WHERE key LIKE 'checked:%'")) {
      const at = Number(text(row.value));
      if (Number.isFinite(at)) times.set(Number(text(row.key).slice('checked:'.length)), at);
    }
    return times;
  }

  /** When the server last said issue [id]'s details, or null. */
  checkedAt(id: number): number | null {
    const row = this.#all('SELECT value FROM match_state WHERE key = ?', `checked:${id}`)[0];
    const at = row ? Number(text(row.value)) : NaN;
    return Number.isFinite(at) ? at : null;
  }

  /** Forgets every answer: they came from a server that is no longer the one. */
  forgetMatches(): void {
    this.#transaction(() => {
      this.#run('DELETE FROM file_matches');
      this.#run('DELETE FROM server_issues');
      this.#run("DELETE FROM match_state WHERE key LIKE 'checked:%'");
    });
  }

  /** The server (its address) the saved answers came from, or null. */
  matchServer(): string | null {
    const row = this.#all("SELECT value FROM match_state WHERE key = 'server'")[0];
    return row && row.value !== null ? text(row.value) : null;
  }

  setMatchServer(server: string | null): void {
    this.#run("INSERT OR REPLACE INTO match_state (key, value) VALUES ('server', ?)", server);
  }

  // --- files opened one at a time ---

  /** Newest first. */
  opened(): OpenedFile[] {
    return this.#all('SELECT location, name, added_at FROM opened_files ORDER BY added_at DESC, rowid DESC').map((row) => ({
      location: text(row.location),
      name: text(row.name),
      addedAt: num(row.added_at),
    }));
  }

  /** Lists [file] as the newest. Beyond [OPENED_LIMIT] the oldest are dropped; their locations are returned. */
  addOpened(file: OpenedFile): string[] {
    return this.#transaction(() => {
      this.#run('INSERT OR REPLACE INTO opened_files (location, name, provider, added_at) VALUES (?, ?, NULL, ?)', file.location, file.name, file.addedAt);
      const dropped = this.#all('SELECT location FROM opened_files ORDER BY added_at DESC, rowid DESC LIMIT -1 OFFSET ?', OPENED_LIMIT).map((r) =>
        text(r.location),
      );
      for (const location of dropped) this.#forgetOpened(location);
      return dropped;
    });
  }

  // What was read from a file listed only because it was opened goes with it, unless a folder lists it too.
  #forgetOpened(location: string): void {
    this.#run('DELETE FROM opened_files WHERE location = ?', location);
    if (!this.#all('SELECT 1 AS x FROM folder_files WHERE location = ?', location)[0]) this.#run('DELETE FROM file_details WHERE location = ?', location);
  }

  removeOpened(location: string): void {
    this.#transaction(() => this.#forgetOpened(location));
  }

  /** Takes every opened file off the list. The files and their saved places are kept. */
  clearOpened(): void {
    this.#transaction(() => {
      for (const { location } of this.opened()) this.#forgetOpened(location);
    });
  }

  /** Whether the library lists the file at [location]: opened on its own, or found in a watched folder. */
  knowsLocation(location: string): boolean {
    return (
      this.#all('SELECT 1 AS x FROM opened_files WHERE location = ?', location)[0] !== undefined ||
      this.#all('SELECT 1 AS x FROM folder_files WHERE location = ?', location)[0] !== undefined
    );
  }

  // --- what was read from files ---

  #details(row: Row): FileDetails {
    return {
      location: text(row.location),
      size: maybeNum(row.size),
      stamp: maybeNum(row.stamp),
      pageCount: maybeNum(row.page_count),
      fingerprint: maybeText(row.fingerprint),
      coverPath: maybeText(row.cover_path),
      comicInfo: readSavedComicInfo(maybeText(row.comic_info)),
      comicInfoRead: row.comic_info !== null && row.comic_info !== undefined,
    };
  }

  details(location: string): FileDetails | null {
    const row = this.#all('SELECT * FROM file_details WHERE location = ?', location)[0];
    return row ? this.#details(row) : null;
  }

  /** Every file's details, by location. */
  allDetails(): Map<string, FileDetails> {
    return new Map(this.#all('SELECT * FROM file_details').map((row) => [text(row.location), this.#details(row)]));
  }

  saveDetails(details: FileDetails): void {
    this.#run(
      'INSERT OR REPLACE INTO file_details (location, size, stamp, page_count, fingerprint, cover_path, comic_info) VALUES (?, ?, ?, ?, ?, ?, ?)',
      details.location,
      details.size,
      details.stamp,
      details.pageCount,
      details.fingerprint,
      details.coverPath,
      details.comicInfoRead === false ? null : savedComicInfo(details.comicInfo ?? null),
    );
  }

  // --- watched folders and what they held ---

  /** Oldest first. */
  folders(): AddedFolder[] {
    return this.#all('SELECT * FROM folders ORDER BY added_at, rowid').map((row) => ({
      tree: text(row.tree),
      name: text(row.name),
      addedAt: num(row.added_at),
    }));
  }

  /** Adds the folder. One already added is left as it was. */
  addFolder(folder: AddedFolder): void {
    this.#run('INSERT OR IGNORE INTO folders (tree, name, added_at) VALUES (?, ?, ?)', folder.tree, folder.name, folder.addedAt);
  }

  /** Forgets the folder, its listing and what was read from its files. Saved places are kept. */
  removeFolder(tree: string): void {
    this.#transaction(() => {
      this.#run(
        `DELETE FROM file_details WHERE location IN (SELECT location FROM folder_files WHERE tree = ?)
           AND location NOT IN (SELECT location FROM opened_files)`,
        tree,
      );
      this.#run('DELETE FROM folder_files WHERE tree = ?', tree);
      this.#run('DELETE FROM folders WHERE tree = ?', tree);
    });
  }

  #found(row: Row): FoundFile {
    return { location: text(row.location), name: text(row.name), path: text(row.path), size: num(row.size), modified: num(row.modified) };
  }

  /** The comics last listed in a folder, in no particular order. */
  folderFiles(tree: string): FoundFile[] {
    return this.#all('SELECT * FROM folder_files WHERE tree = ?', tree).map((row) => this.#found(row));
  }

  /** Every listed comic with the folder it is in. */
  allFolderFiles(): { tree: string; file: FoundFile }[] {
    return this.#all('SELECT * FROM folder_files').map((row) => ({ tree: text(row.tree), file: this.#found(row) }));
  }

  /**
   * Keeps a folder's new listing in place of its last. Ignored if the folder is no longer added. What was read from
   * files that are no longer listed is dropped, unless they were opened on their own; saved places stay.
   */
  replaceFolderFiles(tree: string, files: FoundFile[]): void {
    this.#transaction(() => {
      if (!this.#all('SELECT 1 AS x FROM folders WHERE tree = ?', tree)[0]) return;
      this.#run('DELETE FROM folder_files WHERE tree = ?', tree);
      const insert = this.#db.prepare('INSERT OR REPLACE INTO folder_files (location, tree, name, path, size, modified) VALUES (?, ?, ?, ?, ?, ?)');
      for (const f of files) insert.run(f.location, tree, f.name, f.path, f.size, f.modified);
      this.#run(
        `DELETE FROM file_details WHERE location NOT IN (SELECT location FROM folder_files)
           AND location NOT IN (SELECT location FROM opened_files)`,
      );
    });
  }
}
