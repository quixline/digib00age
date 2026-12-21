// The built-in user guide (v2.15 Item 2). Its wording was signed off with the mock-up; what is checked here is that it
// can't name a menu item or a menu key the app doesn't have.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { buildMenu, enabledActions } from '../src/main/menu.ts';
import type { MenuAction } from '../src/main/menu.ts';
import { runs, topicsFor, TOPICS } from '../src/renderer/src/shell/guide-topics.ts';
import type { Block } from '../src/renderer/src/shell/guide-topics.ts';

const texts = (block: Block): string[] => ('h' in block ? [block.h] : 'p' in block ? [block.p] : block.ul);
const all = TOPICS.flatMap((topic) => [topic.lead, ...topic.blocks.flatMap(texts)]);

interface Item { label?: string; accelerator?: string; submenu?: Item[]; click?: () => void }
const run: MenuAction[] = [];
const menu = buildMenu({ platform: 'win32', recent: [], enabled: enabledActions(false), run: (a) => run.push(a), openRecent: () => {} }) as Item[];
const plain = (label = '') => label.replace('…', '');
const item = (top: string, name: string) => menu.find((m) => m.label === top)?.submenu?.find((i) => plain(i.label) === name);

test('the guide has the eight topics of the mock-up, in order', () => {
  assert.deepEqual(TOPICS.map((t) => t.name), [
    'Getting started', 'Finding comics', 'Reading', 'Comics on this PC', 'Your place and your server',
    'With the Reader Launcher', 'Settings', 'Updates and problems',
  ]);
  assert.equal(new Set(TOPICS.map((t) => t.key)).size, TOPICS.length);
});

test('every menu path the guide names is in the menu', () => {
  const paths = all.flatMap((text) => [...text.matchAll(/\*\*(File|View|Options|Help) › ([^*]+)\*\*/g)]);
  assert.ok(paths.length >= 5);
  for (const [, top, name] of paths) assert.ok(item(top, name), `${top} › ${name}`);
});

test('the Help and File items the guide names on their own are in the menu', () => {
  const named: [string, string][] = [
    ['Help', 'Check for updates'], ['Help', 'Report a problem or send feedback'], ['Help', 'Copy diagnostic report'],
    ['Help', 'Show log folder'], ['File', 'Open Recent'],
  ];
  for (const [top, name] of named) {
    assert.ok(all.some((text) => text.includes(`**${name}**`)), `the guide names ${name}`);
    assert.ok(item(top, name), `${top} › ${name}`);
  }
});

test('the keys beside a menu path are the menu\'s own', () => {
  const keyed = all.flatMap((text) => [...text.matchAll(/\*\*(File|Options|Help) › ([^*]+)\*\* \(((?:\{[^}]+\})+)\)/g)]);
  assert.ok(keyed.length >= 3);
  for (const [, top, name, keys] of keyed) {
    const shown = [...keys.matchAll(/\{([^}]+)\}/g)].map((m) => m[1]).join('+');
    assert.equal(item(top, name)?.accelerator?.replace('CommandOrControl', 'Ctrl'), shown, `${top} › ${name}`);
  }
});

test('the Microsoft Store copy\'s guide names no update check and no Reader Launcher', () => {
  const store = topicsFor(true);
  const words = store.flatMap((topic) => [topic.name, topic.lead, ...topic.blocks.flatMap(texts)]).join('\n');
  assert.doesNotMatch(words, /Check for updates|Reader Launcher/);
  assert.match(words, /Microsoft Store keeps this app up to date/);
  assert.deepEqual(store.map((t) => t.key), TOPICS.filter((t) => t.key !== 'launcher').map((t) => t.key));
  assert.equal(topicsFor(false), TOPICS);
});

test('bold, keys and code are picked out of a line, and nothing of the marks is left', () => {
  assert.deepEqual(runs('Press **Save** or {Ctrl}{F}, at `192.168.1.10`.'), [
    { kind: 'text', text: 'Press ' }, { kind: 'b', text: 'Save' }, { kind: 'text', text: ' or ' },
    { kind: 'kbd', text: 'Ctrl' }, { kind: 'kbd', text: 'F' }, { kind: 'text', text: ', at ' },
    { kind: 'code', text: '192.168.1.10' }, { kind: 'text', text: '.' },
  ]);
  for (const text of all) for (const run of runs(text)) assert.doesNotMatch(run.text, /\*\*|[{}`]/, text);
});
