// The menu bar, as plain data so its shape can be tested without Electron.
// An item with nothing behind it yet is shown greyed out: `enabled` lists the actions that work so far.
import type { MenuItemConstructorOptions } from 'electron';
import { basename } from 'node:path';
import type { ReaderAction } from '../shared/types.ts';

export type MenuAction =
  | 'openFile'
  | 'clearRecent'
  | 'localFiles'
  | 'welcome'
  | 'manageFolders'
  | 'exit'
  | 'readingScroll'
  | 'readingPage'
  | 'fitPage'
  | 'fitWidth'
  | 'fitHeight'
  | 'fitActual'
  | 'zoomIn'
  | 'zoomOut'
  | 'actualSize'
  | 'fullScreen'
  | 'settings'
  | 'userGuide'
  | 'shortcuts'
  | 'reportProblem'
  | 'checkUpdates'
  | 'copyReport'
  | 'showLogs'
  | 'about';

export interface MenuDeps {
  platform: string;
  /** The Microsoft Store's copy, which the Store keeps up to date. */
  store?: boolean;
  /** Files opened lately, newest first. */
  recent: string[];
  /** The actions that do something yet. */
  enabled: ReadonlySet<MenuAction>;
  run(action: MenuAction): void;
  openRecent(file: string): void;
}

export const RECENT_SHOWN = 10;

export function buildMenu(deps: MenuDeps): MenuItemConstructorOptions[] {
  // A plain key such as 1 is shown beside its item but handled by the reader itself: as a menu shortcut it would
  // also be taken while typing in a search box.
  const item = (label: string, action: MenuAction, accelerator?: string): MenuItemConstructorOptions => ({
    label,
    accelerator,
    ...(accelerator && !/[+]|^F\d+$/.test(accelerator) && { registerAccelerator: false }),
    enabled: deps.enabled.has(action),
    click: () => deps.run(action),
  });

  // A menu that opens more items is greyed out while all of them are.
  const group = (label: string, actions: [string, MenuAction, string?][]): MenuItemConstructorOptions => ({
    label,
    enabled: actions.some(([, action]) => deps.enabled.has(action)),
    submenu: actions.map(([text, action, key]) => item(text, action, key)),
  });

  const recent: MenuItemConstructorOptions[] = deps.recent.slice(0, RECENT_SHOWN).map((file) => ({
    label: basename(file),
    toolTip: file,
    click: () => deps.openRecent(file),
  }));
  const openRecent: MenuItemConstructorOptions = {
    label: 'Open Recent',
    enabled: recent.length > 0,
    submenu: recent.length
      ? [...recent, { type: 'separator' }, item('Clear recent files', 'clearRecent')]
      : [{ label: 'No recent files', enabled: false }],
  };

  // Windows shows Alt+F4 beside Exit but the system does the closing; elsewhere Ctrl+Q is the usual key.
  const exit: MenuItemConstructorOptions =
    deps.platform === 'win32'
      ? { ...item('Exit', 'exit', 'Alt+F4'), registerAccelerator: false }
      : item('Exit', 'exit', 'Ctrl+Q');

  return [
    {
      label: 'File',
      submenu: [
        item('Open file…', 'openFile', 'CommandOrControl+O'),
        openRecent,
        { type: 'separator' },
        item('Local files', 'localFiles', 'CommandOrControl+L'),
        item('Manage folders…', 'manageFolders'),
        { type: 'separator' },
        exit,
      ],
    },
    {
      label: 'View',
      submenu: [
        group('Reading mode', [
          ['Scroll', 'readingScroll'],
          ['Page', 'readingPage'],
        ]),
        group('Fit', [
          ['Fit page', 'fitPage', '1'],
          ['Fit width', 'fitWidth', '2'],
          ['Fit height', 'fitHeight', '3'],
          ['Actual size', 'fitActual', '4'],
        ]),
        { type: 'separator' },
        item('Zoom in', 'zoomIn', 'CommandOrControl+Plus'),
        item('Zoom out', 'zoomOut', 'CommandOrControl+-'),
        item('Actual size', 'actualSize', 'CommandOrControl+0'),
        { type: 'separator' },
        item('Full screen', 'fullScreen', 'F11'),
      ],
    },
    { label: 'Options', submenu: [item('Settings…', 'settings', 'CommandOrControl+,')] },
    {
      label: 'Help',
      submenu: [
        item('Welcome', 'welcome'),
        item('User guide', 'userGuide'),
        item('Keyboard shortcuts', 'shortcuts', 'F1'),
        { type: 'separator' },
        item('Report a problem or send feedback', 'reportProblem'),
        item('Copy diagnostic report', 'copyReport'),
        item('Show log folder', 'showLogs'),
        { type: 'separator' },
        ...(deps.store ? [] : [item('Check for updates', 'checkUpdates')]),
        item('About digib00age Reader', 'about'),
      ],
    },
  ];
}

// What works so far; the rest of the menu is shown greyed out until its screen exists.
const ALWAYS: readonly MenuAction[] = ['openFile', 'clearRecent', 'exit', 'fullScreen', 'about', 'welcome', 'userGuide', 'reportProblem', 'checkUpdates', 'shortcuts', 'copyReport', 'showLogs'];
// What only means something while a comic is open: the reader acts on these itself.
const READER_ACTIONS: readonly (MenuAction & ReaderAction)[] = [
  'readingScroll',
  'readingPage',
  'fitPage',
  'fitWidth',
  'fitHeight',
  'fitActual',
  'zoomIn',
  'zoomOut',
  'actualSize',
];
export const isReaderAction = (action: MenuAction): action is MenuAction & ReaderAction =>
  (READER_ACTIONS as readonly string[]).includes(action);

/**
 * The menu items that work now: always a few, Welcome among them; Settings, Local files and Manage folders while the
 * library screens show (they are shown over them); and while a comic is open the reader's (Fit too, in either mode).
 */
export function enabledActions(comicOpen: boolean): ReadonlySet<MenuAction> {
  if (!comicOpen) return new Set<MenuAction>([...ALWAYS, 'settings', 'manageFolders', 'localFiles']);
  return new Set([...ALWAYS, ...READER_ACTIONS]);
}
