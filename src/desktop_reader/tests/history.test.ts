// Where the mouse's Back and Forward buttons go on the library screens (v2.14 Item 2).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { back, closeHelp, forward, replace, returnTo, spotKey, startAt, visit } from '../src/renderer/src/shell/history.ts';
import type { History, Spot } from '../src/renderer/src/shell/history.ts';
import { HOME, LOCAL } from '../src/renderer/src/shell/screens.ts';
import type { LibraryTab } from '../src/shared/types.ts';

const twoK: LibraryTab = { id: 3, name: '2000 AD', viewMode: 'folder', basisType: 'folder' };
const home: Spot = { screen: HOME, detail: [] };
const all: Spot = { screen: { kind: 'browse', list: 'all' }, detail: [] };
const series: Spot = { ...all, detail: [{ kind: 'series', anchor: 7 }] };
const issue: Spot = { ...all, detail: [...series.detail, { kind: 'issue', id: 9 }] };

const trail = (...spots: Spot[]): History => spots.slice(1).reduce(visit, startAt(spots[0]));
const keys = (h: History) => ({ past: h.past.map(spotKey), now: spotKey(h.now), future: h.future.map(spotKey) });
const expected = (past: Spot[], now: Spot, future: Spot[] = []) => ({ past: past.map(spotKey), now: spotKey(now), future: future.map(spotKey) });

test('Back returns through the screens visited, and Forward goes on again', () => {
  const h = trail(home, all, series, issue);
  assert.deepEqual(keys(back(h)), expected([home, all], series, [issue]));
  assert.deepEqual(keys(back(back(h))), expected([home], all, [issue, series])); // what is ahead is a stack, the next one last
  assert.deepEqual(keys(forward(back(back(h)))), expected([home, all], series, [issue]));
});

test('there is nowhere to go before the first screen or after the last', () => {
  const h = startAt(home);
  assert.equal(back(h), h);
  assert.equal(forward(h), h);
});

test('choosing something new after going Back drops what was ahead', () => {
  const h = visit(back(trail(home, all, series)), { screen: { kind: 'browse', list: 'read' }, detail: [] });
  assert.deepEqual(h.future, []);
  assert.equal(h.past.length, 2);
});

test('choosing where you already are adds no step', () => {
  assert.deepEqual(keys(visit(trail(home, all), all)), expected([home], all));
});

test('each folder, series, issue and Welcome screen is a place of its own', () => {
  const folder = (path: string): Spot => ({ screen: { kind: 'library', tab: twoK, path }, detail: [] });
  const local = (sub: string): Spot => ({ screen: { kind: 'local', folder: { tree: 'D:\\comics', sub } }, detail: [] });
  const spots = [home, all, series, issue, folder(''), folder('Dredd'), { screen: LOCAL, detail: [] }, local(''), local('Indie'), { ...all, welcome: true }];
  assert.equal(new Set(spots.map(spotKey)).size, spots.length);
  // No path and the root are the same folder, and a renamed tab is the same tab.
  assert.equal(spotKey({ screen: { kind: 'library', tab: { ...twoK, name: 'Renamed' } }, detail: [] }), spotKey(folder('')));
});

test('an on-screen Back to the screen before is a step back, so Forward works after it', () => {
  assert.deepEqual(keys(returnTo(trail(home, all, series), all)), expected([home], all, [series]));
});

test('an on-screen Back to somewhere else is a new step', () => {
  const h = returnTo(trail(home, series), all);
  assert.deepEqual(keys(h), expected([home, series], all));
});

test('swapping what is shown adds no step', () => {
  const next: Spot = { ...all, detail: [{ kind: 'issue', id: 10 }] };
  assert.deepEqual(keys(replace(trail(home, all, issue), next)), expected([home, all], next));
});

test('swapping to the screen before leaves no step that goes nowhere', () => {
  // Typing a search closes the page over the list; leaving the Welcome screen for a new folder is the same.
  assert.deepEqual(keys(replace(trail(home, all, series), all)), expected([home], all));
});

test('the User guide is a step of its own, over whatever was there (v2.15 Item 2)', () => {
  const guide: Spot = { ...series, guide: true };
  assert.notEqual(spotKey(guide), spotKey(series));
  const h = trail(home, all, series, guide);
  assert.deepEqual(keys(back(h)), expected([home, all], series, [guide]));
});

test('a comic taking over closes the guide or Welcome, leaving no step that goes nowhere', () => {
  for (const flag of ['guide', 'welcome'] as const) {
    const h = closeHelp(trail(home, all, { ...all, [flag]: true }));
    assert.equal(spotKey(h.now), spotKey(all));
    assert.equal(spotKey(back(h).now), spotKey(home)); // one Back, one visible change
  }
});

test('closing the guide with no such step behind it just takes it away, and with none open changes nothing', () => {
  const alone = closeHelp(startAt({ ...home, guide: true }));
  assert.deepEqual(keys(alone), expected([], home));
  const h = trail(home, all);
  assert.equal(closeHelp(h), h);
});
