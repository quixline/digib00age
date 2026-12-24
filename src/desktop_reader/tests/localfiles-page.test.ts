// What the Local files page does with its comics (v2.12 Item 6 step 4).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  applyChange, cardLine, fileCount, filterFiles, levelAt, matchesQuery, parentOf, pillsFor, placePercent, placeWords, replaceFile,
  ROOT, sizeWords, statusNote, trail, placeName, itemCount,
} from '../src/renderer/src/local/localfiles.ts';
import type { LocalChange, LocalFile, LocalFolder, LocalSnapshot } from '../src/shared/types.ts';

const file = (name: string, over: Partial<LocalFile> = {}): LocalFile => ({
  location: `D:\\Comics\\${name}`, title: name.replace(/\.cb[rz]$/, ''), fileName: name, where: 'On this PC · D:\\Comics', status: 'notChecked', issueId: null, fromServer: null, folder: 'D:\\Comics', path: '',
  opened: false, size: 50_000_000, pageCount: 24, cover: `dgb-local://covers/${'a'.repeat(64)}`, fingerprint: 'f'.repeat(64), currentPage: 0, readState: 'unread', lastReadAt: null,
  supported: true, checking: false, missing: false, unreadable: null, comicInfo: null, added: null, ...over,
});
const folder = (tree: string, over: Partial<LocalFolder> = {}): LocalFolder => ({ tree, name: tree, fileCount: 0, reachable: true, scanning: false, found: 0, checkedAt: 1, ...over });

test('a change swaps in the cards that were read and replaces the folders and counts', () => {
  const a = file('a.cbz', { checking: true, cover: null });
  const b = file('b.cbz');
  const snap: LocalSnapshot = { files: [a, b], folders: [], scanning: true, pending: 2, working: true };
  const read = { ...a, checking: false, pageCount: 9 };
  const change: LocalChange = { cards: [read], folders: [folder('D:\\Comics')], scanning: false, pending: 1, reload: false };
  const next = applyChange(snap, change);
  assert.deepEqual(next.files.map((f) => f.pageCount), [9, 24]);
  assert.deepEqual([next.scanning, next.pending, next.folders.length], [false, 1, 1]);
  assert.equal(applyChange(snap, { ...change, cards: [] }).files, snap.files, 'nothing to swap: the list is the same one');
  assert.equal(replaceFile(snap, { ...b, readState: 'read' }).files[1].readState, 'read');
});

test('with no server there are no pills; with one there is All and each answer that has comics', () => {
  const files = [file('a.cbz'), file('b.cbz'), file('c.cbr', { status: null, unreadable: { short: "Can't be opened yet", sentence: 's', hint: null } })];
  assert.deepEqual(pillsFor(files, false), []);
  assert.deepEqual(pillsFor(files, true).map((p) => [p.id, p.count]), [['all', 3], ['notChecked', 2]]);
  const mixed = [file('a.cbz', { status: 'serverAndDevice' }), file('b.cbz', { status: 'deviceOnly' }), file('c.cbz')];
  assert.deepEqual(pillsFor(mixed, true).map((p) => p.label), ['All', 'Server + Device', 'Device only', 'Not checked yet']);
  assert.deepEqual(pillsFor([], true), []);
});

test('a search needs every word, in the title, the file name or where it is; a pill narrows to its answer', () => {
  const a = file('Saltmarsh 02.cbz', { path: 'Saltmarsh' });
  const b = file('Paper Wolves 01.cbz', { path: 'Indie/Wolves', status: 'deviceOnly' });
  assert.equal(matchesQuery(a, 'salt 02'), true);
  assert.equal(matchesQuery(a, 'salt wolves'), false);
  assert.equal(matchesQuery(b, 'INDIE'), true, 'the folders it is in');
  assert.equal(matchesQuery(b, '   '), true);
  assert.deepEqual(filterFiles([a, b], 'deviceOnly', '').map((f) => f.fileName), ['Paper Wolves 01.cbz']);
  assert.deepEqual(filterFiles([a, b], 'all', 'wolves').map((f) => f.fileName), ['Paper Wolves 01.cbz']);
  assert.equal(fileCount(1290), '1,290 Files');
  assert.equal(fileCount(1), '1 File');
});

test('the line under a card says how far you are with no server, and where the comic is with one', () => {
  const part = file('p.cbz', { readState: 'reading', currentPage: 8 });
  assert.deepEqual(cardLine(part, false), { text: 'Page 9 of 24', tone: 'progress' });
  assert.deepEqual(cardLine(file('u.cbz'), false), { text: 'Unread', tone: 'unread' });
  assert.deepEqual(cardLine(file('r.cbz', { readState: 'read', currentPage: 23 }), false), { text: 'Read', tone: 'read' });
  assert.deepEqual(cardLine(part, true), { text: 'Not checked yet', tone: 'notChecked' });
  assert.deepEqual(cardLine(file('s.cbz', { status: 'serverAndDevice' }), true), { text: 'Server + Device', tone: 'both' });
  assert.deepEqual(cardLine(file('m.cbz', { missing: true }), true), { text: "Can't find this file", tone: 'problem' });
  assert.deepEqual(cardLine(file('c.cbr', { unreadable: { short: "Can't be opened yet", sentence: 's', hint: null } }), false), { text: "Can't be opened yet", tone: 'problem' });
  assert.deepEqual(cardLine(file('k.cbz', { checking: true }), false), { text: 'Reading…', tone: 'checking' });
  assert.equal(placePercent(part), 38);
  assert.equal(placePercent(file('u.cbz')), 0);
  assert.equal(placeWords(file('x.cbz', { readState: 'reading', currentPage: 99, pageCount: 24 })), 'Page 24 of 24', 'never past the last page');
});

