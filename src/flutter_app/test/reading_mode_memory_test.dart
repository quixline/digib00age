// The Scroll/Page choice made in a reader is remembered (v2.7 Item 1): one value
// for the whole app, shared by streamed and downloaded issues and by Settings.
import 'dart:ui' as ui;

import 'package:digib00age/models/issue.dart';
import 'package:digib00age/screens/reader_screen.dart';
import 'package:digib00age/screens/settings_screen.dart';
import 'package:digib00age/services/download_service.dart';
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
  String fingerprint(String filePath) => 'these pages';

  @override
  Uint8List readPage(String filePath, int index) => png;

  @override
  Future<Uint8List> readPageAsync(String filePath, int index) async =>
      readPage(filePath, index);
}

/// Issue 1 is followed by issue 2. One page each, so the first page is the last.
class _TwoIssues extends FakeApi {
  @override
  Future<Issue> getIssue(int id) async => Issue.fromJson({
        'id': id,
        'series': 'A',
        'number': '$id',
        'current_page': 0,
        'next_issue_id': id == 1 ? 2 : null,
      });

  @override
  Future<Map<String, dynamic>> getPages(int issueId) async => {'page_count': 1};

  @override
  Future<void> updateProgress(int issueId, {int? currentPage, String? status}) async {}
}

SyncService _sync(FakeApi api, SettingsService settings) => SyncService(api,
    SyncStore(settings.prefs), settings, DownloadService(api, settings, LocalCbzService()));

void main() {
  late Uint8List png;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final picture = await createTestImage(width: 60, height: 90);
    final data = await picture.toByteData(format: ui.ImageByteFormat.png);
    png = data!.buffer.asUint8List();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// Leaves whatever is on screen and opens a reader from scratch.
  Future<void> openReader(
    WidgetTester tester,
    SettingsService settings, {
    required bool streamed,
  }) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(
      home: streamed
          ? ReaderScreen(
              issueId: 1,
              api: _TwoIssues(),
              settings: settings,
              sync: _sync(_TwoIssues(), settings))
          : LocalReaderScreen(
              filePath: '/x.cbz',
              settings: settings,
              localCbz: _Pages(png),
              library: MemoryDeviceLibrary()),
    ));
    await settle(tester);
  }

  Future<void> choose(WidgetTester tester, String mode) async {
    await tester.tap(find.text(mode));
    await settle(tester);
  }

  void expectPageMode() {
    expect(find.byType(PageView), findsOneWidget);
    expect(find.byType(CustomScrollView), findsNothing);
  }

  void expectScrollMode() {
    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(find.byType(PageView), findsNothing);
  }

  /// Runs out the toolbar's hide timers so none is left pending.
  Future<void> finish(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 4));

  for (final streamed in [true, false]) {
    final reader = streamed ? 'streamed' : 'downloaded';

    testWidgets('$reader reader: scroll until a mode has been chosen', (tester) async {
      final settings = await loadSettings();

      await openReader(tester, settings, streamed: streamed);

      expectScrollMode();
      await finish(tester);
    });

    testWidgets('$reader reader: reopens in the mode last chosen', (tester) async {
      final settings = await loadSettings();

      await openReader(tester, settings, streamed: streamed);
      await choose(tester, 'Page');
      await openReader(tester, settings, streamed: streamed);
      expectPageMode();

      await choose(tester, 'Scroll');
      await openReader(tester, settings, streamed: streamed);
      expectScrollMode();
      await finish(tester);
    });

    testWidgets('a mode chosen in the $reader reader applies to the other one', (tester) async {
      final settings = await loadSettings();

      await openReader(tester, settings, streamed: streamed);
      await choose(tester, 'Page');
      await openReader(tester, settings, streamed: !streamed);

      expectPageMode();
      await finish(tester);
    });
  }

  testWidgets('"Next issue" keeps the mode chosen in the reader', (tester) async {
    final settings = await loadSettings();
    final api = _TwoIssues();
    await tester.pumpWidget(MaterialApp(
      initialRoute: '/reader',
      onGenerateInitialRoutes: (_) => [
        MaterialPageRoute(
            builder: (_) => ReaderScreen(
                issueId: 1, api: api, settings: settings, sync: _sync(api, settings))),
      ],
      onGenerateRoute: (route) => MaterialPageRoute(
        builder: (_) => ReaderScreen(
            issueId: route.arguments! as int,
            api: api,
            settings: settings,
            sync: _sync(api, settings)),
      ),
    ));
    await settle(tester);
    await choose(tester, 'Page');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Next issue'));
    await settle(tester);

    expect(find.text('A #2'), findsOneWidget);
    expectPageMode();
    await finish(tester);
  });

  testWidgets('Settings shows the mode chosen in the reader', (tester) async {
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = await loadSettings();
    await openReader(tester, settings, streamed: true);
    await choose(tester, 'Page');
    await finish(tester);

    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(settings: settings, api: FakeApi()),
    ));

    expect(find.text('Reading mode'), findsOneWidget);
    final choice = tester.widget<SegmentedButton<String>>(find.ancestor(
        of: find.text('Page'), matching: find.byType(SegmentedButton<String>)));
    expect(choice.selected, {'page'});
  });
}
