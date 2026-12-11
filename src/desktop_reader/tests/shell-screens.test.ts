// What the library side of the app says about its screens (v2.12 Item 4, step 1).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { HOME, resolveScreen, sameScreen, screenKey, screenTitle, searchPlaceholder, tabGlyph } from '../src/renderer/src/shell/screens.ts';
import type { Screen } from '../src/renderer/src/shell/screens.ts';
import type { LibraryTab } from '../src/shared/types.ts';

const indie: LibraryTab = { id: 2, name: 'Indie', viewMode: 'flat', basisType: 'folder' };
const twoK: LibraryTab = { id: 3, name: '2000 AD', viewMode: 'folder', basisType: 'folder' };

test('each screen has the name the side menu gives it', () => {
  assert.equal(screenTitle(HOME), 'Home');
  assert.deepEqual(
    (['all', 'singles', 'series', 'unread', 'reading', 'read'] as const).map((list) => screenTitle({ kind: 'browse', list })),
    ['All', 'Singles', 'Series', 'Unread', 'Reading', 'Read'],
  );
  assert.equal(screenTitle({ kind: 'library', tab: indie }), 'Indie');
});

test('the search field is scoped to the screen, as the web\'s is; Home searches everything', () => {
  assert.equal(searchPlaceholder(HOME), 'Search All');
  assert.equal(searchPlaceholder({ kind: 'browse', list: 'series' }), 'Search Series');
  assert.equal(searchPlaceholder({ kind: 'library', tab: twoK }), 'Search 2000 AD');
});

test('two screens are the same when they open the same thing', () => {
  assert.ok(sameScreen(HOME, { kind: 'home' }));
  assert.ok(sameScreen({ kind: 'browse', list: 'all' }, { kind: 'browse', list: 'all' }));
  assert.ok(!sameScreen({ kind: 'browse', list: 'all' }, { kind: 'browse', list: 'read' }));
  assert.ok(sameScreen({ kind: 'library', tab: indie }, { kind: 'library', tab: { ...indie, name: 'Renamed' } }));
  assert.ok(!sameScreen({ kind: 'library', tab: indie }, { kind: 'library', tab: twoK }));
  assert.ok(!sameScreen(HOME, { kind: 'browse', list: 'all' }));
});

test('each screen has its own key, so the search can start empty on each', () => {
  const keys = [HOME, { kind: 'browse', list: 'all' }, { kind: 'browse', list: 'series' }, { kind: 'library', tab: indie }, { kind: 'library', tab: twoK }].map((s) => screenKey(s as Screen));
  assert.equal(new Set(keys).size, keys.length);
  assert.equal(screenKey({ kind: 'library', tab: indie }), screenKey({ kind: 'library', tab: { ...indie, name: 'Renamed' } }));
  // A tab that happens to be called Series is not the Series list.
  assert.notEqual(screenKey({ kind: 'library', tab: { ...indie, name: 'Series' } }), screenKey({ kind: 'browse', list: 'series' }));
});

test('a Libraries tab that has gone from the server sends the window back to Home; one that is renamed shows its new name', () => {
  const onIndie: Screen = { kind: 'library', tab: indie };
  assert.deepEqual(resolveScreen(onIndie, [twoK]), HOME);
  assert.deepEqual(resolveScreen(onIndie, []), HOME);
  assert.deepEqual(resolveScreen(onIndie, [{ ...indie, name: 'Indie Comics' }]), { kind: 'library', tab: { ...indie, name: 'Indie Comics' } });
  const all: Screen = { kind: 'browse', list: 'all' };
  assert.equal(resolveScreen(all, []), all);
  assert.equal(resolveScreen(HOME, []), HOME);
});

test('a tab\'s circle shows its first letter, or # for a number', () => {
  assert.equal(tabGlyph('Favourites'), 'F');
  assert.equal(tabGlyph('indie'), 'I');
  assert.equal(tabGlyph('2000 AD'), '#');
  assert.equal(tabGlyph('  Marvel'), 'M');
  assert.equal(tabGlyph(''), '#');
});
