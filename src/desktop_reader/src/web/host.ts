// The reader view on the web (v2.13 Item 7): the Desktop Reader's reader, built into the web's reader page. This is what it
// asks of the page in place of the app: no menu, no local files, no connecting to a server (the page is the server's).
// Everything the page does is passed in, so the rules here are tested without a browser.
import type { OpenComic, ReadingMode } from '../shared/types.ts';
import type { ReaderHost } from '../renderer/src/reader/host.ts';

/** Where the web keeps the reading mode, beside its other display choices (cv_view_mode and the like). */
export const MODE_KEY = 'cv_reading_mode';
/** Scroll mode unless the browser was told otherwise, as in the Desktop Reader and the tablet. */
export const DEFAULT_MODE: ReadingMode = 'scroll';

export interface Page {
  fetch(input: string, init?: { method?: string; headers?: Record<string, string>; body?: string }): Promise<{ ok: boolean; json(): Promise<unknown> }>;
  storage: { getItem(key: string): string | null; setItem(key: string, value: string): void };
  /** Called when another window of this browser changes the reading mode. */
  onModeChanged(callback: () => void): () => void;
  fullScreen: { active(): boolean; set(on: boolean): Promise<void>; onChange(callback: (on: boolean) => void): () => void };
  go(url: string): void;
}

const modeOf = (value: string | null): ReadingMode => (value === 'page' || value === 'scroll' ? value : DEFAULT_MODE);

/** An issue's name for the "Up next" line, as the other readers say it: "Neon Harbour #3". */
export function issueLabel(series: unknown, number: unknown, title: unknown, id: number): string {
  const name = (value: unknown) => (typeof value === 'string' && value.trim() !== '' ? value.trim() : null);
  const base = name(series) ?? name(title) ?? `Issue ${id}`;
  const num = name(number) ?? (typeof number === 'number' ? String(number) : null);
  return num ? `${base} #${num}` : base;
}

/** The comic the reader is given, from the server's answers for the issue and its pages. */
export function comicFrom(issueId: number, issue: Record<string, unknown>, pageCount: number): OpenComic {
  const saved = typeof issue.current_page === 'number' ? Math.floor(issue.current_page) : 0;
  const next = issue.next_issue_id;
  return {
    kind: 'server',
    key: String(issueId),
    title: issueLabel(issue.series, issue.number, issue.title, issueId),
    where: 'Streaming from your server',
    pageCount,
    startPage: Math.min(Math.max(saved, 0), Math.max(pageCount - 1, 0)),
    nextIssue: typeof next === 'number' && Number.isSafeInteger(next) && next > 0 ? next : null,
  };
}

export function createWebHost(page: Page, issueId: number, pageCount: number): ReaderHost {
  const settings = () => ({ readingMode: modeOf(page.storage.getItem(MODE_KEY)) });
  return {
    getSettings: async () => ({ settings: settings() }),
    async updateSettings(patch) {
      page.storage.setItem(MODE_KEY, patch.readingMode);
    },
    onSettings: (callback) => page.onModeChanged(() => callback(settings())),
    openIssue: async (id) => page.go(`/reader/${id}`),
    readLocalFile: async () => {},
    // Each page turn is the server's place; the last page makes it read. A failure is left alone, as the web always has.
    async pageChanged(shown) {
      const body: Record<string, unknown> = { current_page: shown };
      if (shown === pageCount - 1) body.status = 'read';
      await page
        .fetch(`/api/progress/${issueId}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) })
        .catch(() => undefined);
    },
    async getIssueLabel(id) {
      try {
        const response = await page.fetch(`/api/issue/${id}`);
        if (!response.ok) return null;
        const data = (await response.json()) as Record<string, unknown>;
        return issueLabel(data.series, data.number, data.title, id);
      } catch {
        return null;
      }
    },
    // The server's next issue comes with the comic (OpenComic.nextIssue); there is no local copy to offer instead.
    findNextIssue: async () => null,
    connectOffered: async () => {},
    onMenuAction: () => () => {},
    setFullScreen: (on) => page.fullScreen.set(on),
    isFullScreen: async () => page.fullScreen.active(),
    onFullScreen: (callback) => page.fullScreen.onChange(callback),
    pageUrl: (comic, shown) => `/api/page/${comic.key}/${shown}`,
  };
}

/** Where Back and Esc go: closes the window the reader opened in, otherwise returns to where it was opened from, otherwise to the issue. */
export function leaveTo(issueId: number, win: { opener: unknown; close(): void; closed: boolean; historyLength: number; back(): void; go(url: string): void }, later: (fn: () => void, ms: number) => void): void {
  if (win.opener) {
    win.close();
    // A window that refuses to close (not opened by the page) is still here a moment later.
    later(() => {
      if (!win.closed) win.go(`/issue/${issueId}`);
    }, 200);
  } else if (win.historyLength > 1) win.back();
  else win.go(`/issue/${issueId}`);
}
