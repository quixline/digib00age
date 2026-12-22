import 'dart:async';
import 'dart:convert';

import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/issue_check.dart';
import 'package:digib00age/models/matched_issue.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/matched_links.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  late SettingsService settings;
  late FakeApi api;
  late SyncStore store;
  late DownloadService downloads;
  late SyncService service;

  setUp(() async {
    settings = await loadSettings({
      'downloaded_issues': [manifestEntry(7), manifestEntry(8)],
    });
    // The server has the same comics unless a test says otherwise.
    api = FakeApi()..onGetIssue = (id) async => serverIssue(id);
    store = SyncStore(settings.prefs);
    downloads = DownloadService(api, settings, LocalCbzService());
    service = SyncService(api, store, settings, downloads);
  });

  Map<String, dynamic> result(int id, String outcome, {int? page, String? status}) => {
        'issue_id': id,
        'outcome': outcome,
        'current_page': ?page,
        'status': ?status,
      };

  PendingProgressSnapshot stored(int issueId) {
    final all = settings.prefs.getStringList('pending_progress')!;
    final json = all
        .map((s) => jsonDecode(s) as Map<String, dynamic>)
        .firstWhere((j) => j['issueId'] == issueId);
    return PendingProgressSnapshot(
        json['currentPage'] as int, json['status'] as String, json['syncedAt'] != null);
  }

  test('nothing dirty: no request, last-synced time still updates', () async {
    final outcome = await service.syncNow();

    expect(api.syncPayloads, isEmpty);
    expect((outcome.pushed, outcome.serverWon, outcome.failed), (0, 0, 0));
    expect(service.lastSyncedAt, isNotNull);
  });

  test('with no server set, nothing is sent and it all waits (v2.17 Item 6)',
      () async {
    store.recordProgress(7, currentPage: 4, status: 'reading');
    api.baseUrl = '';

    final outcome = await service.syncNow();

    expect(outcome.pushed, 0);
    expect(api.syncPayloads, isEmpty);
    expect(api.issueCalls, isEmpty);
    expect(store.dirtyItems(), hasLength(1));
  });

  test("a new server address drops only streamed issues' unsent places "
      '(v2.17 Item 8)', () async {
    MatchedLinks(settings.prefs).put(
        const MatchedIssue(issueId: 21, fingerprint: 'moons', series: 'A'));
    for (final id in [7, 8, 20, 21]) {
      store.recordProgress(id, currentPage: 4, status: 'reading');
    }
    await downloads.delete(8);

    SyncService.forgetStreamed(settings);

    expect(store.dirtyItems().map((p) => p.issueId), unorderedEquals([7, 8, 21]));
  });

  test('sends each dirty item with the server field names', () async {
    store.recordProgress(7, currentPage: 4, status: 'reading');
    api.onSync = (_) async => {
          'results': [result(7, 'client_applied', page: 4, status: 'reading')]
        };

    await service.syncNow();

    final item = (api.syncPayloads.single['items'] as List).single as Map<String, dynamic>;
    expect(item.keys, unorderedEquals(['issue_id', 'current_page', 'status', 'updated_at']));
    expect(item['issue_id'], 7);
    expect(item['current_page'], 4);
    expect(item['status'], 'reading');
    expect(DateTime.parse(item['updated_at'] as String).isUtc, isTrue);
  });

  test('client_applied: item is marked synced and counted as pushed', () async {
    store.recordProgress(7, currentPage: 4, status: 'reading');
    api.onSync = (_) async => {
          'results': [result(7, 'client_applied', page: 4, status: 'reading')]
        };

    final outcome = await service.syncNow();

    expect((outcome.pushed, outcome.serverWon, outcome.failed), (1, 0, 0));
    expect(store.dirtyItems(), isEmpty);
    expect(service.lastSyncedAt, isNotNull);
  });

  test('server_kept: the server page and status replace the local ones', () async {
    store.recordProgress(7, currentPage: 4, status: 'reading');
    api.onSync = (_) async => {
          'results': [result(7, 'server_kept', page: 20, status: 'read')]
        };

    final outcome = await service.syncNow();

    expect((outcome.pushed, outcome.serverWon, outcome.failed), (0, 1, 0));
    expect(store.dirtyItems(), isEmpty);
    expect(stored(7).page, 20);
    expect(stored(7).status, 'read');
  });

  test('not_found for a download stops retrying and keeps the page', () async {
    store.recordProgress(7, currentPage: 4, status: 'reading');
    api.onSync = (_) async => {
          'results': [result(7, 'not_found')]
        };

    final outcome = await service.syncNow();
    await service.syncNow();

    expect((outcome.pushed, outcome.serverWon, outcome.failed), (0, 0, 1));
    expect(downloads.findByIssueId(7)!.notOnServer, isTrue);
    expect(store.dirtyItems().single.currentPage, 4);
    expect(api.syncPayloads, hasLength(1));
  });

  test('not_found without a download drops the record', () async {
    store.recordProgress(99, currentPage: 4, status: 'reading');
    api.onSync = (_) async => {
          'results': [result(99, 'not_found')]
        };

    await service.syncNow();

    expect(store.find(99), isNull);
  });

  test('a sent record with no download is removed', () async {
    store.recordProgress(99, currentPage: 4, status: 'reading');
    api.onSync = (_) async => {
          'results': [result(99, 'client_applied', page: 4, status: 'reading')]
        };

    final outcome = await service.syncNow();

    expect(outcome.pushed, 1);
    expect(store.find(99), isNull);
  });

  test('server unreachable: everything stays dirty, last-synced unchanged', () async {
    store.recordProgress(7, currentPage: 4, status: 'reading');
    store.recordProgress(8, currentPage: 2, status: 'reading');
    api.onSync = (_) async => throw Exception('offline');

    final outcome = await service.syncNow();

    expect((outcome.pushed, outcome.serverWon, outcome.failed), (0, 0, 2));
    expect(store.dirtyItems(), hasLength(2));
    expect(service.lastSyncedAt, isNull);
  });

  test('progress recorded while a sync is in flight is kept and stays dirty', () async {
    store.recordProgress(7, currentPage: 3, status: 'reading');
    final reply = Completer<Map<String, dynamic>>();
    api.onSync = (_) => reply.future;

    final syncing = service.syncNow();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    store.recordProgress(7, currentPage: 5, status: 'reading');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    reply.complete({
      'results': [result(7, 'client_applied', page: 3, status: 'reading')]
    });
    await syncing;

    expect(stored(7).page, 5);
    expect(store.dirtyItems().single.currentPage, 5);
  });

  test('progress recorded during a send goes in a second send, never alongside',
      () async {
    final replies = <Completer<Map<String, dynamic>>>[];
    var inFlight = 0, most = 0;
    api.onSync = (_) async {
      inFlight++;
      if (inFlight > most) most = inFlight;
      final reply = Completer<Map<String, dynamic>>();
      replies.add(reply);
      final body = await reply.future;
      inFlight--;
      return body;
    };
    Map<String, dynamic> applied(int page) => {
          'results': [result(7, 'client_applied', page: page, status: 'reading')]
        };

    store.recordProgress(7, currentPage: 3, status: 'reading');
    final first = service.syncNow();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    store.recordProgress(7, currentPage: 5, status: 'reading');
    final second = service.syncNow();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    replies[0].complete(applied(3));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    replies[1].complete(applied(5));
    final outcome = await second;
    await first;

    expect(most, 1);
    expect(api.syncPayloads, hasLength(2));
    final last = (api.syncPayloads.last['items'] as List).single as Map;
    expect(last['current_page'], 5);
    expect(store.dirtyItems(), isEmpty);
    expect(outcome.pushed, 1);
  });

  test('a send after one has finished starts afresh', () async {
    api.onSync = (_) async => {
          'results': [result(7, 'client_applied', page: 1, status: 'reading')]
        };
    store.recordProgress(7, currentPage: 1, status: 'reading');
    await service.syncNow();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    store.recordProgress(7, currentPage: 1, status: 'reading');
    await service.syncNow();

    expect(api.syncPayloads, hasLength(2));
  });

  test('a send that never finished is sent by the next app start', () async {
    store.recordProgress(7, currentPage: 4, status: 'reading');
    api.onSync = (_) => Completer<Map<String, dynamic>>().future;
    unawaited(service.syncNow());
    await Future<void>.delayed(const Duration(milliseconds: 5));

    api.onSync = (_) async => {
          'results': [result(7, 'client_applied', page: 4, status: 'reading')]
        };
    final restarted =
        SyncService(api, SyncStore(settings.prefs), settings, downloads);
    final outcome = await restarted.syncNow();

    expect(outcome.pushed, 1);
    expect(store.dirtyItems(), isEmpty);
  });

  final unexpected = <String, Map<String, dynamic>>{
    'no results': {'hello': 1},
    'a result of the wrong shape': {
      'results': [
        {'outcome': 5}
      ]
    },
  };
  for (final MapEntry(key: name, value: body) in unexpected.entries) {
    test('an unexpected reply ($name) marks nothing', () async {
      store.recordProgress(7, currentPage: 4, status: 'reading');
      api.onSync = (_) async => body;

      final outcome = await service.syncNow();

      expect(outcome.failed, 1);
      expect(store.dirtyItems().single.currentPage, 4);
      expect(service.lastSyncedAt, isNull);
    });
  }

  test('a streamed post that works queues nothing', () async {
    await service.postStreamed(99, currentPage: 4);

    expect(api.progressCalls, [(99, 4, null)]);
    expect(store.find(99), isNull);
  });

  test('a failed streamed post is queued as reading, at the time it was read',
      () async {
    final reply = Completer<void>();
    api.onUpdateProgress = () => reply.future;

    final posting = service.postStreamed(99, currentPage: 4);
    final afterReading = DateTime.now().toUtc();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    reply.completeError(Exception('offline'));
    await posting;

    final queued = store.dirtyItems().single;
    expect((queued.issueId, queued.currentPage, queued.status), (99, 4, 'reading'));
    expect(queued.updatedAt.isAfter(afterReading), isFalse);
  });

  test('a failed post of the last page is queued as read', () async {
    api.onUpdateProgress = () async => throw Exception('offline');

    await service.postStreamed(99, currentPage: 2, status: 'read');

    expect(store.find(99)!.status, 'read');
  });

  /// Replies to any send by applying what it was given.
  void applyEverything() {
    api.onSync = (payload) async => {
          'results': [
            for (final item in payload['items'] as List)
              result(item['issue_id'] as int, 'client_applied',
                  page: item['current_page'] as int,
                  status: item['status'] as String)
          ]
        };
  }

  List<int> sentIds() => [
        for (final payload in api.syncPayloads)
          for (final item in payload['items'] as List) item['issue_id'] as int
      ];

  void serverSays({
    String series = 'The Foundry',
    int pageCount = 3,
    int currentPage = 0,
    String readStatus = 'unread',
  }) {
    api.onGetIssue = (id) async => serverIssue(id,
        series: series,
        pageCount: pageCount,
        currentPage: currentPage,
        readStatus: readStatus);
  }

  /// The record of download 7 with the server's page count already stored.
  Future<void> knownDownload() async {
    await service.check(7);
    expect(downloads.findByIssueId(7)!.serverPageCount, 3);
  }

  test('a different comic is neither sent nor taken', () async {
    await knownDownload();
    store.recordProgress(7, currentPage: 2, status: 'reading');
    serverSays(series: 'Other', pageCount: 9, currentPage: 8);
    service = SyncService(api, store, settings, downloads);
    applyEverything();

    final outcome = await service.openCheck(7);
    await service.syncNow();

    expect(outcome.change, IssueChange.differentComic);
    expect(api.syncPayloads, isEmpty);
    expect(store.find(7)!.currentPage, 2);
    expect(store.dirtyItems(), hasLength(1));
    expect(downloads.findByIssueId(7)!.series, 'The Foundry');
  });

  test('a different comic is remembered until it matches again', () async {
    await knownDownload();
    serverSays(series: 'Other', pageCount: 9);
    service = SyncService(api, store, settings, downloads);

    await service.check(7);
    expect(downloads.findByIssueId(7)!.otherComic, isTrue);

    serverSays();
    await service.check(7);
    expect(downloads.findByIssueId(7)!.otherComic, isFalse);
  });

  test('a different comic does not hold up the other downloads', () async {
    store.recordProgress(7, currentPage: 2, status: 'reading');
    store.recordProgress(8, currentPage: 1, status: 'reading');
    api.onGetIssue = (id) async => id == 7
        ? serverIssue(id, series: 'Other', pageCount: 9)
        : serverIssue(id);
    applyEverything();

    await service.syncNow();

    expect(sentIds(), [8]);
  });

  test('a pages change still sends', () async {
    await knownDownload();
    store.recordProgress(7, currentPage: 2, status: 'reading');
    serverSays(pageCount: 5);
    service = SyncService(api, store, settings, downloads);
    applyEverything();

    await service.syncNow();

    expect(sentIds(), [7]);
  });

  test('labels are updated before sending', () async {
    store.recordProgress(7, currentPage: 2, status: 'reading');
    serverSays(series: 'Renamed');
    String? seriesWhenSent;
    api.onSync = (_) async {
      seriesWhenSent = downloads.findByIssueId(7)!.series;
      return {
        'results': [result(7, 'client_applied', page: 2, status: 'reading')]
      };
    };

    await service.syncNow();

    expect(seriesWhenSent, 'Renamed');
  });

  test('a download is not fetched again for every page turn', () async {
    applyEverything();
    for (var page = 1; page <= 3; page++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
      store.recordProgress(7, currentPage: page, status: 'reading');
      await service.syncNow();
    }

    expect(api.syncPayloads, hasLength(3));
    expect(api.issueCalls, [7]);
  });

  test('a changed server address is checked afresh', () async {
    applyEverything();
    store.recordProgress(7, currentPage: 1, status: 'reading');
    await service.syncNow();
    api.baseUrl = 'http://other.invalid';
    await Future<void>.delayed(const Duration(milliseconds: 2));
    store.recordProgress(7, currentPage: 2, status: 'reading');
    await service.syncNow();

    expect(api.issueCalls, [7, 7]);
  });

  test('queued progress with no download is sent without a check', () async {
    store.recordProgress(99, currentPage: 1, status: 'reading');
    applyEverything();

    await service.syncNow();

    expect(api.issueCalls, isEmpty);
    expect(sentIds(), [99]);
  });

  test('a 404 marks the download and a later success clears it', () async {
    store.recordProgress(7, currentPage: 2, status: 'reading');
    api.onGetIssue = (_) async => throw ApiException(404, '');
    applyEverything();

    await service.syncNow();

    expect(downloads.findByIssueId(7)!.notOnServer, isTrue);
    expect(api.syncPayloads, isEmpty);
    expect(store.dirtyItems(), hasLength(1));

    serverSays();
    await service.refreshDownloads();
    await service.syncNow();

    expect(downloads.findByIssueId(7)!.notOnServer, isFalse);
    expect(sentIds(), [7]);
  });

  test('a server that cannot be reached sends nothing', () async {
    store.recordProgress(7, currentPage: 2, status: 'reading');
    api.onGetIssue = (_) async => throw Exception('offline');

    final outcome = await service.syncNow();

    expect(outcome.failed, 1);
    expect(api.syncPayloads, isEmpty);
    expect(downloads.findByIssueId(7)!.notOnServer, isFalse);
  });

  test("opening sends unsent progress before taking the server's", () async {
    store.recordProgress(7, currentPage: 2, status: 'reading');
    serverSays(currentPage: 1, readStatus: 'reading');
    applyEverything();

    await service.openCheck(7);

    expect(sentIds(), [7]);
    expect(store.find(7)!.currentPage, 2);
    expect(store.dirtyItems(), isEmpty);
  });

  test("opening takes the server's page when nothing is unsent", () async {
    store.saveFromServer(7, currentPage: 0, status: 'unread');
    serverSays(currentPage: 2, readStatus: 'reading');

    final outcome = await service.openCheck(7);

    expect(outcome.reached, isTrue);
    expect(store.find(7)!.currentPage, 2);
    expect(store.find(7)!.status, 'reading');
    expect(store.dirtyItems(), isEmpty);
    expect(api.syncPayloads, isEmpty);
  });

  test('a late answer does not replace a page read and sent meanwhile', () async {
    store.saveFromServer(7, currentPage: 0, status: 'unread');
    final answer = Completer<void>();
    api.onGetIssue = (id) async {
      await answer.future;
      return serverIssue(id, currentPage: 1, readStatus: 'reading');
    };

    final opening = service.openCheck(7);
    await Future<void>.delayed(const Duration(milliseconds: 2));
    store.recordProgress(7, currentPage: 2, status: 'read');
    store.markSent(store.find(7)!, syncedAt: DateTime.now().toUtc());
    answer.complete();
    await opening;

    expect(store.find(7)!.currentPage, 2);
  });

  test('a failed send keeps the device page', () async {
    store.recordProgress(7, currentPage: 2, status: 'reading');
    serverSays(currentPage: 1, readStatus: 'reading');
    api.onSync = (_) async => throw Exception('offline');

    await service.openCheck(7);

    expect(store.find(7)!.currentPage, 2);
    expect(store.dirtyItems(), hasLength(1));
  });

  test('opening without a server changes nothing', () async {
    store.saveFromServer(7, currentPage: 2, status: 'reading');
    api.onGetIssue = (_) async => throw Exception('offline');

    final outcome = await service.openCheck(7);

    expect(outcome.reached, isFalse);
    expect(store.find(7)!.currentPage, 2);
  });

  test('an offline server stops the refresh at the first download', () async {
    api.onGetIssue = (_) async => throw Exception('offline');

    await service.refreshDownloads();

    expect(api.issueCalls, [7]);
  });

  test('refreshing updates every download without touching progress', () async {
    api.onGetIssue =
        (id) async => serverIssue(id, series: 'Renamed', currentPage: 2);

    await service.refreshDownloads();

    expect(downloads.list().map((d) => d.series), ['Renamed', 'Renamed']);
    expect(store.find(7), isNull);
  });

  test('sync and refresh sends, then checks every download', () async {
    store.recordProgress(99, currentPage: 1, status: 'reading');
    applyEverything();

    await Future.wait([service.syncAndRefresh(), service.syncAndRefresh()]);

    expect(sentIds(), [99]);
    expect(api.issueCalls, [7, 8]);
  });

  test('replacing discards progress only after the download succeeds', () async {
    await useTempDocumentsDir();
    store.recordProgress(7, currentPage: 2, status: 'reading');
    api.downloadBytes = [1, 2, 3];

    await expectLater(
        service.redownload(7, discardProgress: true), throwsA(anything));
    expect(store.find(7)!.currentPage, 2);

    api.downloadBytes = cbzBytes();
    serverSays(series: 'Other');
    await service.redownload(7, discardProgress: true);

    expect(store.find(7), isNull);
    expect(downloads.findByIssueId(7)!.series, 'Other');
  });

  test('downloading again keeps progress unless asked to discard it', () async {
    await useTempDocumentsDir();
    store.recordProgress(7, currentPage: 2, status: 'reading');

    await service.redownload(7, discardProgress: false);

    expect(store.find(7)!.currentPage, 2);
  });

  test('discarding removes the download and its unsent progress', () async {
    store.recordProgress(7, currentPage: 2, status: 'reading');

    await service.discard(7);

    expect(downloads.findByIssueId(7), isNull);
    expect(store.find(7), isNull);
  });

  for (final read in [true, false]) {
    final status = read ? 'read' : 'unread';

    test('marking $status matches the saved record of a download', () async {
      store.recordProgress(7, currentPage: 4, status: 'reading');

      expect(await service.mark(7, read: read), isTrue);

      expect(api.markCalls, [(7, read)]);
      expect(store.find(7)!.currentPage, 0);
      expect(store.find(7)!.status, status);
      expect(store.dirtyItems(), isEmpty);
    });
  }

  test('a mark the server did not take changes nothing', () async {
    store.recordProgress(7, currentPage: 4, status: 'reading');
    api.markSucceeds = false;

    expect(await service.mark(7, read: true), isFalse);

    expect(store.find(7)!.currentPage, 4);
    expect(store.dirtyItems(), hasLength(1));
  });

  test('marking an issue that is not downloaded drops queued progress', () async {
    store.recordProgress(99, currentPage: 4, status: 'reading');

    await service.mark(99, read: true);

    expect(store.find(99), isNull);
  });
}

class PendingProgressSnapshot {
  final int page;
  final String status;
  final bool synced;
  PendingProgressSnapshot(this.page, this.status, this.synced);
}
