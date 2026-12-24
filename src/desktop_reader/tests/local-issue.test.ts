// The issue page of a comic on this PC (v2.18 Item 6b).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { folderOf, languageName, localIssueLine, localIssueTitle, localReadLabel, onThisPcLine, ratedLine, serverOnlyNote } from '../src/renderer/src/local/localissue.ts';
import { detailKey, localIssueDetail } from '../src/renderer/src/shell/screens.ts';
import { spotKey } from '../src/renderer/src/shell/history.ts';
import type { ComicInfo, LocalFile } from '../src/shared/types.ts';

const INFO: ComicInfo = {
  series: 'Judge Dredd', number: '1', title: 'The Cursed Earth', volume: null, publisher: 'Rebellion', year: 2016, format: 'Limited Series',
  genres: ['Action'], writer: 'Pat Mills', artist: 'Mike McMahon', summary: 'Across the wastes.', ageRating: 'Teen', language: 'en', pageCount: 30,
};
const file = (over: Partial<LocalFile> = {}): LocalFile => ({
  location: 'D:\\Comics\\Dredd\\Cursed Earth 01.cbz', title: 'Cursed Earth 01', fileName: 'Cursed Earth 01.cbz', where: 'On this PC · D:\\Comics', status: 'deviceOnly', issueId: null, fromServer: null,
  folder: 'D:\\Comics', path: 'Dredd', opened: false, size: 64_000_000, pageCount: 32, cover: null, fingerprint: 'f'.repeat(64), currentPage: 0, readState: 'unread', lastReadAt: null,
  supported: true, checking: false, missing: false, unreadable: null, comicInfo: INFO, added: null, ...over,
});

test('the heading is what the ComicInfo says, or the card title without one', () => {
  assert.equal(localIssueTitle(file()), 'Judge Dredd: The Cursed Earth #1');
  assert.equal(localIssueTitle(file({ comicInfo: null })), 'Cursed Earth 01');
  assert.equal(localIssueTitle(file({ comicInfo: { ...INFO, series: null, title: null } })), 'Cursed Earth 01');
});

test('the line under it is publisher, year and the language by name', () => {
  assert.equal(localIssueLine(INFO), 'Rebellion · 2016 · English');
  assert.equal(localIssueLine({ ...INFO, publisher: null, language: 'zz-not-a-code!' }), '2016 · zz-not-a-code!');
  assert.equal(localIssueLine(null), '');
  assert.equal(languageName(null), null);
});

test('the ON THIS PC box says the folder, the size and how it stands with the server', () => {
  assert.equal(folderOf('D:\\Comics\\Dredd\\a.cbz'), 'D:\\Comics\\Dredd');
  assert.equal(folderOf('/home/me/a.cbz'), '/home/me');
  assert.equal(onThisPcLine(file(), true), 'D:\\Comics\\Dredd · 61 MB · Device only');
  assert.equal(onThisPcLine(file(), false), 'D:\\Comics\\Dredd · 61 MB', 'no server: nothing to stand with');
  assert.equal(onThisPcLine(file({ status: 'serverAndDevice', size: null }), true), 'D:\\Comics\\Dredd · Server + Device');
});

test('the grey note says favourites, ratings and the queue are the server’s, and why they aren’t here', () => {
  assert.match(serverOnlyNote(file(), true), /kept on your server\. This comic isn't in your server library\.$/);
  assert.match(serverOnlyNote(file(), false), /No server is connected\.$/);
  assert.match(serverOnlyNote(file({ status: 'serverAndDevice' }), true), /can't be reached right now/);
  assert.match(serverOnlyNote(file({ status: 'notChecked' }), true), /hasn't been compared/);
});

test('rated and page count, and the Read button in the server page’s words', () => {
  assert.equal(ratedLine(file()), 'Rated: Teen · 32 pages', 'the file’s own count first');
  assert.equal(ratedLine(file({ comicInfo: null, pageCount: null })), 'Rated: Unrated');
  assert.equal(ratedLine(file({ pageCount: null })), 'Rated: Teen · 30 pages');
  assert.deepEqual(['unread', 'reading', 'read'].map((s) => localReadLabel(file({ readState: s as LocalFile['readState'] }))), ['Start Reading', 'Continue Reading', 'Read Again']);
});

test('Issue page opens the server’s page for a comic it has while it can be reached, and the comic’s own otherwise', () => {
  assert.deepEqual(localIssueDetail({ location: 'a', issueId: 7 }, true), { kind: 'issue', id: 7 });
  assert.deepEqual(localIssueDetail({ location: 'a', issueId: 7 }, false), { kind: 'local', location: 'a' });
  assert.deepEqual(localIssueDetail({ location: 'a', issueId: null }, true), { kind: 'local', location: 'a' });
  assert.equal(detailKey({ kind: 'local', location: 'a' }), 'la');
  const over = (d: { kind: 'local'; location: string }) => spotKey({ screen: { kind: 'local' }, detail: [d] });
  assert.notEqual(over({ kind: 'local', location: 'a' }), over({ kind: 'local', location: 'b' }), 'two comics are two steps');
});
