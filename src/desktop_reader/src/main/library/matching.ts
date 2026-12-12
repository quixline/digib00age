// Asking the server which of the comics on this PC are its own, and keeping what it says (v2.12 Item 7). The answers live in
// the device store, so the page can show them at once and offline; this only fills them in. Ported from match_service.dart,
// less the downloads (the desktop app has none) and the links and places, which are the next step's.
import type { ServerComic } from '../../shared/types.ts';
import { askMatch, MATCH_BATCH } from '../server/match.ts';
import type { MatchReply } from '../server/match.ts';
import type { DeviceStore } from './device-store.ts';

export interface MatchingOptions {
  store: DeviceStore;
  /** The saved server as its origin, or null if none is set. */
  getServer(): string | null;
  /** The fingerprints of the comics listed that can be asked about (readable, there, with pages). Repeats are fine. */
  listed(): string[];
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
  readonly #listed: () => string[];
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

  constructor(options: MatchingOptions) {
    this.#store = options.store;
    this.#getServer = options.getServer;
    this.#listed = options.listed;
    this.#onChanged = options.onChanged;
    this.#ask = options.ask ?? ((server, fingerprints) => askMatch(server, fingerprints));
    this.#retryMs = options.retryMs ?? 30_000;
    this.#now = options.now ?? Date.now;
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
      if (server === null) return { changed, carryOn: false };
      const saved = this.#store.matchAnswers();
      // Two copies of a comic share a fingerprint, so each is asked once.
      const listed = [...new Set(this.#listed())];
      const wanted = all ? listed : listed.filter((fingerprint) => !saved.has(fingerprint));
      if (all) this.#lastAll = this.#now();
      let incomplete = false;
      for (let at = 0; at < wanted.length; at += MATCH_BATCH) {
        const batch = wanted.slice(at, at + MATCH_BATCH);
        let reply: MatchReply | null;
        try {
          reply = await this.#ask(server, batch);
        } catch {
          // A pass asked for since the address changed is still worth making.
          return { changed, carryOn: this.#getServer() !== server };
        }
        // An answer from the old server says nothing about the new one.
        if (this.#getServer() !== server) return { changed, carryOn: true };
        if (!reply) return { changed, carryOn: false };
        if (!reply.complete) incomplete = true;
        changed = this.#keep(reply, batch) || changed;
      }
      if (incomplete) this.#retrySoon();
      return { changed, carryOn: true };
    } catch {
      return { changed, carryOn: false };
    }
  }

  // Saves one reply. True if it changed anything.
  #keep(reply: MatchReply, asked: readonly string[]): boolean {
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
    return changed;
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
