// The Keyboard shortcuts window (v2.14 Item 14): the reader's keys listed there are the ones that work, and the menus' keys
// are read from the menu itself.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { keyCaps, menuShortcuts } from '../src/main/shortcuts.ts';
import { commandFor, type Command } from '../src/renderer/src/reader/keys.ts';
import { READER_GROUPS } from '../src/renderer/src/shortcuts-data.ts';

const press = (key: string, shiftKey = false) => ({ key, shiftKey, ctrlKey: false, altKey: false, metaKey: false });
const rows = READER_GROUPS.flatMap((group) => group.rows);

test('every key the list says does something does what it says', () => {
  for (const row of rows) {
    for (const { press: p, command } of row.checks ?? []) {
      assert.equal(commandFor(press(p.key, p.shiftKey))?.type, command, `${p.key} (${row.what})`);
    }
  }
});

test('every command the reader has a key for is in the list', () => {
  const COMMANDS: Command['type'][] = ['next', 'previous', 'first', 'last', 'down', 'up', 'screenDown', 'screenUp', 'zoomIn', 'zoomOut', 'zoomReset', 'fit', 'fullScreen', 'escape'];
  const listed = new Set(rows.flatMap((row) => (row.checks ?? []).map((c) => c.command)));
  for (const command of COMMANDS) assert.ok(listed.has(command), `${command} has a key but isn't on the list`);
});

test('every key the reader answers to is on the list', () => {
  // All the single keys on a keyboard: any that work must be listed, so a new key can't be added without the list.
  const listed = new Set(rows.flatMap((row) => (row.checks ?? []).map((c) => `${c.press.key}|${c.press.shiftKey ?? false}`)));
  const candidates = ['ArrowRight', 'ArrowLeft', 'ArrowUp', 'ArrowDown', 'PageUp', 'PageDown', 'Home', 'End', 'Escape', 'Enter', 'Tab', 'Backspace', 'Delete', 'F1', 'F11', ' ', ...'abcdefghijklmnopqrstuvwxyz0123456789+-=_'.split('')];
  for (const key of candidates) {
    for (const shiftKey of [false, true]) {
      const upper = key.length === 1 ? key.toUpperCase() : key;
      if (commandFor(press(key, shiftKey)) || commandFor(press(upper, shiftKey))) {
        const named = [key, upper].some((k) => listed.has(`${k}|${shiftKey}`));
        // A letter or symbol is listed by its own press, or by its lower- or upper-case twin.
        assert.ok(named || [key, upper].some((k) => listed.has(`${k}|false`)), `${key} (shift ${shiftKey}) works but isn't on the list`);
      }
    }
  }
});

test('the key caps of a menu accelerator', () => {
  assert.deepEqual(keyCaps('CommandOrControl+O'), ['Ctrl', 'O']);
  assert.deepEqual(keyCaps('CommandOrControl+Plus'), ['Ctrl', '+']);
  assert.deepEqual(keyCaps('CommandOrControl+-'), ['Ctrl', '-']);
  assert.deepEqual(keyCaps('CommandOrControl+,'), ['Ctrl', ',']);
  assert.deepEqual(keyCaps('Alt+F4'), ['Alt', 'F4']);
  assert.deepEqual(keyCaps('F1'), ['F1']);
});

test('the menus\' keys come from the menu, for the platform', () => {
  const windows = menuShortcuts('win32');
  const linux = menuShortcuts('linux');
  const find = (list: ReturnType<typeof menuShortcuts>, what: string) => list.find((s) => s.what === what)?.keys.join('+');
  assert.equal(find(windows, 'Open file'), 'Ctrl+O');
  assert.equal(find(windows, 'Local files'), 'Ctrl+L');
  assert.equal(find(windows, 'Settings'), 'Ctrl+,');
  assert.equal(find(windows, 'This list'), 'F1');
  assert.equal(find(windows, 'Exit'), 'Alt+F4');
  assert.equal(find(linux, 'Exit'), 'Ctrl+Q');
});

test('plain keys, which are the reader\'s, are not repeated among the menus\'', () => {
  const what = menuShortcuts('win32').map((s) => s.what);
  for (const plain of ['Fit page', 'Fit width', 'Fit height', 'Full screen']) assert.ok(!what.includes(plain), plain);
});
