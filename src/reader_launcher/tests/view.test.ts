import { test } from 'node:test';
import assert from 'node:assert/strict';
import { describeStatus, readerField } from '../src/renderer/src/view.ts';

const MB = 1024 ** 2;

test('waiting for a comic', () => {
  assert.deepEqual(describeStatus({ kind: 'idle' }, null), {
    error: false,
    heading: 'Waiting for a comic',
    detail: 'Click Read in your library, with "Reader Launcher" chosen.',
    progress: null,
    offerChoose: false,
    waiting: '',
  });
});

test('downloading shows how far it has got', () => {
  const view = describeStatus(
    { kind: 'working', text: 'Downloading Alpha #1', received: 48 * MB, total: 126 * MB },
    null,
  );
  assert.equal(view.heading, 'Downloading Alpha #1');
  assert.equal(view.detail, '48 MB of 126 MB');
  assert.deepEqual(view.progress, { value: 48 * MB, max: 126 * MB });
});

test('downloading with no known size shows a bar with no end', () => {
  const started = describeStatus({ kind: 'working', text: 'Downloading Alpha #1' }, null);
  assert.equal(started.detail, '');
  assert.deepEqual(started.progress, { value: null, max: null });
  const going = describeStatus({ kind: 'working', text: 'Downloading Alpha #1', received: 3 * MB }, null);
  assert.equal(going.detail, '3 MB');
});

for (const path of ['C:\\Program Files\\CDisplayEx\\CDisplayEx.exe', '/usr/bin/CDisplayEx']) {
  test(`handed over names the program: ${path}`, () => {
    const view = describeStatus({ kind: 'done', text: 'Opened Alpha #1' }, path);
    assert.equal(view.heading, 'Opened Alpha #1');
    assert.equal(view.detail, 'In CDisplayEx. This window then goes to the tray.');
  });
}

test('an error is headed as one and gives the reason', () => {
  const view = describeStatus({ kind: 'error', text: "The server didn't answer." }, null);
  assert.equal(view.error, true);
  assert.equal(view.heading, "Couldn't open that comic");
  assert.equal(view.detail, "The server didn't answer.");
});

test('with no reader program it offers to choose one', () => {
  const view = describeStatus({ kind: 'placeholder', title: 'Alpha #1', page: 5 }, null);
  assert.equal(view.heading, "The built-in reader isn't here yet");
  assert.equal(view.detail, 'It would open Alpha #1 at page 5. Choose a reader program to read it now.');
  assert.equal(view.offerChoose, true);
});

test('links waiting behind a download are counted, apart from the progress so they can stand out', () => {
  const one = describeStatus({ kind: 'working', text: 'Downloading Alpha #1', received: 3 * MB, queued: 1 }, null);
  assert.equal(one.detail, '3 MB');
  assert.equal(one.waiting, '1 more waiting');
  const two = describeStatus({ kind: 'working', text: 'Downloading Alpha #1', queued: 2 }, null);
  assert.equal(two.detail, '');
  assert.equal(two.waiting, '2 more waiting');
  const none = describeStatus({ kind: 'working', text: 'Downloading Alpha #1', received: 3 * MB }, null);
  assert.equal(none.waiting, '');
});

test('the reader program box says where the program is, and Clear is for a chosen one', () => {
  assert.deepEqual(readerField({ externalReader: null, trustedServers: [], theme: 'auto' }), { text: 'None chosen', canClear: false });
  assert.deepEqual(readerField({ externalReader: '/opt/reader', trustedServers: [], theme: 'auto' }), { text: '/opt/reader', canClear: true });
  assert.deepEqual(
    readerField({ externalReader: '/usr/bin/digib00age-reader', trustedServers: [], theme: 'auto', defaultReader: true }),
    { text: '/usr/bin/digib00age-reader', canClear: false },
  );
});
