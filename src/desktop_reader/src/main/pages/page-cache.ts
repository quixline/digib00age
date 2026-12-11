// A small memory of pages already read, so turning back is instant and the next
// pages are ready before they are asked for. Shared by the server and local sources.
import { ShownError } from '../../../../electron_shared/server-request.ts';

/** One page: its picture bytes and what kind of picture it is (for example image/jpeg). */
export interface PageData {
  readonly bytes: Uint8Array;
  readonly type: string;
}

/** A page that can't be given, with the HTTP status the window should see. Its message is fit to show as it is. */
export class PageError extends ShownError {
  readonly status: number;

  constructor(status: number, message: string) {
    super(message);
    this.name = 'PageError';
    this.status = status;
  }
}

/** The most memory the remembered pages may use. A few pages of a large scan; older ones go first. */
export const CACHE_BUDGET = 48 * 1024 * 1024;

export class PageCache {
  readonly #budget: number;
  // Oldest first: a page read again moves to the end.
  readonly #done = new Map<string, PageData>();
  readonly #pending = new Map<string, Promise<PageData>>();
  #used = 0;

  constructor(budget = CACHE_BUDGET) {
    this.#budget = budget;
  }

  /** The page under [key]: remembered, already being read, or read now by [load]. A failed read is not remembered. */
  get(key: string, load: () => Promise<PageData>): Promise<PageData> {
    const kept = this.#done.get(key);
    if (kept) {
      this.#done.delete(key);
      this.#done.set(key, kept);
      return Promise.resolve(kept);
    }
    const running = this.#pending.get(key);
    if (running) return running;
    const started: Promise<PageData> = load().then(
      (page) => {
        // Forgotten while it was being read: the caller still gets the page, but it isn't kept.
        if (this.#pending.get(key) === started) {
          this.#pending.delete(key);
          this.#keep(key, page);
        }
        return page;
      },
      (error: unknown) => {
        if (this.#pending.get(key) === started) this.#pending.delete(key);
        throw error;
      },
    );
    this.#pending.set(key, started);
    return started;
  }

  /** Reads the page under [key] in the background, so a later [get] has it. A failure is dropped; [get] will meet it again. */
  prefetch(key: string, load: () => Promise<PageData>): void {
    this.get(key, load).catch(() => {});
  }

  /** Forgets every page whose key starts with [prefix], remembered or still being read. */
  forget(prefix: string): void {
    for (const key of [...this.#done.keys()]) {
      if (key.startsWith(prefix)) this.#drop(key);
    }
    for (const key of [...this.#pending.keys()]) {
      if (key.startsWith(prefix)) this.#pending.delete(key);
    }
  }

  /** How many bytes of pages are remembered. */
  get size(): number {
    return this.#used;
  }

  #keep(key: string, page: PageData): void {
    if (page.bytes.length > this.#budget) return;
    this.#drop(key);
    this.#done.set(key, page);
    this.#used += page.bytes.length;
    for (const oldest of [...this.#done.keys()]) {
      if (this.#used <= this.#budget) break;
      this.#drop(oldest);
    }
  }

  #drop(key: string): void {
    const page = this.#done.get(key);
    if (!page) return;
    this.#done.delete(key);
    this.#used -= page.bytes.length;
  }
}
