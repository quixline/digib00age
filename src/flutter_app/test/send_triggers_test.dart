// When progress is sent: on each page turn, on leaving a reader and on coming
// back to the app; and marking read from the library keeps the saved record in
// step (v2.7 Item 4).
import 'dart:ui' as ui;

import 'package:digib00age/models/issue.dart';
import 'package:digib00age/screens/issue_detail_screen.dart';
import 'package:digib00age/screens/reader_screen.dart';
import 'package:digib00age/screens/series_detail_screen.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:digib00age/theme/tokens.dart';
import 'package:digib00age/widgets/on_app_resume.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _Pages extends LocalCbzService {
  _Pages(this.png);
  final Uint8List png;

  @override
  List<String> listPages(String filePath) => ['a', 'b', 'c'];

  @override
  Uint8List readPage(String filePath, int index) => png;

  @override
  Future<Uint8List> readPageAsync(String filePath, int index) async =>
      readPage(filePath, index);
}

class _Api extends FakeApi {
  _Api() {
    onSync = (payload) async => {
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
  }

  @override
  Future<Issue> getIssue(int id) async => Issue.fromJson(
      {'id': id, 'series': 'The Foundry', 'number': '1', 'current_page': 0});

  @override
  Future<Map<String, dynamic>> getPages(int issueId) async => {'page_count': 3};

  var seriesLoads = 0;

  @override
  Future<Map<String, dynamic>> getSeriesDetail(int anchorId,
      {String? field, String? value, String? q}) async {
    seriesLoads++;
    return {
      'series': 'The Foundry',
      'issues': [
        {'id': 7, 'number': '1'},
        {'id': 8, 'number': '2'},
      ],
    };
  }
}

void main() {
  late Uint8List png;
  late SettingsService settings;
  late _Api api;
  late SyncStore store;
  late DownloadService downloads;
  late SyncService sync;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final picture = await createTestImage(width: 60, height: 90);
    final data = await picture.toByteData(format: ui.ImageByteFormat.png);
    png = data!.buffer.asUint8List();
  });

  setUp(() async {
    settings = await loadSettings({
      'reading_mode': 'page',
      'downloaded_issues': [manifestEntry(7), manifestEntry(8)],
    });
    api = _Api();
    store = SyncStore(settings.prefs);
    downloads = DownloadService(api, settings, LocalCbzService());
    sync = SyncService(api, store, settings, downloads);
  });

  Future<void> show(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: Scaffold(body: screen),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> turnPage(WidgetTester tester) async {
    await tester.fling(find.byType(PageView), const Offset(-800, 0), 2000);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// Takes the screen away and runs out the toolbar's hide timers.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
  }

  Widget downloadedReader() => LocalReaderScreen(
        filePath: '/nowhere/7.cbz',
        settings: settings,
        localCbz: _Pages(png),
        issueId: 7,
        syncStore: store,
        downloads: downloads,
        syncService: sync,
      );

  Widget streamedReader() =>
      ReaderScreen(issueId: 1, api: api, settings: settings, sync: sync);

  testWidgets('turning a page in a download sends it at once', (tester) async {
    await show(tester, downloadedReader());

    await turnPage(tester);

    expect(api.syncPayloads, isNotEmpty);
    final item = (api.syncPayloads.last['items'] as List).single as Map;
    expect((item['issue_id'], item['current_page']), (7, 1));
    await leave(tester);
  });

  for (final streamed in [false, true]) {
    final reader = streamed ? 'streamed' : 'downloaded';

    testWidgets('leaving the $reader reader sends what is unsent', (tester) async {
      await show(tester, streamed ? streamedReader() : downloadedReader());
      // Left unsent while reading: opening a download sends what was already so.
      store.recordProgress(7, currentPage: 2, status: 'reading');
      expect(api.syncPayloads, isEmpty);

      await leave(tester);

      expect(api.syncPayloads, hasLength(1));
    });
  }

  testWidgets('a failed streamed page turn is queued', (tester) async {
    api.onUpdateProgress = () async => throw Exception('offline');
    await show(tester, streamedReader());

    await turnPage(tester);

    expect(store.find(1)!.currentPage, 1);
    expect(store.find(1)!.status, 'reading');
    await leave(tester);
  });

  testWidgets('returning to the app runs the callback', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
        OnAppResume(onResume: () => calls++, child: const SizedBox()));

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(calls, 0);
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }

    expect(calls, 1);
  });

  testWidgets('Mark as Read on a download updates its record', (tester) async {
    store.recordProgress(7, currentPage: 2, status: 'reading');
    await show(tester,
        IssueDetailScreen(issueId: 7, api: api, downloads: downloads, sync: sync));

    await tester.tap(find.text('Mark as Read'));
    await tester.pump();

    expect(api.markCalls, [(7, true)]);
    expect(store.find(7)!.status, 'read');
    expect(store.find(7)!.currentPage, 0);
  });

  testWidgets('Mark all read updates the records of downloads', (tester) async {
    await show(tester,
        SeriesDetailScreen(anchorId: 7, api: api, downloads: downloads, sync: sync));

    await tester.tap(find.text('Mark all read'));
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }

    expect(api.markCalls, [(7, true), (8, true)]);
    expect(store.find(7)!.status, 'read');
    expect(store.find(8)!.status, 'read');
  });

  testWidgets('Mark all read stops at the first failure and keeps the list',
      (tester) async {
    api.markSucceeds = false;
    await show(tester,
        SeriesDetailScreen(anchorId: 7, api: api, downloads: downloads, sync: sync));

    await tester.tap(find.text('Mark all read'));
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }

    expect(api.markCalls, [(7, true)]);
    expect(api.seriesLoads, 1);
  });
}
