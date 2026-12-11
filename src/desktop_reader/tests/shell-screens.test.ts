// What the library side of the app says about its screens (v2.12 Item 4, step 1).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { folderChild, folderParent, HOME, lastFolderName, menuScreen, openingCardOn, resolveScreen, sameScreen, screenKey, screenTitle, searchPlaceholder, tabGlyph } from '../src/renderer/src/shell/screens.ts';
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

const picks: Screen = { kind: 'strip', title: 'Sci-Fi Picks', scope: { field: 'genre', value: 'Sci-Fi' } };

test('a "view all" page is named after its strip, searched by that name, and lights All in the side menu', () => {
  assert.equal(screenTitle(picks), 'Sci-Fi Picks');
  assert.equal(searchPlaceholder(picks), 'Search Sci-Fi Picks');
  assert.deepEqual(menuScreen(picks), { kind: 'browse', list: 'all' });
  assert.equal(menuScreen(HOME), HOME);
});

test('a "view all" page is the same screen only for the same field and value', () => {
  assert.ok(sameScreen(picks, { ...picks, title: 'Renamed' }));
  assert.ok(!sameScreen(picks, { kind: 'strip', title: 'Sci-Fi Picks', scope: { field: 'genre', value: 'Noir' } }));
  assert.ok(!sameScreen(picks, { kind: 'strip', title: 'Sci-Fi Picks', scope: { field: 'format', value: 'Sci-Fi' } }));
  assert.ok(!sameScreen(picks, { kind: 'browse', list: 'all' }));
  assert.notEqual(screenKey(picks), screenKey({ kind: 'browse', list: 'all' }));
  assert.notEqual(screenKey(picks), screenKey({ kind: 'strip', title: 'x', scope: { field: 'reading_queue', value: null } }));
});

test('a series opened from a "view all" page carries its scope; an issue and any other screen do not', () => {
  const series = { id: 4, formatGroup: 'Series' };
  assert.deepEqual(openingCardOn(picks, series), { kind: 'series', anchor: 4, scope: { field: 'genre', value: 'Sci-Fi' } });
  assert.deepEqual(openingCardOn(picks, { id: 4, formatGroup: 'Singles' }), { kind: 'issue', id: 4 });
  assert.deepEqual(openingCardOn(picks, { id: 4, formatGroup: 'Series', linkAsIssue: true }), { kind: 'issue', id: 4 });
  assert.deepEqual(openingCardOn({ kind: 'browse', list: 'all' }, series), { kind: 'series', anchor: 4 });
});


test('a folder path goes down and up one level at a time, and a folder library keeps its place', () => {
  assert.equal(folderChild('', 'Judge Dredd'), 'Judge Dredd');
  assert.equal(folderChild('Judge Dredd', '1980s'), 'Judge Dredd/1980s');
  assert.equal(folderParent('Judge Dredd/1980s'), 'Judge Dredd');
  assert.equal(folderParent('Judge Dredd'), '');
  assert.equal(folderParent(''), '');
  assert.equal(lastFolderName('D:/Comics/Indie'), 'Indie');
  assert.equal(lastFolderName('D:\\Comics\\Indie\\'), 'Indie');
  assert.equal(lastFolderName('Indie'), 'Indie');
  const inside: Screen = { kind: 'library', tab: twoK, path: 'Judge Dredd/1980s' };
  assert.deepEqual(resolveScreen(inside, [{ ...twoK, name: 'Renamed' }]), { kind: 'library', tab: { ...twoK, name: 'Renamed' }, path: 'Judge Dredd/1980s' });
  assert.ok(sameScreen(inside, { kind: 'library', tab: twoK }));
  assert.equal(screenKey(inside), screenKey({ kind: 'library', tab: twoK }));
});
