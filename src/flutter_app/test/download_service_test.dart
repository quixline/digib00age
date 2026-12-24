import 'dart:convert';
import 'dart:io';

import 'package:digib00age/models/downloaded_issue.dart';
import 'package:digib00age/models/matched_issue.dart';
import 'package:digib00age/services/archive_listing.dart';
import 'package:digib00age/models/issue.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/issue_pages.dart';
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

  group('leftovers (v2.17 Item 7)', () {
    test('a download cut short and an unlisted file are deleted', () async {
      final kept = await downloads.download(7, series: 'A');
      final folder = File(kept.localFilePath).parent;
      final part = File(p.join(folder.path, '8.cbz.part'))..writeAsStringSync('x');
      final moved = File(p.join(folder.path, '9.cbr'))..writeAsStringSync('x');

      await DownloadService.deleteLeftovers(settings);

      expect(File(kept.localFilePath).existsSync(), isTrue);
      expect(part.existsSync(), isFalse);
      expect(moved.existsSync(), isFalse);
    });

    test('a download is known by its name, wherever its path says it is',
        () async {
      final kept = await downloads.download(7, series: 'A');
      downloads.update(DownloadedIssue(
        issueId: 7,
        series: 'A',
        localFilePath: '/elsewhere/downloads/7.cbz',
        pageCount: kept.pageCount,
        downloadedAt: kept.downloadedAt,
      ));

      await DownloadService.deleteLeftovers(settings);

      expect(File(kept.localFilePath).existsSync(), isTrue);
    });

    test('a damaged download list deletes nothing', () async {
      final kept = await downloads.download(7, series: 'A');
      await settings.prefs.setStringList('downloaded_issues', ['{not json']);

      await DownloadService.deleteLeftovers(settings);

      expect(File(kept.localFilePath).existsSync(), isTrue);
    });

    test('no downloads folder is no trouble', () async {
      await DownloadService.deleteLeftovers(settings);

      expect(Directory(p.join(docs.path, 'downloads')).existsSync(), isFalse);
    });
  });

  group('a download whose file is gone (v2.17 Item 10)', () {
    test('is taken off the list, keeping its unsent place', () async {
      final gone = await downloads.download(7, series: 'A');
      await downloads.download(8, series: 'B');
      SyncStore(settings.prefs)
          .recordProgress(7, currentPage: 2, status: 'reading');
      File(gone.localFilePath).deleteSync();

      await downloads.forgetMissing();

      expect(downloads.list().map((d) => d.issueId), [8]);
      expect(SyncStore(settings.prefs).find(7)?.removed, isNotNull);
    });

    test('is found by its name in the downloads folder too', () async {
      final kept = await downloads.download(7, series: 'A');
      downloads.update(DownloadedIssue(
        issueId: 7,
        series: 'A',
        localFilePath: '/elsewhere/downloads/7.cbz',
        pageCount: kept.pageCount,
        downloadedAt: kept.downloadedAt,
      ));

      await downloads.forgetMissing();

      expect(downloads.findByIssueId(7), isNotNull);
    });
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

  test("the server's issue page is kept with a download, to show offline "
      '(v2.18 Item 6)', () async {
    final pages = MemoryIssuePages();
    downloads.pages = pages;
    api.onGetIssue = (id) async => Issue.fromJson(
        {'id': id, 'series': 'The Foundry', 'summary': 'Iron and smoke.'});
    await downloads.download(7, series: 'The Foundry', number: '1');

    expect(pages.kept[7]!.json['summary'], 'Iron and smoke.');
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

  test('a moved file is named for its series, never hidden, keeping its kind',
      () {
    String name(String series, String? number, [String path = '/app/1.cbz']) =>
        DownloadedIssue(
          issueId: 1,
          series: series,
          number: number,
          localFilePath: path,
          pageCount: 1,
          downloadedAt: DateTime.utc(2026),
        ).movedName;

    expect(name('Paper Moons: Dawn', '2'), 'Paper Moons - Dawn 2.cbz');
    expect(name('.hack', null), 'hack.cbz');
    expect(name('...', null), 'Comic.cbz');
    // A CBR stays a CBR: named .cbz it would no longer be what it is (v2.9
    // Item 5).
    expect(name('Paper Moons: Dawn', '2', '/app/1.cbr'),
        'Paper Moons - Dawn 2.cbr');
    expect(name('.hack', null, '/app/1.CBR'), 'hack.cbr');
    expect(name('...', null, '/app/1.cbr'), 'Comic.cbr');
    // Anything else was only ever a download that opens as a zip.
    expect(name('A', null, '/app/1'), 'A.cbz');
    expect(name('A', null, '/app/1.part'), 'A.cbz');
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

  group('a CBR download (v2.9 Item 5)', () {
    List<int> sample(String name) =>
        File('test/fixtures/fingerprint/$name').readAsBytesSync();

    void expectNothingKept(int id) {
      expect(File(p.join(docs.path, 'downloads', '$id.cbr')).existsSync(), isFalse);
      expect(File(p.join(docs.path, 'downloads', '$id.cbr.part')).existsSync(),
          isFalse);
      expect(downloads.list(), isEmpty);
    }

    test('one the app can read is kept as a CBR', () async {
      api.downloadBytes = sample('plain_rar5.cbr');
      api.downloadExtension = '.cbr';

      final entry = await downloads.download(7, series: 'A', number: '1');

      expect(entry.localFilePath, p.join(docs.path, 'downloads', '7.cbr'));
      expect(File(entry.localFilePath).readAsBytesSync(), api.downloadBytes);
      expect(entry.pageCount, 3);
      expect(entry.fileName, 'A 1.cbr');
      expect(downloads.findByIssueId(7)!.pageCount, 3);
    });

    test('a RAR4 one is kept the same way', () async {
      api.downloadBytes = sample('plain_rar4.cbr');
      api.downloadExtension = '.cbr';

      expect((await downloads.download(7, series: 'A')).pageCount, 3);
    });

    final unreadable = (jsonDecode(
            File('test/fixtures/fingerprint/expected_rar.json')
                .readAsStringSync())['unreadable'] as Map)
        .cast<String, String>();
    for (final MapEntry(key: name, value: reason) in unreadable.entries) {
      test('$name is refused with its reason and leaves nothing behind',
          () async {
        api.downloadBytes = sample(name);
        api.downloadExtension = '.cbr';

        await expectLater(
          downloads.download(7, series: 'A'),
          throwsA(isA<ArchiveUnreadable>()
              .having((e) => e.reason.name, 'reason', reason)),
        );

        expectNothingKept(7);
      });
    }

    test("something that isn't an archive is refused as one the app can't "
        'read', () async {
      api.downloadBytes = utf8.encode('Rar! not a zip archive');
      api.downloadExtension = '.cbr';

      await expectLater(
        downloads.download(7, series: 'A'),
        throwsA(isA<ArchiveUnreadable>().having(
            (e) => e.reason, 'reason', UnreadableReason.notSupported)),
      );

      expectNothingKept(7);
    });

    test('a refused download leaves a copy already saved as it was', () async {
      await downloads.download(7, series: 'A');
      final before =
          File(p.join(docs.path, 'downloads', '7.cbz')).readAsBytesSync();
      api.downloadBytes = sample('solid_rar4.cbr');
      api.downloadExtension = '.cbr';

      await expectLater(downloads.download(7, series: 'A'),
          throwsA(isA<ArchiveUnreadable>()));

      expect(downloads.findByIssueId(7)!.pageCount, 3);
      expect(File(p.join(docs.path, 'downloads', '7.cbz')).readAsBytesSync(),
          before);
    });
  });
}
