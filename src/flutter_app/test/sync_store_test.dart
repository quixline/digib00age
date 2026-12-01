import 'dart:convert';

import 'package:digib00age/models/downloaded_issue.dart';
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

  test('a dated server place keeps its time and is not waiting', () async {
    final settings = await loadSettings();
    final readAt = DateTime.utc(2026, 11, 1);
    final store = SyncStore(settings.prefs)
      ..saveFromServer(7, currentPage: 4, status: 'reading', readAt: readAt);

    final held = store.find(7)!;
    expect(held.updatedAt, readAt);
    expect(store.dirtyItems(), isEmpty);
  });

  test("a place dated ahead of the tablet's clock is dated now, so that what is "
      'read next is still sent', () async {
    final settings = await loadSettings();
    final ahead = DateTime.now().toUtc().add(const Duration(days: 1));
    final store = SyncStore(settings.prefs)
      ..saveFromServer(7, currentPage: 4, status: 'reading', readAt: ahead);
    expect(store.find(7)!.updatedAt.isBefore(ahead), isTrue);
    expect(store.dirtyItems(), isEmpty);

    await Future<void>.delayed(const Duration(milliseconds: 5));
    store.recordProgress(7, currentPage: 5, status: 'reading');

    expect(store.dirtyItems().single.currentPage, 5);
  });

  test('a sent record is clean, and new progress dirties it again', () async {
    final settings = await loadSettings();
    final store = SyncStore(settings.prefs)
      ..recordProgress(7, currentPage: 4, status: 'reading');

    final applied = store.markSent(store.find(7)!,
        syncedAt: DateTime.now().toUtc().add(const Duration(seconds: 1)));
    expect(applied, isTrue);
    expect(store.dirtyItems(), isEmpty);

    await Future<void>.delayed(const Duration(milliseconds: 1100));
    store.recordProgress(7, currentPage: 5, status: 'reading');
    expect(store.dirtyItems().single.currentPage, 5);
    expect(store.dirtyItems().single.syncedAt, isNotNull);
  });

  test('a reply for a record that has gone creates nothing', () async {
    final settings = await loadSettings();
    final store = SyncStore(settings.prefs)
      ..recordProgress(7, currentPage: 4, status: 'reading');
    final sent = store.find(7)!;
    store.remove(7);

    expect(store.markSent(sent, syncedAt: DateTime.now().toUtc()), isFalse);
    expect(store.find(7), isNull);
  });

  test('a reply is ignored when the record has changed', () async {
    final settings = await loadSettings();
    final store = SyncStore(settings.prefs)
      ..recordProgress(7, currentPage: 3, status: 'reading');
    final sent = store.find(7)!;
    store.recordProgress(7, currentPage: 5, status: 'reading');

    final applied =
        store.markSent(sent, syncedAt: DateTime.now().toUtc(), serverPage: 3);

    expect(applied, isFalse);
    expect(store.find(7)!.currentPage, 5);
    expect(store.find(7)!.isDirty, isTrue);
  });

  DateTime aMinuteAgo() =>
      DateTime.now().toUtc().subtract(const Duration(minutes: 1));

  test('an older queued reading does not replace a newer one', () async {
    final settings = await loadSettings();
    final store = SyncStore(settings.prefs)
      ..recordProgress(7, currentPage: 5, status: 'reading')
      ..recordProgress(7, currentPage: 2, status: 'reading', readAt: aMinuteAgo());

    expect(store.find(7)!.currentPage, 5);
  });

  test('a queued reading keeps the time it was read', () async {
    final settings = await loadSettings();
    final readAt = aMinuteAgo();
    final store = SyncStore(settings.prefs)
      ..recordProgress(7, currentPage: 2, status: 'reading', readAt: readAt);

    expect(store.find(7)!.updatedAt, readAt);
  });

  test('a queued reading is unsent even after an earlier send', () async {
    final settings = await loadSettings();
    final store = SyncStore(settings.prefs)
      ..saveFromServer(7, currentPage: 1, status: 'reading')
      ..recordProgress(7,
          currentPage: 4,
          status: 'reading',
          readAt: DateTime.now().toUtc().add(const Duration(seconds: 1)));

    expect(store.dirtyItems().single.currentPage, 4);
  });

  test("the server's progress saves as sent", () async {
    final settings = await loadSettings();
    final store = SyncStore(settings.prefs)
      ..recordProgress(7, currentPage: 2, status: 'reading')
      ..saveFromServer(7, currentPage: 9, status: 'read');

    expect(store.dirtyItems(), isEmpty);
    expect(store.find(7)!.currentPage, 9);
    expect(store.find(7)!.status, 'read');
  });

  DownloadedIssue deleted(int id) => DownloadedIssue.fromJson(
      jsonDecode(manifestEntry(id)) as Map<String, dynamic>);

  test('a deleted download takes sent progress and leaves unsent, noting whose '
      'it is', () async {
    final settings = await loadSettings();
    final store = SyncStore(settings.prefs)
      ..saveFromServer(7, currentPage: 1, status: 'reading')
      ..recordProgress(8, currentPage: 2, status: 'reading')
      ..keepForSending(deleted(7))
      ..keepForSending(deleted(8))
      // Nothing held: nothing made up.
      ..keepForSending(deleted(9));

    expect(store.find(7), isNull);
    expect(store.find(8)!.removed!.series, 'The Foundry');
    expect(store.find(8)!.currentPage, 2);
    expect(store.find(8)!.isDirty, isTrue);
    expect(store.find(9), isNull);
  });

  test('a record with nothing deleted is stored as before', () async {
    final settings = await loadSettings();
    SyncStore(settings.prefs)
        .recordProgress(7, currentPage: 2, status: 'reading');

    final raw = settings.prefs.getStringList('pending_progress')!.single;
    expect(
        (jsonDecode(raw) as Map).keys,
        unorderedEquals(
            ['issueId', 'currentPage', 'status', 'updatedAt', 'syncedAt']));
  });
}
