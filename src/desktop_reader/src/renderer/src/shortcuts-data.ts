// What the Keyboard shortcuts window lists for the reader and the library (v2.14 Item 14). The keys that need a modifier
// (the menus') are not here: the app reads them from the menu itself, so they cannot drift. The reader's own keys are here,
// each with the presses it stands for, and a test feeds those to `commandFor` so a changed key fails until the list is updated.
import type { Command } from './reader/keys.ts';

export interface Press {
  key: string;
  shiftKey?: boolean;
}

export interface Row {
  /** Alternatives, each one the key caps pressed together (["Shift", "Space"]). */
  keys: string[][];
  /** How alternatives are shown: "or", "/" (a pair, first and second) or side by side. */
  join: 'or' | '/' | 'and';
  what: string;
  note?: string;
  /** Words after the key caps, for the mouse ("left or right quarter"). */
  extra?: string;
  /** What these keys do in the reader, checked against `commandFor` by a test. */
  checks?: { press: Press; command: Command['type'] }[];
}

export interface Group {
  title: string;
  rows: Row[];
}

const k = (key: string, command: Command['type'], shiftKey = false) => ({ press: { key, shiftKey }, command });

export const READER_GROUPS: Group[] = [
  {
    title: 'Reading a comic',
    rows: [
      { keys: [['→'], ['Page Down']], join: 'or', what: 'Next page', checks: [k('ArrowRight', 'next'), k('PageDown', 'next')] },
      { keys: [['←'], ['Page Up']], join: 'or', what: 'Previous page', checks: [k('ArrowLeft', 'previous'), k('PageUp', 'previous')] },
      {
        keys: [['↓'], ['↑']],
        join: 'and',
        what: 'Scroll a little',
        note: 'In Page mode a page bigger than the window scrolls before it turns.',
        checks: [k('ArrowDown', 'down'), k('ArrowUp', 'up')],
      },
      {
        keys: [['Space'], ['Shift', 'Space']],
        join: '/',
        what: 'Down / up a screen',
        checks: [k(' ', 'screenDown'), k(' ', 'screenUp', true)],
      },
      {
        keys: [['Home'], ['End']],
        join: 'and',
        what: 'First page / last page',
        note: 'In Scroll mode End goes to the bottom of the column.',
        checks: [k('Home', 'first'), k('End', 'last')],
      },
      { keys: [['Esc']], join: 'or', what: 'Close the Fit menu, then leave full screen, then go back', checks: [k('Escape', 'escape')] },
      { keys: [['Enter']], join: 'or', what: 'Open the next issue', note: 'When asked after the last page. Esc stays.' },
    ],
  },
  {
    title: 'Zoom, fit and full screen',
    rows: [
      {
        keys: [['1'], ['2'], ['3'], ['4']],
        join: 'and',
        what: 'Fit page / width / height / actual size',
        checks: [k('1', 'fit'), k('2', 'fit'), k('3', 'fit'), k('4', 'fit')],
      },
      { keys: [['+'], ['−']], join: 'and', what: 'Zoom in / out', note: '1× to 5×.', checks: [k('+', 'zoomIn'), k('=', 'zoomIn'), k('-', 'zoomOut'), k('_', 'zoomOut')] },
      { keys: [['0']], join: 'or', what: 'Back to normal size', checks: [k('0', 'zoomReset')] },
      { keys: [['F'], ['F11']], join: 'or', what: 'Full screen', checks: [k('f', 'fullScreen'), k('F', 'fullScreen')] },
    ],
  },
  {
    title: 'Mouse, while reading',
    rows: [
      { keys: [['Click']], join: 'or', extra: 'left or right quarter', what: 'Previous / next page', note: 'Page mode.' },
      { keys: [['Click']], join: 'or', extra: 'middle', what: 'Hide or show the bars' },
      { keys: [['Double-click']], join: 'or', what: 'Zoom in, or back out' },
      { keys: [['Drag']], join: 'or', what: 'Move a zoomed page' },
      { keys: [['Wheel']], join: 'or', what: 'Scroll', note: 'In Page mode, turns the page once a page is at its end.' },
      { keys: [['Ctrl', 'Wheel']], join: 'or', what: 'Zoom' },
    ],
  },
  {
    title: 'In the library',
    rows: [
      { keys: [['Esc'], ['Mouse Back']], join: 'or', what: 'Go back', note: 'Clears a search first; goes up a folder; leaves a "view all" list.' },
      { keys: [['Mouse Forward']], join: 'or', what: 'Go forward' },
      { keys: [['Enter'], ['Space']], join: 'or', what: 'Open the selected cover' },
    ],
  },
];
