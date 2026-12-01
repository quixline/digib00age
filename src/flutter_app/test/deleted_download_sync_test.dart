// Progress left to send after its download is deleted: it goes only if the
// server still has that comic under the id (BUG-071).
import 'package:digib00age/models/matched_issue.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/download_service.dart';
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

  // The comic downloaded is "The Foundry #1" (manifestEntry), 3 pages.
  void serverHasTheSame() =>
      api.onGetIssue = (id) async => serverIssue(id);

  void serverHasAnother() => api.onGetIssue = (id) async => id == 7
      ? serverIssue(id, series: 'Paper Moons', number: '9', pageCount: 40)
      : serverIssue(id);

  setUp(() async {
    settings = await loadSettings({
      'downloaded_issues': [manifestEntry(7), manifestEntry(8)],
    });
    api = FakeApi()
      ..onSync = (payload) async => {
            'results': [
              for (final item in payload['items'] as List)
                {'issue_id': item['issue_id'], 'outcome': 'client_applied'},
            ],
          };
    serverHasTheSame();
    store = SyncStore(settings.prefs);
    downloads = DownloadService(api, settings, LocalCbzService());
    service = SyncService(api, store, settings, downloads);
  });

  List<int> sent() => [
        for (final payload in api.syncPayloads)
          for (final item in payload['items'] as List) item['issue_id'] as int,
      ];

  // Reads a download, then deletes it before anything could be sent.
  Future<void> readAndDelete(int id) async {
    store.recordProgress(id, currentPage: 2, status: 'reading');
    await downloads.delete(id);
  }

  test("doesn't go to another comic now holding the id", () async {
    await readAndDelete(7);
    // Rebuilt while the tablet was away: nothing has found this out yet.
    serverHasAnother();

    await service.syncNow();
    await service.syncNow();

    expect(sent(), isEmpty);
    expect(store.find(7), isNull);
  });

  test('is dropped on deleting a download already found to be another comic',
      () async {
    downloads.update(downloads.findByIssueId(7)!.withOtherComic());

    await readAndDelete(7);

    expect(store.find(7), isNull);
    await service.syncNow();
    expect(sent(), isEmpty);
  });

  test('still goes to the same comic, and is then forgotten', () async {
    await readAndDelete(7);

    await service.syncNow();

    expect(api.issueCalls, [7]);
    expect(sent(), [7]);
    expect(store.find(7), isNull);
  });

  test("waits while the server can't say, then goes", () async {
    await readAndDelete(7);
    api.onGetIssue = (_) async => throw ApiException(500, '');

    await service.syncNow();
    expect(sent(), isEmpty);
    expect(store.find(7)!.isDirty, isTrue);

    serverHasTheSame();
    await service.syncNow();
    expect(sent(), [7]);
  });

  test('is dropped if the server no longer has the issue', () async {
    await readAndDelete(7);
    api.onGetIssue = (_) async => throw ApiException(404, '');

    await service.syncNow();

    expect(sent(), isEmpty);
    expect(store.find(7), isNull);
  });

  test('goes if a download missing from the server is found again', () async {
    downloads.update(downloads.findByIssueId(7)!.withNotOnServer(true));
    await readAndDelete(7);

    await service.syncNow();

    expect(sent(), [7]);
  });

  test("doesn't hold up other progress when it is dropped", () async {
    await readAndDelete(7);
    store.recordProgress(8, currentPage: 1, status: 'reading');
    serverHasAnother();

    await service.syncNow();

    expect(sent(), [8]);
  });

  test("isn't sent to a new download of whatever has the id now", () async {
    await readAndDelete(7);
    serverHasAnother();
    settings.prefs.setStringList('downloaded_issues', [
      manifestEntry(7, series: 'Paper Moons', number: '9'),
    ]);
    // The new download is checked before anything is sent.
    await service.check(7);

    await service.syncNow();

    expect(sent(), isEmpty);
    expect(store.find(7), isNull);
  });

  test('is dropped when another comic is downloaded under the id', () async {
    await useTempDocumentsDir();
    await readAndDelete(7);
    serverHasAnother();

    await downloads.download(7, series: 'Paper Moons', number: '9');

    // Before anything can show it as the new comic's place.
    expect(store.find(7), isNull);
  });

  test('is kept when the same comic is downloaded again', () async {
    await useTempDocumentsDir();
    await readAndDelete(7);

    await downloads.download(7, series: 'The Foundry', number: '1');

    expect(store.find(7)!.currentPage, 2);
    await service.syncNow();
    expect(sent(), [7]);
  });

  test('is replaced by anything read from the server afterwards', () async {
    await readAndDelete(7);
    serverHasAnother();
    // Streamed, and the post didn't arrive.
    api.onUpdateProgress = () async => throw Exception('offline');
    await service.postStreamed(7, currentPage: 5);

    await service.syncNow();

    // This reading is of the server's comic.
    expect(sent(), [7]);
  });

  test('read again while the server was being asked, is not dropped',
      () async {
    await readAndDelete(7);
    api.onGetIssue = (id) async {
      store.recordProgress(7, currentPage: 9, status: 'reading');
      return serverIssue(id, series: 'Paper Moons', number: '9', pageCount: 40);
    };

    await service.syncNow();

    final item = (api.syncPayloads.single['items'] as List).single as Map;
    expect(item['current_page'], 9);
  });

  test('is still told apart after the app restarts', () async {
    await readAndDelete(7);
    serverHasAnother();
    final later = SyncService(
        api, SyncStore(settings.prefs), settings, downloads);

    await later.syncNow();

    expect(sent(), isEmpty);
  });

  test("goes to the server in the same shape as other progress", () async {
    await readAndDelete(7);

    await service.syncNow();

    final item = (api.syncPayloads.single['items'] as List).single as Map;
    expect(item.keys,
        unorderedEquals(['issue_id', 'current_page', 'status', 'updated_at']));
  });

  test('is dropped beside a matched file when the download was of another comic',
      () async {
    downloads.update(downloads.findByIssueId(7)!.withNotOnServer(true));
    MatchedLinks(settings.prefs).put(const MatchedIssue(
        issueId: 7, fingerprint: 'moons', series: 'Paper Moons'));

    await readAndDelete(7);

    // It was the download's place, not the file's.
    expect(store.find(7), isNull);
  });
}
