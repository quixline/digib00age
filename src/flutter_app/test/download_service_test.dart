import 'dart:convert';
import 'dart:io';

import 'package:digib00age/models/downloaded_issue.dart';
import 'package:digib00age/models/matched_issue.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/matched_links.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/fakes.dart';

void main() {
  late Directory docs;
  late SettingsService settings;
  late FakeApi api;
  late DownloadService downloads;

  setUp(() async {
    docs = await useTempDocumentsDir();
    settings = await loadSettings();
    api = FakeApi();
    downloads = DownloadService(api, settings, LocalCbzService());
  });

  test('download writes the file and records it in the manifest', () async {
    final entry = await downloads.download(7, series: 'The Foundry', number: '1');

    expect(entry.localFilePath, p.join(docs.path, 'downloads', '7.cbz'));
    expect(File(entry.localFilePath).readAsBytesSync(), api.downloadBytes);
    expect(entry.pageCount, 3);

    final found = downloads.findByIssueId(7)!;
    expect(found.series, 'The Foundry');
    expect(found.number, '1');
    expect(found.localFilePath, entry.localFilePath);
  });

  test('stored format is unchanged: key and field names', () async {
    await downloads.download(7, series: 'A');

    final raw = settings.prefs.getStringList('downloaded_issues')!.single;
    expect(
        (jsonDecode(raw) as Map).keys,
        unorderedEquals([
          'issueId', 'series', 'number', 'title',
          'localFilePath', 'pageCount', 'downloadedAt',
        ]));
  });

  test('downloading the same issue again keeps a single entry', () async {
    await downloads.download(7, series: 'A');
    await downloads.download(7, series: 'A');
    await downloads.download(8, series: 'B');

    expect(downloads.list().map((d) => d.issueId), unorderedEquals([7, 8]));
  });

  test('forgetting a download leaves its file and its place', () async {
    final entry = await downloads.download(7, series: 'A');
    SyncStore(settings.prefs).saveFromServer(7, currentPage: 1, status: 'reading');

    downloads.forget(7);

    expect(downloads.list(), isEmpty);
    expect(File(entry.localFilePath).existsSync(), isTrue);
    expect(SyncStore(settings.prefs).find(7), isNotNull);
  });

  test('a moved file is named for its series, never hidden, as a CBZ', () {
    String name(String series, String? number) => DownloadedIssue(
          issueId: 1,
          series: series,
          number: number,
          localFilePath: '/app/1.cbr',
          pageCount: 1,
          downloadedAt: DateTime.utc(2026),
        ).movedName;

    expect(name('Paper Moons: Dawn', '2'), 'Paper Moons - Dawn 2.cbz');
    expect(name('.hack', null), 'hack.cbz');
    expect(name('...', null), 'Comic.cbz');
  });

  test('delete removes the file and only that manifest entry', () async {
    final seven = await downloads.download(7, series: 'A');
    final eight = await downloads.download(8, series: 'B');

    await downloads.delete(7);

    expect(File(seven.localFilePath).existsSync(), isFalse);
    expect(File(eight.localFilePath).existsSync(), isTrue);
    expect(downloads.list().single.issueId, 8);
  });

  test('delete still clears the entry when the file is already gone', () async {
    final entry = await downloads.download(7, series: 'A');
    File(entry.localFilePath).deleteSync();

    await downloads.delete(7);

    expect(downloads.list(), isEmpty);
  });

  test('deleting a download keeps a linked record', () async {
    await downloads.download(7, series: 'A');
    final store = SyncStore(settings.prefs)
      ..saveFromServer(7, currentPage: 2, status: 'reading');
    MatchedLinks(settings.prefs).put(
        const MatchedIssue(issueId: 7, fingerprint: 'moons', series: 'A'));

    await downloads.delete(7);

    expect(store.find(7)!.currentPage, 2);
  });

  test('delete of an unknown issue does nothing', () async {
    await downloads.download(7, series: 'A');

    await downloads.delete(99);

    expect(downloads.list(), hasLength(1));
  });

  test('a CBR download is rejected and leaves nothing behind', () async {
    api.downloadBytes = utf8.encode('Rar! not a zip archive');
    api.downloadExtension = '.cbr';

    await expectLater(
      downloads.download(7, series: 'A'),
      throwsA(predicate((e) => '$e'.contains('only CBZ is supported'))),
    );

    expect(File(p.join(docs.path, 'downloads', '7.cbr')).existsSync(), isFalse);
    expect(downloads.list(), isEmpty);
  });

  test('deleting a download removes sent progress and keeps unsent', () async {
    await downloads.download(7, series: 'A');
    await downloads.download(8, series: 'B');
    final store = SyncStore(settings.prefs)
      ..saveFromServer(7, currentPage: 1, status: 'reading')
      ..recordProgress(8, currentPage: 2, status: 'reading');

    await downloads.delete(7);
    await downloads.delete(8);

    expect(store.find(7), isNull);
    expect(store.find(8), isNotNull);
  });

  test('not on server is stored, and the list keeps its order', () async {
    final seven = await downloads.download(7, series: 'A');
    await downloads.download(8, series: 'B');

    downloads.update(seven.withNotOnServer(true));

    expect(downloads.findByIssueId(7)!.notOnServer, isTrue);
    expect(downloads.findByIssueId(8)!.notOnServer, isFalse);
    expect(downloads.list().map((d) => d.issueId), [7, 8]);
  });

  test('updating a removed download does not bring it back', () async {
    final seven = await downloads.download(7, series: 'A');
    await downloads.delete(7);

    downloads.update(seven);

    expect(downloads.list(), isEmpty);
  });

  test('a download stores volume and server page count', () async {
    api.onGetIssue = (id) async => serverIssue(id, volume: 2, pageCount: 4);

    final entry = await downloads.download(7, series: 'The Foundry', number: '1');

    expect((entry.volume, entry.serverPageCount), (2, 4));
    expect(downloads.findByIssueId(7)!.serverPageCount, 4);
  });

  test("a download still works when the issue can't be read", () async {
    await downloads.download(7, series: 'A');

    expect(api.issueCalls, [7]);
    expect(downloads.findByIssueId(7)!.serverPageCount, isNull);
  });
}
