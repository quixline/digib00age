// Sending and taking progress for a matched file's issue, which has no
// download: nothing goes until the server agrees about the file (v2.8 Item 5).
import 'package:digib00age/models/server_details.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/device_library.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/issue_check.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/matched_copies.dart';
import 'package:digib00age/services/next_issue.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _moons = DeviceComic(
    fingerprint: 'moons',
    name: 'moons.cbz',
    location: '/x/moons.cbz',
    pageCount: 10,
    currentPage: 0,
    status: 'unread');

void main() {
  late SettingsService settings;
  late FakeApi api;
  late SyncStore store;
  late DownloadService downloads;
  late MemoryDeviceLibrary library;
  late MemoryFileCatalogue files;
  late MatchedCopies copies;
  late SyncService sync;

  ServerDetails details(int id) =>
      ServerDetails(issueId: id, series: 'The Foundry', number: '$id');

  void serve(Map<String, int> has, {bool complete = true}) =>
      api.onMatch = (prints, ids) async {
        final found = {
          for (final p in prints)
            if (has[p] != null) p: has[p]!,
        };
        return MatchReply(
          files: found,
          issues: [for (final id in found.values) details(id)],
          complete: complete,
        );
      };

  // Issue 7 is a download; issue 9 is the file "moons".
  setUp(() async {
    settings = await loadSettings({
      'downloaded_issues': [manifestEntry(7)],
    });
    api = FakeApi()..onGetIssue = (id) async => serverIssue(id);
    api.onSync = (payload) async => {
          'results': [
            for (final item in payload['items'] as List)
              {
                'issue_id': item['issue_id'],
                'outcome': 'client_applied',
                'current_page': item['current_page'],
                'status': item['status'],
              }
          ]
        };
    store = SyncStore(settings.prefs);
    downloads = DownloadService(api, settings, LocalCbzService());
    library = MemoryDeviceLibrary()..comics['moons'] = _moons;
    files = MemoryFileCatalogue();
    copies = MatchedCopies(
      api: api,
      settings: settings,
      syncStore: store,
      downloads: downloads,
      library: library,
      files: files,
      matches: MemoryMatchStore(),
    );
    sync = SyncService(api, store, settings, downloads, copies: copies);
    await copies.link('moons', details(9));
    serve({'moons': 9});
  });

  List<int> sent() => [
        for (final payload in api.syncPayloads)
          for (final item in payload['items'] as List)
            item['issue_id'] as int,
      ];

  void read(int id, int page) =>
      store.recordProgress(id, currentPage: page, status: 'reading');

  // A turn in the same clock tick as a send would read as sent (older code).
  Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 20));

  test('a linked issue is confirmed before sending', () async {
    read(9, 4);

    await sync.syncNow();

    expect(api.matchCalls.single.fingerprints, ['moons']);
    expect(sent(), [9]);
  });

  test('not sent while unconfirmed, and other progress still goes', () async {
    api.onMatch = null;
    read(9, 4);
    read(7, 2);

    await sync.syncNow();

    expect(sent(), [7]);
    expect(store.find(9)!.isDirty, isTrue);
    expect(copies.links.find(9), isNotNull);
  });

  test('a sent linked record is kept', () async {
    read(9, 4);

    await sync.syncNow();

    expect(store.find(9)!.currentPage, 4);
    expect(store.find(9)!.isDirty, isFalse);
  });

  test('a lost match is not sent and its place stays', () async {
    serve({});
    read(9, 4);

    await sync.syncNow();

    expect(sent(), isEmpty);
    expect(library.comics['moons']!.currentPage, 4);
    expect(store.find(9), isNull);
    expect(copies.links.all(), isEmpty);
  });

  test('confirmed once in sixty seconds', () async {
    read(9, 4);
    await sync.syncNow();
    await tick();
    read(9, 5);
    await sync.syncNow();

    expect(api.matchCalls, hasLength(1));
    expect(sent(), [9, 9]);
  });

  test('a rebuilt server never receives the old id\'s progress', () async {
    serve({'moons': 12});
    read(9, 4);

    await sync.syncNow();
    await sync.syncNow();

    // The same pages are now issue 12, which is sent once it is confirmed.
    expect(sent(), isNot(contains(9)));
    expect(sent(), [12]);
    expect(store.find(9), isNull);
  });

  test('a new server address is asked about the file again', () async {
    read(9, 4);
    await sync.syncNow();
    api.baseUrl = 'http://other.invalid';
    serve({});
    await tick();
    read(9, 5);

    await sync.syncNow();

    expect(sent(), [9]);
    expect(library.comics['moons']!.currentPage, 5);
  });

  test('a reply that the issue is gone breaks the link', () async {
    api.onSync = (_) async => {
          'results': [
            {'issue_id': 9, 'outcome': 'not_found'}
          ]
        };
    read(9, 4);

    await sync.syncNow();

    expect(copies.links.all(), isEmpty);
    expect(store.find(9), isNull);
    expect(library.comics['moons']!.currentPage, 4);
  });

  test('opening takes the server\'s place', () async {
    api.onGetIssue = (id) async =>
        serverIssue(id, currentPage: 5, readStatus: 'reading', volume: 2);

    final check = await sync.openCheck(9);

    expect(check.reached, isTrue);
    expect(store.find(9)!.currentPage, 5);
    expect(store.find(9)!.isDirty, isFalse);
    // The server's labels are noted on the link.
    expect(copies.links.find(9)!.volume, 2);
  });

  test('opening sends unsent progress first', () async {
    api.onGetIssue = (id) async => serverIssue(id, currentPage: 5);
    read(9, 4);

    await sync.openCheck(9);

    expect(sent(), [9]);
    expect(store.find(9)!.currentPage, 4);
  });

  test('opening a lost match takes nothing from the server', () async {
    serve({});
    api.onGetIssue = (id) async => serverIssue(id, currentPage: 5);

    final check = await sync.openCheck(9);

    expect(check.change, IssueChange.differentComic);
    expect(store.find(9), isNull);
    expect(api.issueCalls, isEmpty);
  });

  test('opening without an answer about the file takes nothing', () async {
    api.onMatch = null;

    final check = await sync.openCheck(9);

    expect(check.reached, isFalse);
    expect(store.find(9), isNull);
    expect(copies.links.find(9), isNotNull);
  });

  test('an issue the server no longer has breaks the link', () async {
    api.onGetIssue = (_) async => throw ApiException(404, '');

    final check = await sync.check(9);

    expect(check.notOnServer, isTrue);
    expect(copies.links.all(), isEmpty);
  });

  test('marking a linked issue saves it', () async {
    read(9, 4);

    await sync.mark(9, read: true);

    expect((store.find(9)!.currentPage, store.find(9)!.status), (0, 'read'));
  });

  test('next is noted on the link', () async {
    api.onGetIssue = (id) async => id == 9
        ? serverIssue(9, nextIssueId: 10)
        : serverIssue(id, number: '10');

    await sync.check(9);

    final link = copies.links.find(9)!;
    expect((link.nextChecked, link.nextIssueId, link.nextNumber),
        (true, 10, '10'));
  });

  test('next offers a matched copy offline', () async {
    await files.addOpened(OpenedFile(
        location: '/x/stars.cbz',
        name: 'stars.cbz',
        addedAt: DateTime.utc(2026)));
    await files.saveDetails(
        const FileDetails(location: '/x/stars.cbz', fingerprint: 'stars'));
    await copies.link('stars', details(10));
    copies.links.put(copies.links.find(9)!.withNext(10, '10'));
    api.onMatch = null;

    final step = await sync.nextAfter(9);

    expect(step, isA<OfferIssue>());
    expect((step as OfferIssue).issueId, 10);
  });

  test('offline a next that isn\'t on this device is said to be missing',
      () async {
    copies.links.put(copies.links.find(9)!.withNext(10, '10'));
    await copies.link('stars', details(10));
    api.onMatch = null;

    final step = await sync.nextAfter(9);

    // Linked, but no file of it is listed.
    expect((step as NotDownloaded).number, '10');
  });

  test('the server\'s next is offered for a linked issue', () async {
    api.onGetIssue = (id) async => id == 9
        ? serverIssue(9, nextIssueId: 10)
        : serverIssue(id, number: '10');

    final step = await sync.nextAfter(9);

    expect((step as OfferIssue).issueId, 10);
    expect(step.number, '10');
  });
}
