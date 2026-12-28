// Reading the copy on the device of an issue that isn't downloaded: a matched
// file, however it is reached (v2.8 Item 5).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:digib00age/models/downloaded_issue.dart';
import 'package:digib00age/models/server_details.dart';
import 'package:digib00age/screens/copy_reader.dart';
import 'package:digib00age/screens/reader_screen.dart';
import 'package:digib00age/services/device_library.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/matched_copies.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/fakes.dart';

const _path = '/x/moons.cbz';

class _Pages extends LocalCbzService {
  _Pages(this.png);
  final Uint8List png;

  /// The fingerprint of what is at each place; a place not here can't be read.
  final prints = {_path: 'moons'};
  var count = 3;

  @override
  List<String> listPages(String filePath) => List.generate(count, (i) => '$i');

  @override
  Uint8List readPage(String filePath, int index) => png;

  @override
  Future<Uint8List> readPageAsync(String filePath, int index) async =>
      readPage(filePath, index);

  @override
  String fingerprint(String filePath) =>
      prints[filePath] ?? (throw FileSystemException('gone', filePath));
}

class _Api extends FakeApi {
  @override
  Future<Map<String, dynamic>> getPages(int issueId) async =>
      throw Exception('streamed');
}

void main() {
  late Uint8List png;
  late SettingsService settings;
  late _Api api;
  late _Pages pages;
  late SyncStore store;
  late DownloadService downloads;
  late MemoryDeviceLibrary library;
  late MemoryFileCatalogue files;
  late MatchedCopies copies;
  late SyncService sync;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final picture = await createTestImage(width: 60, height: 90);
    final data = await picture.toByteData(format: ui.ImageByteFormat.png);
    png = data!.buffer.asUint8List();
  });

  const details =
      ServerDetails(issueId: 9, series: 'Paper Moons', number: '2');

  setUp(() async {
    settings = await loadSettings({'reading_mode': 'page'});
    // Until a test says otherwise the server can't be reached.
    api = _Api();
    pages = _Pages(png);
    store = SyncStore(settings.prefs);
    downloads = DownloadService(api, settings, pages);
    library = MemoryDeviceLibrary();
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
    await files.addOpened(OpenedFile(
        location: _path, name: 'moons.cbz', addedAt: DateTime.utc(2026)));
    await files.saveDetails(const FileDetails(
        location: _path, fingerprint: 'moons', pageCount: 3));
    await copies.link('moons', details);
  });

  // The server agrees about the file and has the issue read to [page].
  void connect({int page = 0}) {
    api.onMatch = (prints, ids) async => const MatchReply(
        files: {'moons': 9}, issues: [details]);
    api.onGetIssue = (id) async => serverIssue(id,
        series: 'Paper Moons',
        number: '2',
        currentPage: page,
        readStatus: page == 0 ? 'unread' : 'reading');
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
  }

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

  Future<void> turn(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
  }

  Widget readerFor(int issueId) => readerForIssue(
        issueId,
        api: api,
        settings: settings,
        localCbz: pages,
        downloads: downloads,
        syncStore: store,
        sync: sync,
      );

  // As the app opens a file from its card.
  Widget fileReader({String path = _path}) => LocalReaderScreen(
        filePath: path,
        name: p.url.basename(path),
        settings: settings,
        localCbz: pages,
        library: library,
        files: files,
        syncStore: store,
        downloads: downloads,
        syncService: sync,
      );

  String shownPath(WidgetTester tester) =>
      tester.widget<LocalReaderScreen>(find.byType(LocalReaderScreen)).filePath;

  testWidgets('a matched issue opens the device copy', (tester) async {
    await show(tester, readerFor(9));

    expect(shownPath(tester), _path);
    expect(find.text('Paper Moons #2'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a changed file streams instead', (tester) async {
    pages.prints[_path] = 'other pages';

    await show(tester, readerFor(9));

    expect(find.byType(LocalReaderScreen), findsNothing);
    expect(find.byType(ReaderScreen), findsOneWidget);
    await leave(tester);
  });

  testWidgets("a copy that can't be opened streams", (tester) async {
    pages.prints.clear();

    await show(tester, readerFor(9));

    expect(find.byType(ReaderScreen), findsOneWidget);
    await leave(tester);
  });

  testWidgets('another copy is used if the first has changed', (tester) async {
    await files.addOpened(OpenedFile(
        location: '/x/spare.cbz',
        name: 'spare.cbz',
        addedAt: DateTime.utc(2026)));
    await files.saveDetails(const FileDetails(
        location: '/x/spare.cbz', fingerprint: 'moons'));
    // Listed first, as the newest.
    pages.prints['/x/spare.cbz'] = 'other pages';

    await show(tester, readerFor(9));

    expect(shownPath(tester), _path);
    await leave(tester);
  });

  test('a download wins over a matched file', () {
    final dir = Directory.systemTemp.createTempSync('digib00age_open_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File(p.join(dir.path, '9.cbz'))..writeAsBytesSync([1]);
    settings.prefs.setStringList('downloaded_issues', [manifestEntry(9)]);
    downloads.update(DownloadedIssue(
      issueId: 9,
      series: 'Paper Moons',
      localFilePath: file.path,
      pageCount: 3,
      downloadedAt: DateTime.utc(2026),
    ));

    final screen = readerFor(9);

    expect((screen as LocalReaderScreen).filePath, file.path);
    expect(screen.issueId, 9);
  });

  test('an issue with no copy streams', () {
    expect(readerFor(8), isA<ReaderScreen>());
    expect(readerFor(9), isA<CopyReader>());
  });

  testWidgets('a matched file opened from its card records to its issue',
      (tester) async {
    connect();
    await show(tester, fileReader());

    await turn(tester);

    expect(store.find(9)!.currentPage, 1);
    expect(
        (api.syncPayloads.single['items'] as List).single['issue_id'], 9);
    // The device record keeps the file's own name.
    expect(library.comics['moons']!.name, 'moons');
    expect(library.comics['moons']!.currentPage, 0);
    await leave(tester);
  });

  testWidgets("it opens at the server's place", (tester) async {
    connect(page: 2);

    await show(tester, fileReader());

    expect(find.text('3 / 3'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('without a server it opens at the saved record', (tester) async {
    store.recordProgress(9, currentPage: 1, status: 'reading');

    await show(tester, fileReader());

    expect(find.text('2 / 3'), findsOneWidget);
    await leave(tester);
  });

  testWidgets("with no record it opens at the tablet's place", (tester) async {
    library.comics['moons'] = const DeviceComic(
        fingerprint: 'moons',
        name: 'moons',
        location: _path,
        pageCount: 3,
        currentPage: 2,
        status: 'read');

    await show(tester, fileReader());

    expect(find.text('3 / 3'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('opening records nothing', (tester) async {
    await show(tester, fileReader());
    await leave(tester);

    expect(store.all(), isEmpty);
    expect(library.comics['moons']!.lastReadAt, isNull);
  });

  testWidgets('a one-page matched comic is read on opening', (tester) async {
    pages.count = 1;

    await show(tester, fileReader());

    expect(store.find(9)!.status, 'read');
    await leave(tester);
  });

  testWidgets('a match lost on opening keeps the place, with no notice',
      (tester) async {
    store.recordProgress(9, currentPage: 2, status: 'reading');
    api.onMatch = (_, _) async => const MatchReply();

    await show(tester, fileReader());

    expect(find.text('3 / 3'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(copies.links.all(), isEmpty);
    await leave(tester);
  });

  testWidgets('after the match is lost, pages save on the tablet only',
      (tester) async {
    await show(tester, fileReader());
    await turn(tester);

    await copies.unlink(9);
    await turn(tester);

    expect(store.all(), isEmpty);
    expect(library.comics['moons']!.currentPage, 2);
    expect(api.syncPayloads, isEmpty);
    await leave(tester);
  });

  testWidgets('the next issue is offered from a matched file', (tester) async {
    copies.links.put(copies.links.find(9)!.withNext(10, '3'));
    pages.count = 1;
    await show(tester, fileReader());

    await turn(tester);

    expect(find.text("#3 isn't downloaded"), findsOneWidget);
    await leave(tester);
  });

  testWidgets('an unmatched file behaves as before', (tester) async {
    pages.prints['/x/zine.cbz'] = 'zine';
    connect();

    await show(tester, fileReader(path: '/x/zine.cbz'));
    await turn(tester);

    expect(find.text('zine'), findsOneWidget);
    expect(library.comics['zine']!.currentPage, 1);
    expect(store.all(), isEmpty);
    expect(api.matchCalls, isEmpty);
    await leave(tester);
  });
}
