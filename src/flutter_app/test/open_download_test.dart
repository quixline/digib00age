// Opening a downloaded issue: the device copy, the server's place if it answers
// quickly, and nothing recorded just by looking (v2.7 Item 4).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:digib00age/models/downloaded_issue.dart';
import 'package:digib00age/models/issue.dart';
import 'package:digib00age/screens/reader_screen.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/fakes.dart';

class _Pages extends LocalCbzService {
  _Pages(this.png);
  final Uint8List png;
  var count = 3;

  @override
  List<String> listPages(String filePath) => List.generate(count, (i) => '$i');

  @override
  Uint8List readPage(String filePath, int index) => png;

  @override
  Future<Uint8List> readPageAsync(String filePath, int index) async =>
      readPage(filePath, index);

  @override
  String fingerprint(String filePath) => 'these pages';
}

class _Api extends FakeApi {
  @override
  Future<Map<String, dynamic>> getPages(int issueId) async => {'page_count': 3};
}

void main() {
  late Uint8List png;
  late SettingsService settings;
  late _Api api;
  late _Pages pages;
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
      'downloaded_issues': [manifestEntry(7)],
    });
    // Until a test says otherwise the server can't be reached.
    api = _Api();
    pages = _Pages(png);
    store = SyncStore(settings.prefs);
    downloads = DownloadService(api, settings, pages);
    sync = SyncService(api, store, settings, downloads);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> show(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: screen,
      onGenerateRoute: (route) => MaterialPageRoute(
          builder: (_) => Scaffold(
              body: Text('opened ${route.name} ${route.arguments}'))),
    ));
    await settle(tester);
  }

  /// Takes the screen away and runs out the toolbar's hide timers.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
  }

  Widget reader() => LocalReaderScreen(
        filePath: '/nowhere/7.cbz',
        settings: settings,
        localCbz: pages,
        issueId: 7,
        syncStore: store,
        downloads: downloads,
        syncService: sync,
      );

  Widget readerFor(int issueId) => readerForIssue(
        issueId,
        api: api,
        settings: settings,
        localCbz: pages,
        downloads: downloads,
        syncStore: store,
        sync: sync,
      );

  void downloadAt(String path) => downloads.update(DownloadedIssue(
        issueId: 7,
        series: 'The Foundry',
        number: '1',
        localFilePath: path,
        pageCount: 3,
        downloadedAt: DateTime.utc(2026),
      ));

  test('a downloaded issue opens the device copy', () {
    final dir = Directory.systemTemp.createTempSync('digib00age_open_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File(p.join(dir.path, '7.cbz'))..writeAsBytesSync([1]);
    downloadAt(file.path);

    final screen = readerFor(7);

    expect(screen, isA<LocalReaderScreen>());
    expect((screen as LocalReaderScreen).filePath, file.path);
    expect(screen.issueId, 7);
  });

  test('a missing file streams instead', () {
    expect(readerFor(7), isA<ReaderScreen>());
  });

  test('an issue that is not downloaded streams', () {
    expect(readerFor(8), isA<ReaderScreen>());
  });

  testWidgets('the title is the series and number', (tester) async {
    await show(tester, reader());

    expect(find.text('The Foundry #1'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a download without a number is titled by its series',
      (tester) async {
    downloads.update(DownloadedIssue(
      issueId: 7,
      series: 'A One-Off',
      localFilePath: '/nowhere/7.cbz',
      pageCount: 3,
      downloadedAt: DateTime.utc(2026),
    ));

    await show(tester, reader());

    expect(find.text('A One-Off'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('opens at the saved page without a server', (tester) async {
    store.recordProgress(7, currentPage: 1, status: 'reading');

    await show(tester, reader());

    expect(find.text('2 / 3'), findsOneWidget);
    await leave(tester);
  });

  testWidgets("opens at the server's page when it answers", (tester) async {
    api.onGetIssue = (id) async =>
        serverIssue(id, currentPage: 2, readStatus: 'reading');
    store.saveFromServer(7, currentPage: 0, status: 'unread');

    await show(tester, reader());

    expect(find.text('3 / 3'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a page past the end opens on the last page', (tester) async {
    store.recordProgress(7, currentPage: 40, status: 'reading');

    await show(tester, reader());

    expect(find.text('3 / 3'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('an old saved place is used until there is a record',
      (tester) async {
    settings.prefs.setString('local_progress:/nowhere/7.cbz', '2/3');

    await show(tester, reader());
    expect(find.text('3 / 3'), findsOneWidget);
    await leave(tester);

    // Looked at and closed: the place must still be there next time.
    await show(tester, reader());
    expect(find.text('3 / 3'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('once there is a record the old saved place is removed',
      (tester) async {
    settings.prefs.setString('local_progress:/nowhere/7.cbz', '2/3');
    store.recordProgress(7, currentPage: 1, status: 'reading');

    await show(tester, reader());

    expect(find.text('2 / 3'), findsOneWidget);
    expect(settings.getLocalProgress('/nowhere/7.cbz'), isNull);
    await leave(tester);
  });

  testWidgets('reading a download no longer saves by file path', (tester) async {
    await show(tester, reader());

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);

    expect(store.find(7)!.currentPage, 1);
    expect(settings.getLocalProgress('/nowhere/7.cbz'), isNull);
    await leave(tester);
  });

  testWidgets('waits at most two seconds and a late answer does not move the page',
      (tester) async {
    final answer = Completer<Issue>();
    api.onGetIssue = (_) => answer.future;
    store.saveFromServer(7, currentPage: 1, status: 'reading');
    tester.view.physicalSize = const Size(600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(home: reader()));
    await tester.pump(const Duration(milliseconds: 1900));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    await settle(tester);
    expect(find.text('2 / 3'), findsOneWidget);

    answer.complete(serverIssue(7, currentPage: 2, readStatus: 'reading'));
    await settle(tester);

    expect(find.text('2 / 3'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('opening records nothing', (tester) async {
    await show(tester, reader());

    expect(store.find(7), isNull);
    await leave(tester);
    expect(api.syncPayloads, isEmpty);
  });

  testWidgets('a one-page download is read on opening', (tester) async {
    pages.count = 1;

    await show(tester, reader());

    expect(store.find(7)!.status, 'read');
    expect(store.find(7)!.currentPage, 0);
    await leave(tester);
  });

  testWidgets('a one-page download already read is left alone', (tester) async {
    pages.count = 1;
    store.saveFromServer(7, currentPage: 0, status: 'read');

    await show(tester, reader());

    expect(store.dirtyItems(), isEmpty);
    await leave(tester);
  });

  Future<void> dragSliderToEnd(WidgetTester tester) async {
    await tester.drag(find.byType(Slider), const Offset(600, 0));
    await settle(tester);
  }

  testWidgets('releasing the slider in scroll mode records the page (downloaded)',
      (tester) async {
    settings.readingMode = 'scroll';
    await show(tester, reader());

    await dragSliderToEnd(tester);

    expect(store.find(7)!.currentPage, 2);
    expect(store.find(7)!.status, 'read');
    await leave(tester);
  });

  testWidgets('releasing the slider in scroll mode records the page (streamed)',
      (tester) async {
    settings.readingMode = 'scroll';
    api.onGetIssue = (id) async => serverIssue(id);
    await show(tester,
        ReaderScreen(issueId: 1, api: api, settings: settings, sync: sync));

    await dragSliderToEnd(tester);

    expect(api.progressCalls, [(1, 2, 'read')]);
    await leave(tester);
  });

  group('a file on this device', () {
    late MemoryDeviceLibrary library;

    setUp(() => library = MemoryDeviceLibrary());

    Widget fileReader([String path = '/books/a.cbz']) => LocalReaderScreen(
          filePath: path,
          settings: settings,
          localCbz: pages,
          library: library,
        );

    Future<void> turn(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle(tester);
    }

    testWidgets('a renamed file resumes its page', (tester) async {
      await show(tester, fileReader());
      await turn(tester);
      await leave(tester);

      await show(tester, fileReader('/books/renamed.cbz'));

      expect(find.text('2 / 3'), findsOneWidget);
      expect(find.text('renamed'), findsOneWidget);
      expect(library.comics.values.single.location, '/books/renamed.cbz');
      await leave(tester);
    });

    testWidgets('a page turn saves the place', (tester) async {
      await show(tester, fileReader());

      await turn(tester);
      await turn(tester);

      final saved = library.comics.values.single;
      expect(saved.currentPage, 2);
      expect(saved.status, 'read');
      expect(saved.lastReadAt, isNotNull);
      await leave(tester);
    });

    testWidgets('opening records no reading time', (tester) async {
      await show(tester, fileReader());

      expect(library.comics.values.single.status, 'unread');
      expect(library.comics.values.single.lastReadAt, isNull);
      await leave(tester);
    });

    testWidgets('a place saved the old way is resumed', (tester) async {
      settings.prefs.setString('local_progress:/books/a.cbz', '2/3');

      await show(tester, fileReader());

      expect(find.text('3 / 3'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('releasing the slider in scroll mode saves the page',
        (tester) async {
      settings.readingMode = 'scroll';
      await show(tester, fileReader());

      await tester.drag(find.byType(Slider), const Offset(600, 0));
      await settle(tester);

      expect(library.comics.values.single.currentPage, 2);
      await leave(tester);
    });

    testWidgets('a device file sends nothing', (tester) async {
      await show(tester, fileReader());

      await turn(tester);
      await leave(tester);

      expect(store.dirtyItems(), isEmpty);
      expect(settings.prefs.getString('local_progress:/books/a.cbz'), isNull);
      expect(api.issueCalls, isEmpty);
      expect(api.progressCalls, isEmpty);
      expect(api.syncPayloads, isEmpty);
    });

    testWidgets('going past the last page offers nothing', (tester) async {
      await show(tester, fileReader());

      await turn(tester);
      await turn(tester);
      await turn(tester);

      expect(find.byType(Dialog), findsNothing);
      await leave(tester);
    });

    testWidgets('a library failure still opens the comic', (tester) async {
      library.failsToFind = true;

      await show(tester, fileReader());

      expect(find.text('1 / 3'), findsOneWidget);
      expect(find.text("Couldn't load your saved place for this file."),
          findsOneWidget);
      // The record that couldn't be read is not written over.
      await turn(tester);
      expect(library.comics, isEmpty);
      await leave(tester);
    });

    testWidgets('a failed save does not interrupt reading', (tester) async {
      await show(tester, fileReader());
      library.failsToSave = true;

      await turn(tester);

      expect(find.text('2 / 3'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await leave(tester);
    });
  });

  group('past the last page', () {
    DownloadedIssue held(
      int id, {
      int? next,
      String? nextNumber,
      bool checked = true,
    }) =>
        DownloadedIssue(
          issueId: id,
          series: 'The Foundry',
          number: '${id - 6}',
          localFilePath: '/nowhere/$id.cbz',
          pageCount: 3,
          downloadedAt: DateTime.utc(2026),
          serverPageCount: 3,
          nextIssueId: next,
          nextNumber: nextNumber,
          nextChecked: checked,
        );

    /// Issue 7 is #1; the downloads are what is saved on the device.
    Future<void> atTheEnd(
        WidgetTester tester, List<DownloadedIssue> all) async {
      settings.prefs.setStringList('downloaded_issues',
          [for (final d in all) jsonEncode(d.toJson())]);
      store.saveFromServer(7, currentPage: 2, status: 'read');
      await show(tester, reader());
    }

    Future<void> goOn(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle(tester);
    }

    Future<void> press(WidgetTester tester, String button) async {
      await tester.tap(find.text(button));
      await settle(tester);
    }

    testWidgets('offers the next issue when it is downloaded', (tester) async {
      await atTheEnd(
          tester, [held(7, next: 8, nextNumber: '2'), held(8)]);

      await goOn(tester);

      expect(find.text('Up next: The Foundry #2'), findsOneWidget);
      await press(tester, 'Next issue');
      expect(find.text('opened /reader 8'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('says the next issue is missing and offers a later one',
        (tester) async {
      await atTheEnd(
          tester, [held(7, next: 8, nextNumber: '2'), held(11)]);

      await goOn(tester);

      expect(find.text("#2 isn't downloaded"), findsOneWidget);
      expect(find.text('Next issue'), findsNothing);
      await press(tester, 'Open #5');
      expect(find.text('opened /reader 11'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('with nothing later there is only "Stay here"', (tester) async {
      await atTheEnd(tester, [held(7, next: 8)]);

      await goOn(tester);

      expect(find.text("The next issue isn't downloaded"), findsOneWidget);
      expect(find.textContaining('Open #'), findsNothing);
      await press(tester, 'Stay here');
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('3 / 3'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('no next issue means no prompt', (tester) async {
      await atTheEnd(tester, [held(7), held(11)]);

      await goOn(tester);

      expect(find.byType(Dialog), findsNothing);
      await leave(tester);
    });

    testWidgets('with the server it offers the real next issue',
        (tester) async {
      api.onGetIssue = (id) async => id == 7
          ? serverIssue(7, currentPage: 2, readStatus: 'read', nextIssueId: 8)
          : serverIssue(id, number: '2');
      await atTheEnd(tester, [held(7, checked: false), held(11)]);

      await goOn(tester);

      expect(find.text('Up next: The Foundry #2'), findsOneWidget);
      await press(tester, 'Next issue');
      expect(find.text('opened /reader 8'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('two overscrolls show one prompt', (tester) async {
      await atTheEnd(
          tester, [held(7, next: 8, nextNumber: '2'), held(8)]);
      final answer = Completer<Issue>();
      api.onGetIssue = (_) => answer.future;

      await tester.drag(find.byType(PageView), const Offset(-400, 0));
      await settle(tester);
      await tester.drag(find.byType(PageView), const Offset(-400, 0));
      await settle(tester);
      expect(find.byType(Dialog), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);

      expect(find.byType(Dialog), findsOneWidget);
      await press(tester, 'Stay here');
      expect(find.byType(Dialog), findsNothing);
      await leave(tester);
    });

    testWidgets('no prompt if the last page was left while asking',
        (tester) async {
      await atTheEnd(
          tester, [held(7, next: 8, nextNumber: '2'), held(8)]);
      api.onGetIssue = (_) => Completer<Issue>().future;

      await goOn(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await settle(tester);
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);

      expect(find.byType(Dialog), findsNothing);
      expect(find.text('2 / 3'), findsOneWidget);
      await leave(tester);
    });
  });
}
