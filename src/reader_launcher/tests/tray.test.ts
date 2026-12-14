import { test } from 'node:test';
import assert from 'node:assert/strict';
import { comesOutOfTray, keepInTray, trayMenu } from '../src/main/tray.ts';

// Stands in for the BrowserWindow: records what was done to it, and lets a test press its close button.
function fakeWindow() {
  let listener: (event: { preventDefault(): void }) => void;
  const done: string[] = [];
  return {
    done,
    on: (_name: 'close', added: typeof listener) => void (listener = added),
    hide: () => void done.push('hide'),
    close: () => listener({ preventDefault: () => void done.push('kept open') }),
  };
}

test('closing the window hides it instead of ending the app', () => {
  const window = fakeWindow();
  keepInTray(window, () => false);
  window.close();
  assert.deepEqual(window.done, ['kept open', 'hide']);
});

test('the window closes for real once the app is quitting', () => {
  const window = fakeWindow();
  keepInTray(window, () => true);
  window.close();
  assert.deepEqual(window.done, []);
});

test('the tray menu opens the window or quits', () => {
  const done: string[] = [];
  const menu = trayMenu(() => done.push('open'), () => done.push('quit'));
  assert.deepEqual(menu.map((item) => item.label ?? item.type), ['Open', 'separator', 'Quit']);
  menu[0]!.click!();
  menu[2]!.click!();
  assert.deepEqual(done, ['open', 'quit']);
});

test('news that needs the person brings the window out of the tray; progress does not', () => {
  assert.equal(comesOutOfTray('error'), true);
  assert.equal(comesOutOfTray('placeholder'), true);
  for (const kind of ['idle', 'working', 'done'] as const) assert.equal(comesOutOfTray(kind), false, kind);
});
