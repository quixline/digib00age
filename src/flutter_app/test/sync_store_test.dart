import 'dart:convert';

import 'package:digib00age/services/sync_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  test('recorded progress is dirty and survives a reload', () async {
    final settings = await loadSettings();
    SyncStore(settings.prefs).recordProgress(7, currentPage: 4, status: 'reading');

    final item = SyncStore(settings.prefs).dirtyItems().single;
    expect(item.issueId, 7);
    expect(item.currentPage, 4);
    expect(item.status, 'reading');
    expect(item.updatedAt.isUtc, isTrue);
    expect(item.syncedAt, isNull);
  });

  test('stored format is unchanged: key and field names', () async {
    final settings = await loadSettings();
    SyncStore(settings.prefs).recordProgress(7, currentPage: 4, status: 'reading');

    final raw = settings.prefs.getStringList('pending_progress')!.single;
    expect((jsonDecode(raw) as Map).keys,
        unorderedEquals(['issueId', 'currentPage', 'status', 'updatedAt', 'syncedAt']));
  });

  test('one record per issue, the latest write replaces the earlier one', () async {
    final settings = await loadSettings();
    final store = SyncStore(settings.prefs)
      ..recordProgress(7, currentPage: 1, status: 'reading')
      ..recordProgress(8, currentPage: 2, status: 'reading')
      ..recordProgress(7, currentPage: 9, status: 'read');

    final items = {for (final p in store.dirtyItems()) p.issueId: p};
    expect(items.keys, unorderedEquals([7, 8]));
    expect(items[7]!.currentPage, 9);
    expect(items[7]!.status, 'read');
  });

  test('marking synced clears dirty, and new progress dirties it again', () async {
    final settings = await loadSettings();
    final store = SyncStore(settings.prefs)
      ..recordProgress(7, currentPage: 4, status: 'reading');

    store.markSynced(7, syncedAt: DateTime.now().toUtc().add(const Duration(seconds: 1)));
    expect(store.dirtyItems(), isEmpty);

    await Future<void>.delayed(const Duration(milliseconds: 1100));
    store.recordProgress(7, currentPage: 5, status: 'reading');
    expect(store.dirtyItems().single.currentPage, 5);
    expect(store.dirtyItems().single.syncedAt, isNotNull);
  });

  test('marking an unknown issue synced creates nothing', () async {
    final settings = await loadSettings();
    SyncStore(settings.prefs).markSynced(99, syncedAt: DateTime.now().toUtc());

    expect(settings.prefs.getStringList('pending_progress'), isNull);
  });
}
