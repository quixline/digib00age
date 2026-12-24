// Tells the server which page of a streamed comic is being read (POST /api/progress/{id}).
//
// A page turn is sent soon after it, the latest page winning if several come quickly (scrolling
// through a long comic would otherwise be a post a page). The last page is sent at once, since it
// marks the issue read. What the server didn't take is kept, one entry per issue with the latest
// page, saved on disk, and tried again on the next page turn, every minute, when the app starts
// and when it closes. Progress is a place in a comic, so the newest is the only one worth keeping.
import { serverRequest } from '../../../../electron_shared/server-request.ts';
import { createJsonFile } from '../../../../electron_shared/json-file.ts';
import type { JsonFile } from '../../../../electron_shared/json-file.ts';
import { log } from '../../../../electron_shared/error-log.ts';

/** One place waiting to be sent. */
export interface Waiting {
  /** The server it belongs to: an issue number means nothing on another one. */
  server: string;
  issue: number;
  /** Counting from 0. */
  page: number;
  /** Whether it is the last page, which marks the issue read. */
  read: boolean;
}

export interface ProgressOptions {
  /** The saved server as its origin, or null if none is set. */
  getServer(): string | null;
  /** Where the unsent places are kept between runs. */
  file: string;
  /** Gone offline from Settings (v2.18 Item 5): nothing is sent, and what waits is kept for when the app goes back online. */
  isOffline?(): boolean;
  /** How long a page turn waits for the next before it is sent. */
  settleMs?: number;
  /** How often unsent places are tried again. */
  retryMs?: number;
  /** How long one post may take. */
  timeoutMs?: number;
}

/** The file holds an object, so it can be told from a damaged one. */
interface Saved {
  waiting: Waiting[];
}

function fromData(data: Record<string, unknown> | null): Saved {
  const list = Array.isArray(data?.waiting) ? data.waiting : [];
  const kept = new Map<string, Waiting>();
  for (const item of list) {
    const entry = item as Partial<Waiting> | null;
    if (
      entry &&
      typeof entry.server === 'string' &&
      Number.isSafeInteger(entry.issue) &&
      Number.isSafeInteger(entry.page) &&
      entry.page! >= 0 &&
      typeof entry.read === 'boolean'
    ) {
      kept.set(`${entry.server}|${entry.issue}`, { server: entry.server, issue: entry.issue!, page: entry.page!, read: entry.read });
    }
  }
  return { waiting: [...kept.values()] };
}

export class ProgressReporter {
  readonly #options: Required<Omit<ProgressOptions, 'isOffline'>>;
  readonly #isOffline: () => boolean;
  readonly #store: JsonFile<Saved>;
  readonly #waiting = new Map<string, Waiting>();
  readonly #settling = new Set<string>();
  #timer: ReturnType<typeof setTimeout> | null = null;
  #retry: ReturnType<typeof setInterval> | null = null;
  #draining: Promise<void> | null = null;
  #again = false;
  #saved = '[]';

  constructor(options: ProgressOptions) {
    this.#options = { settleMs: 600, retryMs: 60_000, timeoutMs: 10_000, ...options };
    this.#isOffline = options.isOffline ?? (() => false);
    this.#store = createJsonFile<Saved>(options.file, fromData);
  }

