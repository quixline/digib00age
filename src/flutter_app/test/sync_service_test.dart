import 'dart:async';
import 'dart:convert';

import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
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
    api = FakeApi();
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
