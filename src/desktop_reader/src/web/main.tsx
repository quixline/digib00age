// The web's reader page, /reader/<issue>: the Desktop Reader's reader view (src/renderer/src/reader), drawn for the server's
// own comic. Built into src/frontend/js/reader-app.js by `npm run build:web`.
import { render } from 'preact';
import { Reader } from '../renderer/src/reader/Reader.tsx';
import { setReaderHost } from '../renderer/src/reader/host.ts';
import { comicFrom, createWebHost, leaveTo, MODE_KEY } from './host.ts';
import type { Page } from './host.ts';
import './web.css';

const issueId = parseInt(location.pathname.split('/').filter(Boolean).pop() ?? '', 10);
const root = document.getElementById('readerRoot')!;

const page: Page = {
  fetch: (input, init) => fetch(input, init),
  storage: localStorage,
  onModeChanged(callback) {
    const changed = (event: StorageEvent) => event.key === MODE_KEY && callback();
    window.addEventListener('storage', changed);
    return () => window.removeEventListener('storage', changed);
  },
  fullScreen: {
    active: () => document.fullscreenElement !== null,
    set: (on) => (on ? document.documentElement.requestFullscreen() : document.fullscreenElement ? document.exitFullscreen() : Promise.resolve()).catch(() => undefined),
    onChange(callback) {
      const changed = () => callback(document.fullscreenElement !== null);
      document.addEventListener('fullscreenchange', changed);
      return () => document.removeEventListener('fullscreenchange', changed);
    },
  },
  go: (url) => location.assign(url),
};

function problem(message: string): void {
  render(
    <div class="rd">
      <div class="rd-problem" role="alert">
        <div>{message}</div>
        <button class="rd-back" onClick={() => location.reload()}>Try again</button>
      </div>
    </div>,
    root,
  );
}

async function start(): Promise<void> {
  if (!Number.isSafeInteger(issueId) || issueId < 1) return problem('No comic was asked for.');
  try {
    const [issue, pages] = await Promise.all([
      fetch(`/api/issue/${issueId}`).then((r) => (r.ok ? r.json() : Promise.reject(new Error("The server couldn't find that comic.")))),
      fetch(`/api/issue/${issueId}/pages`).then((r) => (r.ok ? r.json() : Promise.reject(new Error("The comic's pages couldn't be loaded.")))),
    ]);
    const comic = comicFrom(issueId, issue, Number(pages.page_count));
    if (!(comic.pageCount > 0)) return problem('This comic has no pages.');
    document.title = `${comic.title} — digib00age`;
    setReaderHost(createWebHost(page, issueId, comic.pageCount));
    const back = () =>
      leaveTo(issueId, { opener: window.opener, close: () => window.close(), get closed() { return window.closed; }, historyLength: history.length, back: () => history.back(), go: page.go }, (fn, ms) => void setTimeout(fn, ms));
    render(<Reader comic={comic} onBack={back} />, root);
  } catch (error) {
    problem(error instanceof Error ? error.message : "The comic couldn't be loaded.");
  }
}

void start();
