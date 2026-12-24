// Sends the places read in comics on this PC that the server has (POST /api/sync/progress, v2.12 Item 7). Each page turn is
// saved on the device first and queued here; the queue keeps one place per issue (the latest) on disk until the server has it.
// Last write wins by the time the page was turned, as the server decides, so reading on two devices keeps the newest place.
//
// Progress must never reach another comic: before anything is sent for a file, the server is asked (within the last minute) that
// the file's fingerprint still belongs to that issue. Ported from the mobile app's sync rules (SPEC.md §19, "Reading and progress
// for matched files"), less the downloads, which the desktop app doesn't have.
import { readJson, serverRequest } from '../../../../electron_shared/server-request.ts';
import { createJsonFile } from '../../../../electron_shared/json-file.ts';
import type { JsonFile } from '../../../../electron_shared/json-file.ts';
import type { ReadStatus } from '../../shared/types.ts';
import { log } from '../../../../electron_shared/error-log.ts';

/** One place waiting to be sent. */
export interface QueuedPlace {
  /** The server it belongs to: an issue number means nothing on another one. */
  server: string;
  issue: number;
  /** The pages of the file this place is in, which is how the server is asked whether the file is still that issue. */
  fingerprint: string;
  /** Counting from 0. */
  page: number;
  status: ReadStatus;
  /** When the page was turned (ISO, UTC). The server keeps the newer place. */
  updatedAt: string;
}

/** What the server kept when its own place was newer than the one sent. */
export interface ServerPlace {
  status: ReadStatus;
  page: number;
  lastReadAt: string | null;
}

/** Whether a file still is the issue it was linked to: asked of the server, with the answer remembered for a minute. */
export type Confirmation = 'yes' | 'no' | 'unknown';

export interface SyncQueueOptions {
  /** The saved server as its origin, or null if none is set. */
  getServer(): string | null;
  /** Where the unsent places are kept between runs. */
  file: string;
  /** Gone offline from Settings (v2.18 Item 5): nothing is sent, and what waits is kept for when the app goes back online. */
  isOffline?(): boolean;
  /** Is [place]'s file still the issue? 'no' drops the place (the link is broken); 'unknown' keeps it for later. */
  confirm(place: QueuedPlace): Promise<Confirmation>;
  /** The server kept its own, newer place. */
  onServerKept?(place: QueuedPlace, kept: ServerPlace): void;
  /** The server has no such issue. */
  onNotFound?(place: QueuedPlace): void;
  /** How long a page turn waits for the next before it is sent. */
  settleMs?: number;
  /** How often unsent places are tried again. */
  retryMs?: number;
  /** How long one request may take. */
  timeoutMs?: number;
}

interface Saved {
  waiting: QueuedPlace[];
}

const STATUSES: readonly string[] = ['unread', 'reading', 'read'];
const BATCH = 100;

function fromData(data: Record<string, unknown> | null): Saved {
  const list = Array.isArray(data?.waiting) ? data.waiting : [];
  const kept = new Map<string, QueuedPlace>();
  for (const item of list) {
    const e = item as Partial<QueuedPlace> | null;
    if (
      e &&
      typeof e.server === 'string' &&
      Number.isSafeInteger(e.issue) &&
      e.issue! > 0 &&
      typeof e.fingerprint === 'string' &&
      Number.isSafeInteger(e.page) &&
      e.page! >= 0 &&
      typeof e.status === 'string' &&
      STATUSES.includes(e.status) &&
      typeof e.updatedAt === 'string' &&
      !Number.isNaN(Date.parse(e.updatedAt))
    ) {
      kept.set(`${e.server}|${e.issue}`, e as QueuedPlace);
    }
  }
  return { waiting: [...kept.values()] };
}

const key = (place: Pick<QueuedPlace, 'server' | 'issue'>) => `${place.server}|${place.issue}`;
const isStatus = (value: unknown): value is ReadStatus => typeof value === 'string' && STATUSES.includes(value);

export class SyncQueue {
  readonly #options: Required<Omit<SyncQueueOptions, 'onServerKept' | 'onNotFound' | 'isOffline'>> & Pick<SyncQueueOptions, 'onServerKept' | 'onNotFound'>;
  readonly #isOffline: () => boolean;
  readonly #store: JsonFile<Saved>;
  readonly #waiting = new Map<string, QueuedPlace>();
  readonly #settling = new Set<string>();
  #timer: ReturnType<typeof setTimeout> | null = null;
  #retry: ReturnType<typeof setInterval> | null = null;
  #draining: Promise<void> | null = null;
  #again = false;
  #saved = '[]';

  constructor(options: SyncQueueOptions) {
    this.#options = { settleMs: 600, retryMs: 60_000, timeoutMs: 10_000, ...options };
    this.#isOffline = options.isOffline ?? (() => false);
    this.#store = createJsonFile<Saved>(options.file, fromData);
  }

