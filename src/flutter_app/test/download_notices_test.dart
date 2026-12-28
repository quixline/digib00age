// What the reader says when the server's comic no longer matches the download
// (v2.7 Item 4).
import 'dart:async';
import 'dart:ui' as ui;

import 'package:digib00age/services/archive_listing.dart';
import 'package:digib00age/models/issue.dart';
import 'package:digib00age/screens/reader_screen.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/issue_check.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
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

/// Records the requests to change a download; the real ones write files and are
/// covered in sync_service_test.dart.
class _Sync extends SyncService {
  _Sync(super.api, super.store, super.settings, super.downloads);
  final replaced = <(int, bool)>[];
  final discarded = <int>[];
  Completer<void>? gate;

  @override
  Future<void> redownload(int issueId, {required bool discardProgress}) async {
    replaced.add((issueId, discardProgress));
    await gate?.future;
  }

  @override
  Future<void> discard(int issueId) async => discarded.add(issueId);
}

const changedTitle = "The server's copy has changed";
const differentTitle = 'This may be a different comic';
const goneMessage =
    'This issue is no longer on your server. Your copy and your place are kept.';

void main() {
  late Uint8List png;
  late SettingsService settings;
  late FakeApi api;
  late SyncStore store;
  late DownloadService downloads;
  late _Sync sync;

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
    api = FakeApi();
    store = SyncStore(settings.prefs);
    downloads = DownloadService(api, settings, LocalCbzService());
    // The server's page count is already on record.
    downloads.update(downloads
        .findByIssueId(7)!
        .updatedFrom(serverIssue(7), IssueChange.none));
    sync = _Sync(api, store, settings, downloads);
  });

  void serverHas({String series = 'The Foundry', int pageCount = 3}) {
    api.onGetIssue = (id) async =>
        serverIssue(id, series: series, pageCount: pageCount);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// A page to come from, with the reader opened on top of it.
  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: const Scaffold(body: Text('library')),
      onGenerateRoute: (route) => MaterialPageRoute(
          builder: (_) => Scaffold(body: Text('reopened ${route.arguments}'))),
    ));
    unawaited(navigator.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => LocalReaderScreen(
        filePath: '/nowhere/7.cbz',
        settings: settings,
        localCbz: _Pages(png),
        issueId: 7,
        syncStore: store,
        downloads: downloads,
        syncService: sync,
      ),
    )));
    await settle(tester);
  }

  Future<void> choose(WidgetTester tester, String button) async {
    await tester.tap(find.text(button));
    await settle(tester);
  }

  /// Takes the screens away and runs out any timers.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 12));
  }

  testWidgets('an unchanged comic says nothing', (tester) async {
    serverHas();

    await open(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    await leave(tester);
  });

  testWidgets('new labels are shown without asking', (tester) async {
    serverHas(series: 'Renamed');

    await open(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Renamed #1'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a changed page count offers a new download', (tester) async {
    serverHas(pageCount: 5);

    await open(tester);

    expect(find.text(changedTitle), findsOneWidget);
    expect(
        find.text('The Foundry #1 on your server has a different number of pages '
            'from the copy on this tablet.'),
        findsOneWidget);
    await choose(tester, 'Keep this copy');
    expect(find.byType(AlertDialog), findsNothing);
    expect(sync.replaced, isEmpty);
    expect(find.text('1 / 3'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('"Download again" keeps progress and reopens', (tester) async {
    serverHas(pageCount: 5);
    sync.gate = Completer<void>();
    await open(tester);

    await tester.tap(find.text('Download again'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Downloading…'), findsOneWidget);
    sync.gate!.complete();
    await settle(tester);

    expect(sync.replaced, [(7, false)]);
    expect(find.text('reopened 7'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a possibly different comic is explained', (tester) async {
    serverHas(series: 'Other', pageCount: 9);

    await open(tester);

    expect(find.text(differentTitle), findsOneWidget);
    expect(
        find.text('The issue on your server no longer matches this download, so '
            "reading progress isn't being synced. Removing or replacing the "
            "download discards progress that hasn't been sent."),
        findsOneWidget);
    await choose(tester, 'Keep for now');
    expect(sync.replaced, isEmpty);
    expect(sync.discarded, isEmpty);
    expect(find.text('The Foundry #1'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('"Remove download" discards it and goes back', (tester) async {
    serverHas(series: 'Other', pageCount: 9);
    await open(tester);

    await choose(tester, 'Remove download');

    expect(sync.discarded, [7]);
    expect(find.text('library'), findsOneWidget);
    expect(find.byType(LocalReaderScreen), findsNothing);
    await leave(tester);
  });

  testWidgets('"Replace download" discards progress and reopens', (tester) async {
    serverHas(series: 'Other', pageCount: 9);
    await open(tester);

    await choose(tester, 'Replace download');

    expect(sync.replaced, [(7, true)]);
    expect(find.text('reopened 7'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a replacement the app can not read says why', (tester) async {
    serverHas(series: 'Other', pageCount: 9);
    store.recordProgress(7, currentPage: 1, status: 'reading');
    sync.gate = Completer<void>();
    await open(tester);

    await tester.tap(find.text('Replace download'));
    await tester.pump();
    sync.gate!.completeError(ArchiveUnreadable(UnreadableReason.damaged));
    await settle(tester);

    expect(
        find.text("Couldn't download this comic. This file looks damaged or "
            "cut short, so the app can't read it."),
        findsOneWidget);
  });

  testWidgets('a failed replacement keeps the copy and progress', (tester) async {
    serverHas(series: 'Other', pageCount: 9);
    store.recordProgress(7, currentPage: 1, status: 'reading');
    sync.gate = Completer<void>();
    await open(tester);

    await tester.tap(find.text('Replace download'));
    await tester.pump();
    sync.gate!.completeError(Exception('connection lost'));
    await settle(tester);

    expect(find.text('Download failed: Exception: connection lost'),
        findsOneWidget);
    expect(find.text('2 / 3'), findsOneWidget);
    expect(store.find(7)!.currentPage, 1);
    expect(downloads.findByIssueId(7), isNotNull);
    await leave(tester);
  });

  testWidgets('an issue gone from the server is mentioned', (tester) async {
    api.onGetIssue = (_) async => throw ApiException(404, '');

    await open(tester);

    expect(find.text(goneMessage), findsOneWidget);
    await leave(tester);
  });

  testWidgets('and still mentioned when the server is out of reach',
      (tester) async {
    downloads.update(downloads.findByIssueId(7)!.withNotOnServer(true));

    await open(tester);

    expect(find.text(goneMessage), findsOneWidget);
    await leave(tester);
  });

  testWidgets('but not once it is found again', (tester) async {
    downloads.update(downloads.findByIssueId(7)!.withNotOnServer(true));
    serverHas();

    await open(tester);

    expect(find.text(goneMessage), findsNothing);
    await leave(tester);
  });

  testWidgets('a late answer still gives its notice, on the same page',
      (tester) async {
    final answer = Completer<Issue>();
    api.onGetIssue = (_) => answer.future;
    await open(tester);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);

    answer.complete(serverIssue(7, pageCount: 5));
    await settle(tester);

    expect(find.text(changedTitle), findsOneWidget);
    expect(find.text('2 / 3'), findsOneWidget);
    await leave(tester);
  });
}
