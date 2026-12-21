import { test } from 'node:test';
import assert from 'node:assert/strict';
import { join } from 'node:path';
import type { MenuItemConstructorOptions } from 'electron';
import { buildMenu, enabledActions, isReaderAction, RECENT_SHOWN, type MenuAction, type MenuDeps } from '../src/main/menu.ts';

function make(over: Partial<MenuDeps> = {}) {
  const ran: MenuAction[] = [];
  const opened: string[] = [];
  const deps: MenuDeps = {
    platform: 'win32',
    recent: [],
    enabled: new Set<MenuAction>(),
    run: (action) => ran.push(action),
    openRecent: (file) => opened.push(file),
    ...over,
  };
  return { menu: buildMenu(deps), ran, opened };
}

const submenu = (item: MenuItemConstructorOptions) => item.submenu as MenuItemConstructorOptions[];
const top = (menu: MenuItemConstructorOptions[], label: string) => submenu(menu.find((m) => m.label === label)!);
const find = (items: MenuItemConstructorOptions[], label: string) => items.find((i) => i.label === label)!;
const labels = (items: MenuItemConstructorOptions[]) => items.map((i) => (i.type === 'separator' ? '-' : i.label));

test('the menu bar is File, View, Options, Help', () => {
  assert.deepEqual(make().menu.map((m) => m.label), ['File', 'View', 'Options', 'Help']);
});

test('each menu holds what the approved mock-up shows, in order', () => {
  const { menu } = make();
  assert.deepEqual(labels(top(menu, 'File')), ['Open file…', 'Open Recent', '-', 'Local files', 'Manage folders…', '-', 'Exit']);
  assert.deepEqual(labels(top(menu, 'View')), ['Reading mode', 'Fit', '-', 'Zoom in', 'Zoom out', 'Actual size', '-', 'Full screen']);
  assert.deepEqual(labels(top(menu, 'Options')), ['Settings…']);
  assert.deepEqual(labels(top(menu, 'Help')), ['Welcome', 'User guide', 'Keyboard shortcuts', '-', 'Report a problem or send feedback', 'Copy diagnostic report', 'Show log folder', '-', 'Check for updates', 'About digib00age Reader']);
  assert.deepEqual(labels(submenu(find(top(menu, 'View'), 'Reading mode'))), ['Scroll', 'Page']);
  assert.deepEqual(labels(submenu(find(top(menu, 'View'), 'Fit'))), ['Fit page', 'Fit width', 'Fit height', 'Actual size']);
});

// The Microsoft Store does that copy's updates; the notice would send people to the other installer (v2.16).
test('the Microsoft Store copy has no Check for updates, and everything else', () => {
  const full = labels(top(make().menu, 'Help'));
  assert.deepEqual(labels(top(make({ store: true }).menu, 'Help')), full.filter((label) => label !== 'Check for updates'));
});

test('the keys are the ones in the mock-up', () => {
  const { menu } = make();
  const keys = (m: string) => Object.fromEntries(top(menu, m).filter((i) => i.accelerator).map((i) => [i.label, i.accelerator]));
  assert.deepEqual(keys('File'), { 'Open file…': 'CommandOrControl+O', 'Local files': 'CommandOrControl+L', Exit: 'Alt+F4' });
  assert.deepEqual(keys('View'), {
    'Zoom in': 'CommandOrControl+Plus',
    'Zoom out': 'CommandOrControl+-',
    'Actual size': 'CommandOrControl+0',
    'Full screen': 'F11',
  });
  assert.deepEqual(keys('Options'), { 'Settings…': 'CommandOrControl+,' });
  assert.deepEqual(keys('Help'), { 'Keyboard shortcuts': 'F1' });
});

test('Exit shows Alt+F4 on Windows without claiming it, and is Ctrl+Q elsewhere', () => {
  const win = find(top(make({ platform: 'win32' }).menu, 'File'), 'Exit');
  assert.equal(win.accelerator, 'Alt+F4');
  assert.equal(win.registerAccelerator, false);
  const linux = find(top(make({ platform: 'linux' }).menu, 'File'), 'Exit');
  assert.equal(linux.accelerator, 'Ctrl+Q');
  assert.notEqual(linux.registerAccelerator, false);
});

test('plain-key shortcuts are shown but not registered, so typing 1 in a box is not taken', () => {
  const fit = submenu(find(top(make().menu, 'View'), 'Fit'));
  assert.deepEqual(fit.map((i) => i.accelerator), ['1', '2', '3', '4']);
  assert.ok(fit.every((i) => i.registerAccelerator === false));
  // Keys with Ctrl or an F-key stay registered.
  const view = top(make().menu, 'View');
  assert.notEqual(find(view, 'Zoom in').registerAccelerator, false);
  assert.notEqual(find(view, 'Full screen').registerAccelerator, false);
});