  /** Loads what was left unsent last time, tries it, and keeps trying every so often. */
  start(): void {
    for (const place of this.#store.read().waiting) this.#waiting.set(key(place), place);
    this.#saved = JSON.stringify([...this.#waiting.values()]);
    this.#retry = setInterval(() => {
      if (this.#waiting.size > 0) void this.#drain();
    }, this.#options.retryMs);
    // The timer alone must not keep the app running.
    this.#retry.unref?.();
    if (this.#waiting.size > 0) void this.#drain();
  }

  /**
   * Keeps [place] as the one to send for its issue. A page turn waits a moment for the next; the last page and a mark as read or
   * unread ([at once]) go straight away.
   */
  queue(place: QueuedPlace, atOnce = false): void {
    this.#waiting.set(key(place), place);
    this.#save();
    if (atOnce) {
      this.#settling.delete(key(place));
      void this.#drain();
      return;
    }
    if (this.#timer) clearTimeout(this.#timer);
    this.#settling.add(key(place));
    this.#timer = setTimeout(() => {
      this.#timer = null;
      this.#settling.clear();
      void this.#drain();
    }, this.#options.settleMs);
  }

  /** Whether a place for this file is waiting to be sent: the device holds something the server hasn't. */
  hasWaiting(fingerprint: string): boolean {
    for (const place of this.#waiting.values()) if (place.fingerprint === fingerprint) return true;
    return false;
  }

  /** Drops what is waiting for [issue] of [server] (its link is broken). */
  drop(server: string, issue: number): void {
    if (this.#waiting.delete(key({ server, issue }))) this.#save();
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
  get waiting(): QueuedPlace[] {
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

  /** Sends everything waiting that is ready. False if the server couldn't be reached, which ends the pass. */
  async #sendAll(): Promise<boolean> {
    // Offline, everything waits: it isn't dropped, and the server isn't asked about it.
    if (this.#isOffline()) return false;
    const server = this.#options.getServer();
    const ready: QueuedPlace[] = [];
    const checked = new Map<string, Confirmation>();
    for (const place of [...this.#waiting.values()]) {
      // A place on a server that is no longer the saved one can't be sent anywhere.
      if (place.server !== server) {
        this.#remove(place);
        continue;
      }
      // A page turn still settling is left until it has.
      if (this.#settling.has(key(place))) continue;
      const known = checked.get(`${place.fingerprint}|${place.issue}`);
      const verdict = known ?? (await this.#options.confirm(place));
      checked.set(`${place.fingerprint}|${place.issue}`, verdict);
      if (verdict === 'no') {
        this.#remove(place);
        continue;
      }
      if (verdict === 'unknown') continue;
      ready.push(place);
    }
    for (let at = 0; at < ready.length; at += BATCH) {
      if (!(await this.#sendBatch(server!, ready.slice(at, at + BATCH)))) return false;
    }
    // Places held back because the server couldn't say are not a reason to stop: they are tried again next time.
    return true;
  }

  async #sendBatch(server: string, batch: QueuedPlace[]): Promise<boolean> {
    let results: unknown;
    try {
      const response = await serverRequest(server, '/api/sync/progress', AbortSignal.timeout(this.#options.timeoutMs), 'The server has no progress sync.', {
        method: 'POST',
        json: { items: batch.map((p) => ({ issue_id: p.issue, current_page: p.page, status: p.status, updated_at: p.updatedAt })) },
      });
      results = ((await readJson(response)) as { results?: unknown } | null)?.results;
    } catch (error) {
      const status = (error as { status?: number }).status;
      // A request the server won't take is not worth sending again; a server without the route may get it later, so keep the places.
      if (status !== undefined && status >= 400 && status < 500 && status !== 404 && status !== 408 && status !== 429) {
        log.warn('sync', `The server refused ${batch.length} saved place(s) (status ${status}); they are dropped`, error);
        for (const place of batch) this.#remove(place);
        return true;
      }
      log.warn('sync', `Couldn't send ${batch.length} saved place(s); they are kept to try again`, error);
      return false;
    }
    if (!Array.isArray(results)) {
      log.warn('sync', "The server's answer to saved places wasn't one this app understands; they are kept to try again");
      return false;
    }
    for (const place of batch) {
      const result = (results as Record<string, unknown>[]).find((r) => r?.issue_id === place.issue);
      if (!result) continue;
      // Sent, unless a later page turn replaced it meanwhile.
      const replaced = this.#waiting.get(key(place)) !== place;
      if (result.outcome === 'not_found') {
        if (!replaced) this.#remove(place);
        this.#options.onNotFound?.(place);
      } else if (result.outcome === 'client_applied' || result.outcome === 'server_kept') {
        if (!replaced) this.#remove(place);
        else this.#again = true;
        if (result.outcome === 'server_kept' && isStatus(result.status) && typeof result.current_page === 'number') {
          this.#options.onServerKept?.(place, {
            status: result.status,
            page: result.current_page,
            lastReadAt: typeof result.last_read_at === 'string' ? result.last_read_at : null,
          });
        }
      }
    }
    return true;
  }

  #remove(place: QueuedPlace): void {
    if (this.#waiting.get(key(place)) === place) this.#waiting.delete(key(place));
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
      log.warn('sync', "Couldn't keep the unsent places on disk", error);
    }
  }
}
