// Asking the server which of the comics on this PC are its own, and keeping what it says (v2.12 Item 7). The answers live in
// the device store, so the page can show them at once and offline; this only fills them in. A comic the server has is linked
// to its issue, and the place in it is kept in step both ways (the sending is `progress/sync-queue.ts`'s). Ported from
// match_service.dart, less the downloads, which the desktop app doesn't have.
import { log } from '../../../../electron_shared/error-log.ts';
import type { ReadStatus, ServerComic } from '../../shared/types.ts';
import { askMatch, MATCH_BATCH } from '../server/match.ts';
import type { MatchReply } from '../server/match.ts';
import type { Confirmation, QueuedPlace, ServerPlace } from '../progress/sync-queue.ts';
import type { DeviceComic, DeviceStore } from './device-store.ts';

/** A comic that can be asked about, with what is needed to keep a place for it. */
export interface ListedComic {
  fingerprint: string;
  name: string;
  location: string;
  pageCount: number;
}

/** How long a "yes, that file is still that issue" holds before the server is asked again. */
export const CONFIRMED_FOR_MS = 60_000;

export interface MatchingOptions {
  store: DeviceStore;
  /** The saved server as its origin, or null if none is set. */
  getServer(): string | null;
  /** Gone offline from Settings (v2.18 Item 5): the server isn't asked, and the answers kept stay. */
  isOffline?(): boolean;
  /** The comics listed that can be asked about (readable, there, with pages). Two copies of one comic are fine. */
  listed(): ListedComic[];
  /** Whether a place for this file is waiting to be sent to the server. */
  hasWaiting(fingerprint: string): boolean;
  /** Puts this place of a file linked to [issue] in the queue to be sent. */
  queuePlace(comic: DeviceComic, issue: number): void;
  /** The link to [issue] is broken: nothing waiting for it is to be sent. */
  dropWaiting(server: string, issue: number): void;
  /** Told when what is saved changed, so the page can ask for the list again. */
  onChanged(): void;
  /** Asks the server; the app uses `askMatch`, tests pass their own. Null: the server has no matching. */
  ask?: (server: string, fingerprints: readonly string[]) => Promise<MatchReply | null>;
  /** How long to wait before asking again after the server said it hasn't fingerprinted everything. Zero or less: never. */
  retryMs?: number;
  now?: () => number;
}

/** What the server said, as it is saved. */
export const parseSavedComic = (json: string): ServerComic | null => {
  try {
    const data = JSON.parse(json) as ServerComic;
    return typeof data?.issueId === 'number' ? data : null;
  } catch {
    return null;
  }
};

export class MatchService {
  readonly #store: DeviceStore;
  readonly #getServer: () => string | null;
  readonly #isOffline: () => boolean;
  readonly #listed: () => ListedComic[];
  readonly #hasWaiting: MatchingOptions['hasWaiting'];
  readonly #queuePlace: MatchingOptions['queuePlace'];
  readonly #dropWaiting: MatchingOptions['dropWaiting'];
  // When the server last said a file is an issue, so a place isn't sent on an answer older than a minute.
  readonly #confirmed = new Map<string, { issue: number; at: number }>();
  readonly #onChanged: () => void;
  readonly #ask: NonNullable<MatchingOptions['ask']>;
  readonly #retryMs: number;
  readonly #now: () => number;
  // One check runs at a time: a call made while one is running gets the same result, and a further pass is made for it.
  #running: Promise<boolean> | null = null;
  // The pass still to be made: null if none, true for everything.
  #waiting: boolean | null = null;
  #retry: ReturnType<typeof setTimeout> | null = null;
  #lastAll = 0;
  // The server couldn't be reached at the last try: what it said before may be out of date.
  #unreachable = false;
  #listedNow = new Map<string, ListedComic>();
  // When the place in a file was last turned on this PC: an answer from before that says nothing about the place now.
  readonly #turned = new Map<string, number>();

