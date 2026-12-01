// A CBR's pages in the reader: a page that has to be unpacked shows the spinner
// until it arrives, in both reading modes (v2.9 Item 4). A CBZ's pages are read
// at once and are covered by the existing reader tests.
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:digib00age/screens/reader_screen.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/rar_unpacker.dart';
import 'package:digib00age/widgets/comic_page_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

/// A comic whose pages arrive when a test says so.
class _Unpacking extends LocalCbzService {
  final waiting = <int, Completer<Uint8List>>{};
  final asked = <int>[];
  final _problems = StreamController<UnpackError>.broadcast();

  void arrive(int index, Uint8List bytes) => waiting[index]!.complete(bytes);

  @override
  List<String> listPages(String filePath) => ['a', 'b', 'c'];

  @override
  String fingerprint(String filePath) => 'these pages';

  @override
  bool pagesAreAsync(String filePath) => true;

  @override
  Future<Uint8List> readPageAsync(String filePath, int index) {
    asked.add(index);
    return (waiting[index] ??= Completer()).future;
  }

  @override
  Stream<UnpackError> get problems => _problems.stream;

  void full() => _problems.add(UnpackError.noSpace);
}

void main() {
  late Uint8List png;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final picture = await createTestImage(width: 600, height: 900);
    png = (await picture.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
  });

  void useScreen(WidgetTester tester) {
    tester.view.physicalSize = const Size(600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  Future<void> decode(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump();
    }
  }

  Future<void> show(WidgetTester tester, _Unpacking pages, ReadingMode mode) async {
    useScreen(tester);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: LocalComicPageView(
          filePath: '/x.cbr',
          localCbz: pages,
          pageCount: 3,
          mode: mode,
          initialPage: 0,
          onPageChanged: (_) {},
        ),
      ),
    ));
    await tester.pump();
  }

  for (final mode in ReadingMode.values) {
    group('${mode.name} mode', () {
      testWidgets('shows the spinner until the page arrives, then the page',
          (tester) async {
        final pages = _Unpacking();
        await show(tester, pages, mode);

        expect(pages.asked, contains(0));
        expect(find.byType(CircularProgressIndicator), findsWidgets);
        expect(find.byType(RawImage), findsNothing);

        pages.arrive(0, png);
        await decode(tester);

        expect(find.byType(RawImage), findsWidgets);
      });

      testWidgets('shows the broken-picture icon for a page that can not be had',
          (tester) async {
        final pages = _Unpacking();
        await show(tester, pages, mode);

        pages.waiting[0]!.completeError(StateError('no space'));
        await decode(tester);

        expect(find.byIcon(Icons.broken_image), findsWidgets);
      });
    });
  }

  testWidgets('the reader says so once when the tablet is full', (tester) async {
    useScreen(tester);
    final pages = _Unpacking();
    final settings = await loadSettings({'reading_mode': 'page'});
    await tester.pumpWidget(MaterialApp(
      home: LocalReaderScreen(
          filePath: '/x.cbr',
          settings: settings,
          localCbz: pages,
          library: MemoryDeviceLibrary()),
    ));
    await decode(tester);
    expect(find.textContaining('enough space'), findsNothing);

    pages.full();
    await tester.pump();

    expect(find.text("There isn't enough space on this tablet to read this comic."),
        findsOneWidget);
  });
}
