// The words Manage folders and the drop overlay use (v2.12 Item 6 step 3).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { addFolderMessage, checkedAgo, dropMessage, folderLine, plainError } from '../src/renderer/src/local/folders.ts';
import type { LocalFolder } from '../src/shared/types.ts';

const folder = (over: Partial<LocalFolder> = {}): LocalFolder => ({ tree: 'D:\\Comics', name: 'Comics', fileCount: 1204, reachable: true, scanning: false, found: 0, checkedAt: 1_000_000, ...over });
const NOW = 1_000_000 + 120_000;

test('a folder says how many comics it holds and when it was last listed', () => {
  assert.equal(folderLine(folder(), NOW), '1,204 comics · checked 2 minutes ago');
  assert.equal(folderLine(folder({ fileCount: 1 }), NOW), '1 comic · checked 2 minutes ago');
  assert.equal(folderLine(folder({ checkedAt: null, fileCount: 0 }), NOW), '0 comics · waiting to be checked');
});

test('a folder being listed says how far it has got, and one that is gone says so', () => {
  assert.equal(folderLine(folder({ scanning: true, found: 312 }), NOW), 'Scanning… 312 comics found so far');
  assert.equal(folderLine(folder({ scanning: true, found: 1 }), NOW), 'Scanning… 1 comic found so far');
  assert.equal(folderLine(folder({ reachable: false }), NOW), "Can't be reached. Is the drive connected?");
});

test('how long ago is in the words a person would use', () => {
  const at = 5_000_000;
  const ago = (ms: number) => checkedAgo(at, at + ms);
  assert.equal(ago(0), 'just now');
  assert.equal(ago(30_000), 'just now');
  assert.equal(ago(60_000), 'a minute ago');
  assert.equal(ago(5 * 60_000), '5 minutes ago');
  assert.equal(ago(60 * 60_000), 'an hour ago');
  assert.equal(ago(3 * 3_600_000), '3 hours ago');
  assert.equal(ago(24 * 3_600_000), 'a day ago');
  assert.equal(ago(4 * 86_400_000), '4 days ago');
  assert.equal(checkedAgo(at, at - 5000), 'just now', 'a clock that went backwards');
});

test('adding a folder only has something to say when it was already there', () => {
  assert.equal(addFolderMessage({ result: 'added' }), null);
  assert.equal(addFolderMessage({ result: 'cancelled' }), null);
  assert.match(addFolderMessage({ result: 'alreadyIncluded' })!, /already included/);
});

test('a drop says nothing when it worked, and why when it did not', () => {
  assert.equal(dropMessage({ taken: 3, refused: 0 }), null);
  assert.match(dropMessage({ taken: 0, refused: 2 })!, /Only \.cbz and \.cbr comics/);
  assert.equal(dropMessage({ taken: 0, refused: 0 }) !== null, true, 'a drop of nothing is still answered');
  assert.equal(dropMessage({ taken: 2, refused: 1 }), '1 file was not a comic and was left out.');
  assert.equal(dropMessage({ taken: 2, refused: 3 }), '3 files were not comics and were left out.');
});

test("an error from the app is shown as the sentence it was, without the bridge's wrapping", () => {
  assert.equal(plainError(new Error("Error invoking remote method 'addFolder': Error: The library can't be kept on this PC right now.")), "The library can't be kept on this PC right now.");
  assert.equal(plainError(new Error('plain')), 'plain');
  assert.equal(plainError(new Error('')), "That didn't work.");
});