  constructor(options: MatchingOptions) {
    this.#store = options.store;
    this.#getServer = options.getServer;
    this.#isOffline = options.isOffline ?? (() => false);
    this.#listed = options.listed;
    this.#hasWaiting = options.hasWaiting;
    this.#queuePlace = options.queuePlace;
    this.#dropWaiting = options.dropWaiting;
    this.#onChanged = options.onChanged;
    this.#ask = options.ask ?? ((server, fingerprints) => askMatch(server, fingerprints));
    this.#retryMs = options.retryMs ?? 30_000;
    this.#now = options.now ?? Date.now;
  }

  /**
   * Asks about one file now, linked or not, and settles its place, so that it can be opened where the server has it. Its place
   * is already saved on this PC. Never throws.
   */
  async refresh(comic: ListedComic): Promise<void> {
    try {
      const server = this.#getServer();
      let changed = this.#forgetIfServerChanged(server);
      if (server !== null && !this.#isOffline()) {
        const askedAt = this.#now();
        const reply = await this.#ask(server, [comic.fingerprint]);
        if (this.#getServer() !== server) return;
        changed = this.#setUnreachable(false) || changed;
        if (reply) changed = this.#keep(server, reply, [comic.fingerprint], askedAt) || changed;
      }
      if (changed) this.#onChanged();
    } catch {
      if (this.#setUnreachable(true)) this.#onChanged();
    }
  }

  /** Asks about every listed comic. True if what is saved changed. Never throws. */
  checkAll(): Promise<boolean> {
    return this.#check(true);
  }

  /** Asks about those with no answer yet. True if what is saved changed. Never throws. */
  checkNew(): Promise<boolean> {
    return this.#check(false);
  }

  /** As [checkAll], unless everything was asked about within [ms]: coming back to the window shouldn't ask again each time. */
  checkAllIfStale(ms: number): Promise<boolean> {
    return this.#now() - this.#lastAll < ms ? this.checkNew() : this.checkAll();
  }

  /** The server couldn't be reached at the last try, so the answers kept may be out of date. */
  get unreachable(): boolean {
    return this.#unreachable;
  }

  // True if that changed what the page shows.
  #setUnreachable(value: boolean): boolean {
    if (this.#unreachable === value) return false;
    this.#unreachable = value;
    if (value) log.warn('server', "The server stopped answering the questions about this PC's comics");
    else log.info('server', 'The server answers again');
    return true;
  }

  stop(): void {
    if (this.#retry) clearTimeout(this.#retry);
    this.#retry = null;
  }

  #check(all: boolean): Promise<boolean> {
    this.#waiting = all || (this.#waiting ?? false);
    return (this.#running ??= this.#drain());
  }

  async #drain(): Promise<boolean> {
    let changed = false;
    try {
      while (this.#waiting !== null) {
        const all = this.#waiting;
        this.#waiting = null;
        const pass = await this.#pass(all);
        changed ||= pass.changed;
        // No server, or one that didn't answer: the next trigger tries again.
        if (!pass.carryOn) break;
      }
    } finally {
      this.#waiting = null;
      this.#running = null;
    }
    if (changed) this.#onChanged();
    return changed;
  }

  /** Answers saved for another server say nothing about this one (a rebuilt server can give the same ids to other comics). */
  #forgetIfServerChanged(server: string | null): boolean {
    if (this.#store.matchServer() === server) return false;
    const had = this.#store.matchAnswers().size > 0;
    this.#store.forgetMatches();
    this.#store.setMatchServer(server);
    return had;
  }

  async #pass(all: boolean): Promise<{ changed: boolean; carryOn: boolean }> {
    let changed = false;
    try {
      const server = this.#getServer();
      changed = this.#forgetIfServerChanged(server);
      if (server === null) return { changed: this.#setUnreachable(false) || changed, carryOn: false };
      if (this.#isOffline()) return { changed, carryOn: false };
      const saved = this.#store.matchAnswers();
      // Two copies of a comic share a fingerprint, so each is asked once.
      const byPrint = new Map<string, ListedComic>();
      for (const comic of this.#listed()) if (!byPrint.has(comic.fingerprint)) byPrint.set(comic.fingerprint, comic);
      // A place saved for a comic that isn't listed (a Reader Launcher download) has to reach the server too, so it is asked
      // about until it has an answer (BUG-087).
      for (const comic of this.#store.allComics().values()) {
        if (comic.lastReadAt && comic.pageCount && !saved.has(comic.fingerprint) && !byPrint.has(comic.fingerprint)) byPrint.set(comic.fingerprint, comic);
      }
      this.#listedNow = byPrint;
      const wanted = [...byPrint.keys()].filter((fingerprint) => all || !saved.has(fingerprint));
      if (all) this.#lastAll = this.#now();
      let incomplete = false;
      for (let at = 0; at < wanted.length; at += MATCH_BATCH) {
        const batch = wanted.slice(at, at + MATCH_BATCH);
        let reply: MatchReply | null;
        const askedAt = this.#now();
        try {
          reply = await this.#ask(server, batch);
        } catch (error) {
          log.warn('server', "Couldn't ask the server which of this PC's comics it has", error);
          if (this.#getServer() === server) changed = this.#setUnreachable(true) || changed;
          // A pass asked for since the address changed is still worth making.
          return { changed, carryOn: this.#getServer() !== server };
        }
        // An answer from the old server says nothing about the new one.
        if (this.#getServer() !== server) return { changed, carryOn: true };
        changed = this.#setUnreachable(false) || changed;
        if (!reply) return { changed, carryOn: false };
        if (!reply.complete) incomplete = true;
        changed = this.#keep(server, reply, batch, askedAt) || changed;
      }
      if (incomplete) this.#retrySoon();
      return { changed, carryOn: true };
    } catch (error) {
      log.error('server', 'A check of this PC\'s comics against the server failed', error);
      return { changed, carryOn: false };
    }
  }

  // Saves one reply, then deals with the places of the comics it names. True if it changed anything.
  #keep(server: string, reply: MatchReply, asked: readonly string[], askedAt: number): boolean {
    const answers = new Map<string, number | null>();
    const unanswered: string[] = [];
    for (const fingerprint of asked) {
      const id = reply.files.get(fingerprint);
      if (id !== undefined) answers.set(fingerprint, id);
      // A file with no match is not in the library, but only if the server has looked at every comic; otherwise it may be one it hasn't reached.
      else if (reply.complete) answers.set(fingerprint, null);
      else unanswered.push(fingerprint);
    }
    const wanted = new Set(answers.values());
    const issues = new Map<number, string>();
    for (const issue of reply.issues) if (wanted.has(issue.issueId)) issues.set(issue.issueId, JSON.stringify(issue));

    const savedAnswers = this.#store.matchAnswers();
    const savedIssues = this.#store.serverIssues();
    const changed =
      unanswered.some((fingerprint) => savedAnswers.has(fingerprint)) ||
      [...answers].some(([fingerprint, id]) => !savedAnswers.has(fingerprint) || savedAnswers.get(fingerprint) !== id) ||
      [...issues].some(([id, json]) => savedIssues.get(id) !== json);
    if (changed) this.#store.saveMatches(answers, unanswered, issues);
    // What each of these issues said, and when: the details panel says "As of". Not a change in itself.
    if (issues.size > 0) this.#store.markChecked(issues.keys(), this.#now());

    const byId = new Map(reply.issues.map((issue) => [issue.issueId, issue]));
    let moved = false;
    for (const fingerprint of asked) {
      const before = savedAnswers.get(fingerprint);
      const id = answers.get(fingerprint) ?? null;
      const issue = id === null ? undefined : byId.get(id);
      // A link that is gone or is now another issue: what was waiting for it must not be sent.
      if (typeof before === 'number' && before !== id) {
        this.#dropWaiting(server, before);
        this.#confirmed.delete(fingerprint);
      }
      if (id === null || !issue) continue;
      this.#confirmed.set(fingerprint, { issue: id, at: this.#now() });
      moved = this.#settlePlace(fingerprint, issue, before !== id, askedAt) || moved;
    }
    return changed || moved;
  }

  /**
   * Which place a comic has once it is linked to [issue]. Newly linked, and read on this PC: the place on this PC is sent with the time it
   * was read, so the newest reading wins. Otherwise the server's place is taken, unless the PC holds one that hasn't been sent.
   * True if the place on this PC changed.
   */
  #settlePlace(fingerprint: string, issue: ServerComic, newlyLinked: boolean, askedAt: number): boolean {
    const held = this.#store.findComic(fingerprint);
    if (newlyLinked && held?.lastReadAt) {
      this.#queuePlace(held, issue.issueId);
      return false;
    }
    // A page turned since the question was asked (and sent since) is newer than the answer.
    if (this.#hasWaiting(fingerprint) || (this.#turned.get(fingerprint) ?? 0) >= askedAt) return false;
    return this.#takePlace(fingerprint, { page: issue.currentPage, status: issue.readStatus, lastReadAt: issue.lastReadAt });
  }

  // Keeps the server's place for a comic on this PC. True if it differs from what was held.
  #takePlace(fingerprint: string, place: ServerPlace): boolean {
    const held = this.#store.findComic(fingerprint);
    const info = this.#listedNow.get(fingerprint);
    const pageCount = held?.pageCount ?? info?.pageCount ?? 0;
    const page = pageCount > 0 ? Math.min(Math.max(place.page, 0), pageCount - 1) : Math.max(place.page, 0);
    if (!held) {
      // Never read anywhere, or nothing to say which file it is: there is no place to keep.
      if (!info || (place.status === 'unread' && page === 0)) return false;
      this.#store.saveComic({ fingerprint, name: info.name, location: info.location, pageCount: info.pageCount, currentPage: page, status: place.status, lastReadAt: place.lastReadAt });
      return true;
    }
    if (held.currentPage === page && held.status === place.status) return false;
    this.#store.saveComic({ ...held, currentPage: page, status: place.status as ReadStatus, lastReadAt: place.lastReadAt ?? held.lastReadAt });
    return true;
  }

  /** A page was turned (or the comic marked) in this file on this PC just now. */
  placeTurned(fingerprint: string): void {
    this.#turned.set(fingerprint, this.#now());
  }

  /** The server kept its own, newer place when a place was sent: this PC takes it. */
  adoptServerPlace(place: QueuedPlace, kept: ServerPlace): void {
    if (this.#takePlace(place.fingerprint, kept)) this.#onChanged();
  }

  /** The server has no such issue: the link is broken, and the file is asked about afresh next time. */
  breakLink(place: QueuedPlace): void {
    this.#confirmed.delete(place.fingerprint);
    this.#store.saveMatches(new Map(), [place.fingerprint], new Map());
    this.#onChanged();
  }

  /**
   * Whether a file is still the issue its place is about to be sent to: yes if the server said so within the last minute, otherwise it
   * is asked. 'no' is the file no longer being that issue (the link is broken); 'unknown' is the server not being able to say.
   */
  async confirm(place: QueuedPlace): Promise<Confirmation> {
    const sure = this.#confirmed.get(place.fingerprint);
    if (sure && sure.issue === place.issue && this.#now() - sure.at < CONFIRMED_FOR_MS) return 'yes';
    if (this.#isOffline()) return 'unknown';
    let reply: MatchReply | null;
    const askedAt = this.#now();
    try {
      reply = await this.#ask(place.server, [place.fingerprint]);
    } catch {
      if (this.#getServer() === place.server && this.#setUnreachable(true)) this.#onChanged();
      return 'unknown';
    }
    if (this.#getServer() !== place.server || !reply) return 'unknown';
    const id = reply.files.get(place.fingerprint);
    if (id === place.issue) {
      this.#confirmed.set(place.fingerprint, { issue: id, at: this.#now() });
      return 'yes';
    }
    // The server may just not have looked at this file yet.
    if (id === undefined && !reply.complete) return 'unknown';
    if (this.#keep(place.server, reply, [place.fingerprint], askedAt)) this.#onChanged();
    return 'no';
  }

  // The server is still working through its comics: look again in a little while.
  #retrySoon(): void {
    if (this.#retryMs <= 0 || this.#retry) return;
    this.#retry = setTimeout(() => {
      this.#retry = null;
      void this.checkNew();
    }, this.#retryMs);
    this.#retry.unref?.();
  }
}
