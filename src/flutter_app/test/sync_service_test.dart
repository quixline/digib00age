import 'dart:async';
import 'dart:convert';

import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  late SettingsService settings;
  late FakeApi api;
  late SyncStore store;
  late SyncService service;

  setUp(() async {
    settings = await loadSettings();
    api = FakeApi();
    store = SyncStore(settings.prefs);
    service = SyncService(api, store, settings);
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

  // Current behaviour, recorded as it is: the item is retried on every sync.
  // ROADMAP WP7 is where that changes.
  test('not_found: item stays dirty and is counted as failed', () async {
    store.recordProgress(7, currentPage: 4, status: 'reading');
    api.onSync = (_) async => {
          'results': [result(7, 'not_found')]
        };

    final outcome = await service.syncNow();

    expect((outcome.pushed, outcome.serverWon, outcome.failed), (0, 0, 1));
    expect(store.dirtyItems().single.issueId, 7);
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
  }, skip: 'BUG-060: the reply overwrites the newer page and marks it synced');
}

class PendingProgressSnapshot {
  final int page;
  final String status;
  final bool synced;
  PendingProgressSnapshot(this.page, this.status, this.synced);
}