test('only the actions that work are enabled, and clicking one runs it', () => {
  const { menu, ran } = make({ enabled: new Set<MenuAction>(['exit', 'about']) });
  const exit = find(top(menu, 'File'), 'Exit');
  const about = find(top(menu, 'Help'), 'About digib00age Reader');
  assert.equal(exit.enabled, true);
  assert.equal(about.enabled, true);
  assert.equal(find(top(menu, 'File'), 'Open file…').enabled, false);
  assert.equal(find(top(menu, 'Options'), 'Settings…').enabled, false);
  (exit.click as () => void)();
  (about.click as () => void)();
  assert.deepEqual(ran, ['exit', 'about']);
});

test('a menu that opens more items is greyed out while all of them are', () => {
  const off = top(make().menu, 'View');
  assert.equal(find(off, 'Reading mode').enabled, false);
  assert.equal(find(off, 'Fit').enabled, false);
  const on = top(make({ enabled: new Set<MenuAction>(['fitWidth']) }).menu, 'View');
  assert.equal(find(on, 'Fit').enabled, true);
  assert.equal(find(on, 'Reading mode').enabled, false);
});

test('with nothing opened lately, Open Recent is greyed out and says so', () => {
  const recent = find(top(make().menu, 'File'), 'Open Recent');
  assert.equal(recent.enabled, false);
  assert.deepEqual(labels(submenu(recent)), ['No recent files']);
});

test('recent files are listed by name, open on click, and can be cleared', () => {
  const files = [join('comics', 'Saltmarsh #2.cbz'), join('comics', 'Paper Wolves 01.cbz')]; // paths of this computer's kind
  const { menu, opened, ran } = make({ recent: files, enabled: new Set<MenuAction>(['clearRecent']) });
  const recent = find(top(menu, 'File'), 'Open Recent');
  assert.equal(recent.enabled, true);
  const items = submenu(recent);
  assert.deepEqual(labels(items), ['Saltmarsh #2.cbz', 'Paper Wolves 01.cbz', '-', 'Clear recent files']);
  assert.equal(items[0].toolTip, files[0]);
  (items[1].click as () => void)();
  (items[3].click as () => void)();
  assert.deepEqual(opened, [files[1]]);
  assert.deepEqual(ran, ['clearRecent']);
});

test('no more than ten recent files are shown', () => {
  const many = Array.from({ length: 25 }, (_, i) => join('comics', `book ${i}.cbz`));
  const items = submenu(find(top(make({ recent: many }).menu, 'File'), 'Open Recent'));
  assert.equal(items.filter((i) => i.type !== 'separator').length, RECENT_SHOWN + 1); // the files and "Clear recent files"
});

test('with no comic open only opening a file, Recent, Local files, Manage folders, Settings, Welcome, User guide, Exit, Full screen and About work', () => {
  const now = ['about', 'checkUpdates', 'clearRecent', 'copyReport', 'exit', 'fullScreen', 'localFiles', 'manageFolders', 'openFile', 'reportProblem', 'settings', 'shortcuts', 'showLogs', 'userGuide', 'welcome'];
  assert.deepEqual([...enabledActions(false)].sort(), now);
});

test('Welcome and User guide in the Help menu work all the time, a comic open or not', () => {
  for (const action of ['welcome', 'userGuide'] as const) {
    assert.ok(enabledActions(false).has(action));
    assert.ok(enabledActions(true).has(action));
  }
});

test('with a comic open the reader\'s items work, Fit in both modes', () => {
  const page = enabledActions(true);
  for (const action of ['readingScroll', 'readingPage', 'fitPage', 'fitWidth', 'fitHeight', 'fitActual', 'zoomIn', 'zoomOut', 'actualSize', 'openFile'] as const) {
    assert.ok(page.has(action), action);
  }
  // Settings and Local files are library screens, so they wait until the reader is left.
  assert.ok(!page.has('settings') && !page.has('localFiles'));
});

test('only the reader\'s own actions are passed on to the window', () => {
  assert.ok(isReaderAction('zoomIn') && isReaderAction('readingScroll') && isReaderAction('fitWidth'));
  assert.ok(!isReaderAction('openFile') && !isReaderAction('exit') && !isReaderAction('fullScreen'));
});

test('the diagnostic report and the log folder are there all the time, a comic open or not', () => {
  for (const open of [false, true]) {
    for (const action of ['reportProblem', 'checkUpdates', 'shortcuts', 'copyReport', 'showLogs'] as const) assert.ok(enabledActions(open).has(action));
  }
});
