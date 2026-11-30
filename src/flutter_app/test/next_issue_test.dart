// What comes after a downloaded issue: the server's answer when it can be asked,
// otherwise what was noted about it (v2.7 Item 4, BUG-064).
import 'dart:async';

import 'package:digib00age/models/downloaded_issue.dart';
import 'package:digib00age/models/issue.dart';
import 'package:digib00age/models/matched_issue.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/next_issue.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

DownloadedIssue download(
  int id, {
  String series = 'The Foundry',
  String? number,
  int? volume = 1,
  int? nextIssueId,
  String? nextNumber,
  bool nextChecked = true,
}) =>
    DownloadedIssue(
      issueId: id,
      series: series,
      number: number ?? '$id',
      localFilePath: '/nowhere/$id.cbz',
      pageCount: 3,
      downloadedAt: DateTime.utc(2026),
      volume: volume,
      serverPageCount: 3,
      nextIssueId: nextIssueId,
      nextNumber: nextNumber,
      nextChecked: nextChecked,
    );

void expectOffer(NextStep step, int issueId, String? number) {
  expect(step, isA<OfferIssue>());
  expect((step as OfferIssue).issueId, issueId);
  expect(step.series, 'The Foundry');
  expect(step.number, number);
}

void main() {
  group('without the server', () {
    test('#1 and #5 downloaded, #2 next: reports #2 missing and offers #5', () {
      final one = download(1, nextIssueId: 2, nextNumber: '2');

      final step = nextFromCopies(one, [download(5), one]);

      expect(step, isA<NotDownloaded>());
      expect((step as NotDownloaded).number, '2');
      expect(step.later!.issueId, 5);
    });

    test('the nearest later download is the one offered', () {
      final one = download(1, nextIssueId: 2, nextNumber: '2');

      final step = nextFromCopies(one, [download(9), download(5), one]);

      expect((step as NotDownloaded).later!.issueId, 5);
    });

    test('an earlier download is not offered', () {
      final five = download(5, nextIssueId: 6, nextNumber: '6');

      final step = nextFromCopies(five, [download(1), five]);

      expect((step as NotDownloaded).later, isNull);
    });

    test('a same-named series of another volume is not offered', () {
      final one = download(1, nextIssueId: 2, nextNumber: '2');

      final step = nextFromCopies(one, [one, download(5, volume: 2)]);

      expect((step as NotDownloaded).later, isNull);
    });

    test('another series is not offered', () {
      final one = download(1, nextIssueId: 2, nextNumber: '2');

      final step = nextFromCopies(one, [one, download(5, series: 'Other')]);

      expect((step as NotDownloaded).later, isNull);
    });

    test('a later download without a number is not offered by number', () {
      final one = download(1, nextIssueId: 2, nextNumber: '2');
      final unnumbered = DownloadedIssue(
        issueId: 5,
        series: 'The Foundry',
        localFilePath: '/nowhere/5.cbz',
        pageCount: 3,
        downloadedAt: DateTime.utc(2026),
        volume: 1,
      );

      final step = nextFromCopies(one, [one, unnumbered]);

      expect((step as NotDownloaded).later, isNull);
    });

    test('no next issue means no prompt', () {
      final one = download(1);

      expect(nextFromCopies(one, [one, download(5)]), isA<NoNext>());
    });

    test('next downloaded is offered', () {
      final one = download(1, nextIssueId: 2, nextNumber: '2');

      expectOffer(nextFromCopies(one, [one, download(2)]), 2, '2');
    });

    test('a matched copy is offered as the next issue', () {
      final one = download(1, nextIssueId: 2, nextNumber: '2');
      const matched = MatchedIssue(
          issueId: 2, fingerprint: 'two', series: 'The Foundry', number: '2');

      expectOffer(nextFromCopies(one, [one, matched]), 2, '2');
    });

    test('a matched copy is the later one offered', () {
      const one = MatchedIssue(
        issueId: 1,
        fingerprint: 'one',
        series: 'The Foundry',
        number: '1',
        volume: 1,
        nextIssueId: 2,
        nextNumber: '2',
        nextChecked: true,
      );
      const five = MatchedIssue(
          issueId: 5,
          fingerprint: 'five',
          series: 'The Foundry',
          number: '5',
          volume: 1);

      final step = nextFromCopies(one, [one, download(9), five]);

      expect((step as NotDownloaded).later!.issueId, 5);
    });

    test('not yet checked behaves as before', () {
      final one = download(1, nextChecked: false);

      expectOffer(
          nextFromCopies(one, [download(5, volume: 2), one]), 5, '5');
      expect(nextFromCopies(one, [one]), isA<NoNext>());
    });
  });

  group('with the services', () {
    late SettingsService settings;
    late FakeApi api;
    late DownloadService downloads;
    late SyncService sync;

    setUp(() async {
      settings = await loadSettings({
        'downloaded_issues': [manifestEntry(1), manifestEntry(5, number: '5')],
      });
      api = FakeApi();
      downloads = DownloadService(api, settings, LocalCbzService());
      sync = SyncService(api, SyncStore(settings.prefs), settings, downloads);
    });

    /// A server where #1 is followed by issue 2, numbered 2.
    void serverHas({int? nextIssueId = 2}) {
      api.onGetIssue = (id) async => id == 1
          ? serverIssue(1, nextIssueId: nextIssueId, volume: 1)
          : serverIssue(id, number: '$id', volume: 1);
    }

    test('a check notes what comes next', () async {
      serverHas();

      await sync.check(1);

      final noted = downloads.findByIssueId(1)!;
      expect(noted.nextChecked, isTrue);
      expect(noted.nextIssueId, 2);
      expect(noted.nextNumber, '2');
    });

    test('a check notes that nothing comes next', () async {
      serverHas(nextIssueId: null);

      await sync.check(1);

      final noted = downloads.findByIssueId(1)!;
      expect(noted.nextChecked, isTrue);
      expect(noted.nextIssueId, isNull);
    });

    test('a failed number fetch leaves it unchecked', () async {
      api.onGetIssue = (id) async => id == 1
          ? serverIssue(1, nextIssueId: 2)
          : throw ApiException(500, '');

      await sync.check(1);

      expect(downloads.findByIssueId(1)!.nextChecked, isFalse);
      expect(downloads.findByIssueId(1)!.nextIssueId, isNull);
    });

    test('a failed number fetch keeps what is already known of the same issue',
        () async {
      serverHas();
      await sync.check(1);
      api.onGetIssue = (id) async => id == 1
          ? serverIssue(1, nextIssueId: 2)
          : throw ApiException(500, '');

      await sync.check(1);

      expect(downloads.findByIssueId(1)!.nextChecked, isTrue);
      expect(downloads.findByIssueId(1)!.nextNumber, '2');
    });

    test('what comes next survives the other changes to the record', () async {
      serverHas();
      await sync.check(1);
      api.onGetIssue = (_) async => throw ApiException(404, '');

      await sync.check(1);

      final noted = downloads.findByIssueId(1)!;
      expect(noted.notOnServer, isTrue);
      expect(noted.nextIssueId, 2);
      expect(noted.nextChecked, isTrue);
    });

    test('a different comic notes nothing', () async {
      api.onGetIssue = (id) async =>
          serverIssue(id, series: 'Other', pageCount: 9, nextIssueId: 2);
      downloads.update(download(1, nextChecked: false));

      await sync.check(1);

      expect(downloads.findByIssueId(1)!.nextChecked, isFalse);
      expect(api.issueCalls, [1]);
    });

    test('opening does not wait for the next issue', () async {
      final number = Completer<Issue>();
      api.onGetIssue = (id) async =>
          id == 1 ? serverIssue(1, nextIssueId: 2) : number.future;

      await sync.openCheck(1);
      number.complete(serverIssue(2, number: '2'));
      await pumpEventQueue();

      expect(downloads.findByIssueId(1)!.nextNumber, '2');
    });

    test("the server's next wins when reachable", () async {
      downloads.update(download(1, nextIssueId: 5, nextNumber: '5'));
      serverHas();

      expectOffer(await sync.nextAfter(1), 2, '2');
    });

    test('no next on the server means no prompt', () async {
      serverHas(nextIssueId: null);

      expect(await sync.nextAfter(1), isA<NoNext>());
    });

    test('the next issue is offered even if its number cannot be read',
        () async {
      api.onGetIssue = (id) async => id == 1
          ? serverIssue(1, nextIssueId: 2)
          : throw ApiException(500, '');

      expectOffer(await sync.nextAfter(1), 2, null);
    });

    test('an unreachable server leaves it to what was noted', () async {
      downloads.update(download(1, nextIssueId: 2, nextNumber: '2'));

      final step = await sync.nextAfter(1);

      expect((step as NotDownloaded).number, '2');
    });

    test('a slow server is not waited for', () async {
      downloads.update(download(1, nextIssueId: 5, nextNumber: '5'));
      api.onGetIssue = (_) => Completer<Issue>().future;

      final step =
          await sync.nextAfter(1, limit: const Duration(milliseconds: 10));

      expectOffer(step, 5, '5');
    });

    test('a removed download has no next', () async {
      expect(await sync.nextAfter(99), isA<NoNext>());
    });
  });

  group('downloading', () {
    late DownloadService downloads;
    late FakeApi api;

    setUp(() async {
      await useTempDocumentsDir();
      final settings = await loadSettings();
      api = FakeApi();
      downloads = DownloadService(api, settings, LocalCbzService());
    });

    test('a download notes what comes next', () async {
      api.onGetIssue = (id) async => id == 1
          ? serverIssue(1, nextIssueId: 2)
          : serverIssue(id, number: '2');

      await downloads.download(1, series: 'The Foundry', number: '1');

      final noted = downloads.findByIssueId(1)!;
      expect(noted.nextChecked, isTrue);
      expect(noted.nextIssueId, 2);
      expect(noted.nextNumber, '2');
    });
  });
}