  /** Loads what was left unsent last time, tries it, and keeps trying every so often. */
  start(): void {
    for (const entry of this.#store.read().waiting) this.#waiting.set(key(entry), entry);
    this.#saved = JSON.stringify([...this.#waiting.values()]);
    this.#retry = setInterval(() => {
      if (this.#waiting.size > 0) void this.#drain();
    }, this.#options.retryMs);
    // The timer alone must not keep the app running.
    this.#retry.unref?.();
    if (this.#waiting.size > 0) void this.#drain();
  }

  /** Page [page] (counting from 0) of [issue], a comic of [pageCount] pages, is being read. */
  report(issue: number, page: number, pageCount: number): void {
    const server = this.#options.getServer();
    if (!server || !Number.isSafeInteger(issue) || issue < 1 || !Number.isSafeInteger(page) || page < 0) return;
    const entry: Waiting = { server, issue, page, read: pageCount > 0 && page >= pageCount - 1 };
    this.#waiting.set(key(entry), entry);
    if (this.#timer) clearTimeout(this.#timer);
    this.#timer = null;
    if (entry.read) {
      void this.#drain();
      return;
    }
    this.#settling.add(key(entry));
    this.#timer = setTimeout(() => {
      this.#timer = null;
      this.#settling.clear();
      void this.#drain();
    }, this.#options.settleMs);
  }

  /** Sends what is waiting now, for when the reader is left. Gives up after [ms] and keeps the rest for next time. */
  async flush(ms = 3000): Promise<void> {
    if (this.#timer) clearTimeout(this.#timer);
    this.#timer = null;
    this.#settling.clear();
    if (this.#waiting.size > 0) {
      await Promise.race([this.#drain(), new Promise<void>((resolve) => setTimeout(resolve, ms).unref?.())]);
    }
    this.#save();
  }

  /** Flushes, and stops the retries. */
  async stop(ms = 3000): Promise<void> {
    if (this.#retry) clearInterval(this.#retry);
    this.#retry = null;
    await this.flush(ms);
  }

  /** What is waiting, oldest first. */
  get waiting(): Waiting[] {
    return [...this.#waiting.values()];
  }

  // One pass at a time; a call made during one gets a further pass when it ends.
  #drain(): Promise<void> {
    this.#again = true;
    return (this.#draining ??= (async () => {
      try {
        while (this.#again) {
          this.#again = false;
          if (!(await this.#sendAll())) break;
        }
      } finally {
        this.#draining = null;
        this.#save();
      }
    })());
  }

  /** Sends everything waiting. False if the server couldn't be reached, which ends the pass. */
  async #sendAll(): Promise<boolean> {
    // Offline, everything waits: it isn't dropped.
    if (this.#isOffline()) return false;
    const server = this.#options.getServer();
    for (const [entryKey, entry] of [...this.#waiting]) {
      // A place on a server that is no longer the saved one can't be sent anywhere.
      if (entry.server !== server) {
        this.#waiting.delete(entryKey);
        continue;
      }
      // A page turn still settling is left until it has.
      if (this.#settling.has(entryKey)) continue;
      try {
        await serverRequest(entry.server, `/api/progress/${entry.issue}`, AbortSignal.timeout(this.#options.timeoutMs), 'The server has no such comic.', {
          method: 'POST',
          json: entry.read ? { current_page: entry.page, status: 'read' } : { current_page: entry.page },
        });
      } catch (error) {
        const status = (error as { status?: number }).status;
        // A comic the server no longer has, or a request it won't take, is not worth sending again. Anything else is.
        if (status !== undefined && status >= 400 && status < 500 && status !== 408 && status !== 429) {
          log.warn('progress', `The server refused the page for issue ${entry.issue} (status ${status}); it is dropped`, error);
          if (this.#waiting.get(entryKey) === entry) this.#waiting.delete(entryKey);
          continue;
        }
        log.warn('progress', `Couldn't send the page for issue ${entry.issue}; it is kept to try again`, error);
        return false;
      }
      // Sent, unless a later page turn replaced it meanwhile.
      if (this.#waiting.get(entryKey) === entry) this.#waiting.delete(entryKey);
      else this.#again = true;
    }
    return true;
  }

  // The unsent places are kept on disk only when they have changed.
  #save(): void {
    const now = JSON.stringify([...this.#waiting.values()]);
    if (now === this.#saved) return;
    try {
      this.#store.write({ waiting: [...this.#waiting.values()] });
      this.#saved = now;
    } catch (error) {
      // Not worth stopping a read for; it will be tried again at the next save.
      log.warn('progress', "Couldn't keep the unsent pages on disk", error);
    }
  }
}

const key = (entry: Waiting) => `${entry.server}|${entry.issue}`;
