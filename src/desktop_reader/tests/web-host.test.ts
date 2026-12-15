// The web's reader page (v2.13 Item 7): what the reader view asks of the browser page in place of the app.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { comicFrom, createWebHost, DEFAULT_MODE, issueLabel, leaveTo, MODE_KEY } from '../src/web/host.ts';
import type { Page } from '../src/web/host.ts';

interface Call {
  url: string;
  init?: { method?: string; headers?: Record<string, string>; body?: string };
}

function fakePage(answers: Record<string, { ok: boolean; body?: unknown } | 'fail'> = {}) {
  const calls: Call[] = [];
  const store = new Map<string, string>();
  const modeListeners = new Set<() => void>();
  const went: string[] = [];
  const page: Page = {
    fetch: async (url, init) => {
      calls.push({ url, init });
      const answer = answers[url] ?? { ok: true, body: {} };
      if (answer === 'fail') throw new Error('offline');
      return { ok: answer.ok, json: async () => answer.body };
    },
    storage: { getItem: (key) => store.get(key) ?? null, setItem: (key, value) => void store.set(key, value) },
    onModeChanged: (callback) => {
      modeListeners.add(callback);
      return () => modeListeners.delete(callback);
    },
    fullScreen: { active: () => false, set: async () => {}, onChange: () => () => {} },
    go: (url) => void went.push(url),
  };
  return { page, calls, store, modeListeners, went };
}

test('the comic is the issue as the server gives it, opened at its saved page', () => {
  const comic = comicFrom(7, { series: 'Neon Harbour', number: '3', current_page: 4, next_issue_id: 8 }, 20);
  assert.deepEqual(comic, { kind: 'server', key: '7', title: 'Neon Harbour #3', where: 'Streaming from your server', pageCount: 20, startPage: 4, nextIssue: 8 });
});

test('a saved page outside the comic, or none, opens at a page that exists; no next issue is null', () => {
  assert.equal(comicFrom(1, { series: 'A', current_page: 99 }, 10).startPage, 9);
  assert.equal(comicFrom(1, { series: 'A', current_page: -3 }, 10).startPage, 0);
  assert.equal(comicFrom(1, { series: 'A' }, 10).startPage, 0);
  assert.equal(comicFrom(1, { series: 'A', next_issue_id: null }, 10).nextIssue, null);
  assert.equal(comicFrom(1, { series: 'A', next_issue_id: 0 }, 10).nextIssue, null);
});

test('an issue is named as the other readers name it', () => {
  assert.equal(issueLabel('Neon Harbour', '3', null, 9), 'Neon Harbour #3');
  assert.equal(issueLabel('Neon Harbour', null, null, 9), 'Neon Harbour');
  assert.equal(issueLabel('', '', 'A Title', 9), 'A Title');
  assert.equal(issueLabel(null, null, null, 9), 'Issue 9');
  assert.equal(issueLabel('Hollow Crown', 4, null, 9), 'Hollow Crown #4');
});

test('each page turn tells the server the place, and the last page makes it read', async () => {
  const { page, calls } = fakePage();
  const host = createWebHost(page, 7, 20);
  await host.pageChanged(5);
  await host.pageChanged(19);
  assert.equal(calls.length, 2);
  assert.equal(calls[0].url, '/api/progress/7');
  assert.equal(calls[0].init?.method, 'POST');
  assert.deepEqual(JSON.parse(calls[0].init!.body!), { current_page: 5 });
  assert.deepEqual(JSON.parse(calls[1].init!.body!), { current_page: 19, status: 'read' });
});

test('a place the server could not take does not stop the reading', async () => {
  const { page } = fakePage({ '/api/progress/7': 'fail' });
  await createWebHost(page, 7, 20).pageChanged(3);
});

test('the up-next name comes from the server, or is none', async () => {
  const { page } = fakePage({ '/api/issue/8': { ok: true, body: { series: 'Neon Harbour', number: '4' } }, '/api/issue/9': { ok: false }, '/api/issue/10': 'fail' });
  const host = createWebHost(page, 7, 20);
  assert.equal(await host.getIssueLabel(8), 'Neon Harbour #4');
  assert.equal(await host.getIssueLabel(9), null);
  assert.equal(await host.getIssueLabel(10), null);
});

test('scroll mode is the start, and the mode chosen is kept in the browser and followed from other windows', async () => {
  const { page, store, modeListeners } = fakePage();
  const host = createWebHost(page, 7, 20);
  assert.equal(DEFAULT_MODE, 'scroll');
  assert.equal((await host.getSettings()).settings.readingMode, 'scroll');
  await host.updateSettings({ readingMode: 'page' });
  assert.equal(store.get(MODE_KEY), 'page');
  assert.equal((await host.getSettings()).settings.readingMode, 'page');
  const seen: string[] = [];
  const stop = host.onSettings((settings) => seen.push(settings.readingMode));
  store.set(MODE_KEY, 'scroll');
  for (const listener of modeListeners) listener();
  assert.deepEqual(seen, ['scroll']);
  stop();
  assert.equal(modeListeners.size, 0);
});

test('a stored mode that is neither is ignored', async () => {
  const { page, store } = fakePage();
  store.set(MODE_KEY, 'sideways');
  assert.equal((await createWebHost(page, 7, 20).getSettings()).settings.readingMode, 'scroll');
});

test('pages come from the server by their own address, and the next issue opens in the reader', async () => {
  const { page, went } = fakePage();
  const host = createWebHost(page, 7, 20);
  assert.equal(host.pageUrl?.({ kind: 'server', key: '7' } as never, 3), '/api/page/7/3');
  await host.openIssue(8);
  assert.deepEqual(went, ['/reader/8']);
  assert.equal(await host.findNextIssue(), null);
});

test('Back closes the window it was opened in, and goes to the issue if that window will not close', () => {
  const log: string[] = [];
  let pending: (() => void) | null = null;
  const win = { opener: {}, closed: false, historyLength: 5, close: () => void log.push('close'), back: () => void log.push('back'), go: (url: string) => void log.push(`go ${url}`) };
  leaveTo(7, win, (fn) => (pending = fn));
  assert.deepEqual(log, ['close']);
  pending!();
  assert.deepEqual(log, ['close', 'go /issue/7']);
  // A window that did close never gets there.
  log.length = 0;
  leaveTo(7, { ...win, closed: true }, (fn) => fn());
  assert.deepEqual(log, ['close']);
});

test('Back with no window to close returns to where it came from, or to the issue', () => {
  const log: string[] = [];
  const win = { opener: null, closed: false, historyLength: 3, close: () => void log.push('close'), back: () => void log.push('back'), go: (url: string) => void log.push(`go ${url}`) };
  leaveTo(7, win, () => {});
  leaveTo(7, { ...win, historyLength: 1 }, () => {});
  assert.deepEqual(log, ['back', 'go /issue/7']);
});
