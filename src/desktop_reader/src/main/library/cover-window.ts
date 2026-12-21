// Shrinks covers in a hidden, sandboxed window (security review, 21 December 2026, finding 3). A comic's first page comes
// from a file no one may have opened, and the main process has the person's full rights and no sandbox, so it never
// decodes one: it hands the bytes to this window and keeps the PNG that comes back. A picture that crashes the window's
// process costs that one cover; the window is made again for the next. The page it loads is a data: address, which is
// not one of the app's own pages, so the IPC guard refuses anything it might send; the only way back is the port it is given.
import { BrowserWindow, MessageChannelMain } from 'electron';
import type { MessagePortMain } from 'electron';
import { log } from '../../../../electron_shared/error-log.ts';
import { MAX_UNSHRUNK_COVER_BYTES } from './covers.ts';

/** How long one cover may take before the window is thought stuck and closed. */
const COVER_TIMEOUT_MS = 20_000;
/** How long the window is kept after its last cover, so a pass over a folder doesn't make it again for every comic. */
const IDLE_MS = 30_000;
/** Covers shrunk at once; each holds a whole page's picture while it is decoded. */
const AT_ONCE = 2;

const PAGE = `data:text/html,${encodeURIComponent(
  `<!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'"><title>covers</title>`,
)}`;

interface Waiting {
  resolve(png: Uint8Array | null): void;
  timer: NodeJS.Timeout;
}

export interface CoverWindowOptions {
  /** The built preload/cover.cjs. */
  preload: string;
  /** What every window of the app is given: no new windows, no navigation. */
  lockDown(window: BrowserWindow): void;
}

export class CoverWindow {
  readonly #options: CoverWindowOptions;
  #window: BrowserWindow | null = null;
  #port: Promise<MessagePortMain | null> | null = null;
  readonly #waiting = new Map<number, Waiting>();
  readonly #queue: Array<() => void> = [];
  #running = 0;
  #next = 1;
  #idle: NodeJS.Timeout | undefined;
  #closed = false;

  constructor(options: CoverWindowOptions) {
    this.#options = options;
  }

  /** [page] as a PNG no wider than [width], or null if it isn't a picture that can be read (or the app is closing). */
  async shrink(page: Uint8Array, width: number): Promise<Uint8Array | null> {
    if (this.#closed) return null;
    if (this.#running >= AT_ONCE) await new Promise<void>((go) => this.#queue.push(go));
    this.#running++;
    clearTimeout(this.#idle);
    try {
      return await this.#send(page, width);
    } finally {
      this.#running--;
      this.#queue.shift()?.();
      if (this.#running === 0 && this.#waiting.size === 0) this.#idle = setTimeout(() => this.#reset(), IDLE_MS);
    }
  }

  /** Closes the window for good: the app is going. Covers still waiting get none. */
  close(): void {
    this.#closed = true;
    clearTimeout(this.#idle);
    this.#reset();
    for (const go of this.#queue.splice(0)) go();
  }

  async #send(page: Uint8Array, width: number): Promise<Uint8Array | null> {
    const port = await this.#open();
    if (!port || this.#closed) return null;
    const id = this.#next++;
    return new Promise((resolve) => {
      const timer = setTimeout(() => {
        log.warn('covers', 'A cover took too long to make; the window that makes them is started again');
        this.#reset();
      }, COVER_TIMEOUT_MS);
      this.#waiting.set(id, { resolve, timer });
      // A copy that owns its bytes, so no more than the page is sent.
      port.postMessage({ id, page: page.slice(), width });
    });
  }

  #open(): Promise<MessagePortMain | null> {
    if (this.#port) return this.#port;
    const window = new BrowserWindow({
      show: false,
      skipTaskbar: true,
      width: 64,
      height: 64,
      webPreferences: {
        preload: this.#options.preload,
        sandbox: true,
        contextIsolation: true,
        nodeIntegration: false,
        spellcheck: false,
        backgroundThrottling: false,
      },
    });
    this.#window = window;
    this.#options.lockDown(window);
    window.webContents.on('render-process-gone', (_event, details) => {
      log.warn('covers', `The window that makes covers stopped (${details.reason}); that cover is left out`);
      if (this.#window === window) this.#reset();
    });
    window.on('closed', () => {
      if (this.#window === window) this.#reset();
    });
    const opened = window
      .loadURL(PAGE)
      .then(() => {
        if (this.#window !== window || window.isDestroyed()) return null;
        const { port1, port2 } = new MessageChannelMain();
        port1.on('message', ({ data }) => this.#answer(data));
        port1.start();
        window.webContents.postMessage('coverPort', null, [port2]);
        return port1;
      })
      .catch((error) => {
        log.error('covers', "The window that makes covers couldn't start", error);
        if (this.#window === window) this.#reset();
        return null;
      });
    this.#port = opened;
    return opened;
  }

  #answer(data: unknown): void {
    const { id, png } = (data ?? {}) as { id?: unknown; png?: unknown };
    if (typeof id !== 'number') return;
    const waiting = this.#waiting.get(id);
    if (!waiting) return;
    this.#waiting.delete(id);
    clearTimeout(waiting.timer);
    // A shrunk cover is a few hundred kilobytes; anything far bigger is not what this window was asked for.
    waiting.resolve(png instanceof Uint8Array && png.length > 0 && png.length <= MAX_UNSHRUNK_COVER_BYTES ? png : null);
  }

  /** Closes the window, if there is one, and gives every cover still waiting none. The next cover starts a new window. */
  #reset(): void {
    const window = this.#window;
    const port = this.#port;
    this.#window = null;
    this.#port = null;
    void port?.then((p) => p?.close());
    if (window && !window.isDestroyed()) window.destroy();
    for (const waiting of this.#waiting.values()) {
      clearTimeout(waiting.timer);
      waiting.resolve(null);
    }
    this.#waiting.clear();
  }
}