test('sizes are said as a person would', () => {
  assert.equal(sizeWords(null), null);
  assert.equal(sizeWords(0), null);
  assert.equal(sizeWords(2048), '2 KB');
  assert.equal(sizeWords(48 * 1024 * 1024), '48 MB');
  assert.equal(sizeWords(1.5 * 1024 * 1024), '1.5 MB');
  assert.equal(sizeWords(3 * 1024 ** 3), '3 GB');
});

test('the panel says how the comic stands in the words of the boards', () => {
  assert.match(statusNote(file('a.cbz'), false).text, /kept on this PC only/);
  assert.equal(statusNote(file('a.cbz'), true).title, 'Not checked yet.');
  assert.equal(statusNote(file('a.cbz', { missing: true }), true).tone, 'warn');
  assert.match(statusNote(file('a.cbz', { missing: true }), true).text, /found again at the next check/);
  const cbr = statusNote(file('a.cbr', { unreadable: { short: "Can't be opened yet", sentence: '.cbr comics are listed.', hint: 'It opens once support arrives.' } }), false);
  assert.deepEqual([cbr.title, cbr.text], ["Can't be opened yet.", '.cbr comics are listed. It opens once support arrives.']);
});

test('Folder view: the root holds each watched folder and the comics opened on their own; each level folders first, A to Z', () => {
  const files = [
    file('z.cbz', { folder: 'D:\\Comics', path: '' }),
    file('s2.cbz', { folder: 'D:\\Comics', path: 'Saltmarsh', cover: null }),
    file('s10.cbz', { folder: 'D:\\Comics', path: 'Saltmarsh' }),
    file('deep.cbz', { folder: 'D:\\Comics', path: 'Saltmarsh/Extras' }),
    file('b.cbz', { folder: 'D:\\Comics', path: 'Alpha' }),
    file('e.cbz', { folder: 'E:\\Novels', path: '' }),
    file('solo.cbz', { folder: null, opened: true }),
  ];
  const folders = [folder('E:\\Novels'), folder('D:\\Comics')];
  const root = levelAt(files, folders, ROOT);
  assert.deepEqual(root.map((i) => (i.kind === 'folder' ? `[${i.name}:${i.count}]` : i.file.fileName)), ['[D:\\Comics:5]', '[E:\\Novels:1]', 'solo.cbz']);
  const top = levelAt(files, folders, { tree: 'D:\\Comics', sub: '' });
  assert.deepEqual(top.map((i) => (i.kind === 'folder' ? `[${i.name}:${i.count}]` : i.file.fileName)), ['[Alpha:1]', '[Saltmarsh:3]', 'z.cbz']);
  const salt = top.find((i) => i.kind === 'folder' && i.name === 'Saltmarsh');
  assert.ok(salt && salt.kind === 'folder' && salt.cover, 'a cover from a comic under it');
  const inside = levelAt(files, folders, { tree: 'D:\\Comics', sub: 'Saltmarsh' });
  assert.deepEqual(inside.map((i) => (i.kind === 'folder' ? `[${i.name}:${i.count}]` : i.file.fileName)), ['[Extras:1]', 's2.cbz', 's10.cbz']);
  assert.deepEqual(parentOf({ tree: 'D:\\Comics', sub: 'Saltmarsh/Extras' }), { tree: 'D:\\Comics', sub: 'Saltmarsh' });
  assert.deepEqual(parentOf({ tree: 'D:\\Comics', sub: 'Saltmarsh' }), { tree: 'D:\\Comics', sub: '' });
  assert.deepEqual(parentOf({ tree: 'D:\\Comics', sub: '' }), ROOT);
  assert.equal(parentOf(ROOT), null);
  assert.equal(trail({ tree: 'D:\\Comics', sub: 'Saltmarsh/Extras' }), 'LOCAL FILES › D:\\Comics › Saltmarsh › Extras');
  assert.equal(trail(ROOT), 'LOCAL FILES');
  assert.equal(placeName({ tree: 'D:\\Comics', sub: '' }), 'Comics');
  assert.equal(itemCount(5), '5 Items');
});

test('a folder that can\'t be reached still stands at the root, and says so', () => {
  const root = levelAt([], [folder('Z:\\Gone', { reachable: false })], ROOT);
  assert.equal(root.length, 1);
  assert.ok(root[0].kind === 'folder' && root[0].reachable === false);
});
