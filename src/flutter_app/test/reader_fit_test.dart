// Fit page, width, height and actual size in both reading modes (v2.13 Item 7):
// the sums, how pages are laid out by them, what happens to a page bigger than
// the screen, and the pill that chooses.
import 'dart:ui' as ui;

import 'package:digib00age/screens/reader_screen.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/widgets/comic_page_view.dart';
import 'package:digib00age/widgets/reader_fit.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _Ready extends ImageProvider<_Ready> {
  const _Ready(this.url, this.picture);
  final String url;
  final ui.Image picture;

  @override
  Future<_Ready> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_Ready key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(
          SynchronousFuture(ImageInfo(image: picture.clone())));

  @override
  bool operator ==(Object other) => other is _Ready && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

class _Pages extends LocalCbzService {
  _Pages(this.png);
  final Uint8List png;
  late final _pages = [for (var i = 0; i < 3; i++) Uint8List.fromList(png)];

  @override
  List<String> listPages(String filePath) => ['a', 'b', 'c'];

  @override
  String fingerprint(String filePath) => 'these pages';

  @override
  Uint8List readPage(String filePath, int index) => _pages[index];

  @override
  Future<Uint8List> readPageAsync(String filePath, int index) async =>
      readPage(filePath, index);
}

void main() {
  group('the sums', () {
    const view = Size(1280, 800);
    const page = Size(1000, 1500);

    test('page fits the whole page, width the width, height the height', () {
      expect(drawnSize(ReaderFit.page, view, page, 1), const Size(1280 * 0 + 800 / 1.5, 800));
      expect(drawnSize(ReaderFit.width, view, page, 1), const Size(1280, 1920));
      expect(drawnSize(ReaderFit.height, view, page, 1), const Size(800 / 1.5, 800));
    });

    test('a wide page: fit page is limited by the width', () {
      const spread = Size(3000, 1500);
      expect(drawnSize(ReaderFit.page, view, spread, 1), const Size(1280, 640));
      expect(drawnSize(ReaderFit.height, view, spread, 1), const Size(1600, 800));
    });

    test('actual size is one picture pixel to one screen pixel', () {
      expect(drawnSize(ReaderFit.actual, view, page, 1), page);
      expect(drawnSize(ReaderFit.actual, view, page, 2), const Size(500, 750));
    });

    test('a window or page with no size yet is left as it is', () {
      expect(drawnSize(ReaderFit.width, Size.zero, page, 1), page);
      expect(drawnSize(ReaderFit.page, view, Size.zero, 1), Size.zero);
    });

    test('a page not seen yet is the average of those seen, else a portrait page', () {
      expect(typicalPage(const []), unknownPage);
      final average =
          typicalPage(const [Size(1000, 1500), Size(2000, 2000), Size.zero]);
      expect(average.width, 1500);
      expect(average.height, closeTo(1500 * 1.25, 0.001));
    });

    test('a page a pixel too big does not overflow', () {
      expect(overflows(view, const Size(1281, 800)), isFalse);
      expect(overflows(view, const Size(1282, 800)), isTrue);
      expect(overflows(view, const Size(500, 802)), isTrue);
    });

    test('each mode starts on its own fit', () {
      expect(ReadingMode.scroll.defaultFit, ReaderFit.width);
      expect(ReadingMode.page.defaultFit, ReaderFit.page);
    });
  });

  late ui.Image picture;
  late Uint8List png;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    picture = await createTestImage(width: 1000, height: 1500);
    final data = await picture.toByteData(format: ui.ImageByteFormat.png);
    png = data!.buffer.asUint8List();
  });

  void useScreen(WidgetTester tester, Size size, {double ratio = 1}) {
    tester.view.physicalSize = size * ratio;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  const tablet = Size(1280, 800);

  // A streamed viewer whose mode, fit and page are held here, so that a test can
  // change them as the reader screen does.
  late void Function(void Function()) change;
  late ReadingMode mode;
  late ReaderFit? fit;
  late int reported;
  final key = GlobalKey<ComicPageViewState>();
  late List<int> overscrolls;

  Future<void> open(
    WidgetTester tester, {
    required ReadingMode m,
    ReaderFit? f,
    int at = 0,
    Size screen = tablet,
    double ratio = 1,
  }) async {
    useScreen(tester, screen, ratio: ratio);
    mode = m;
    fit = f;
    reported = at;
    overscrolls = [];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(builder: (context, setState) {
          change = setState;
          return ComicPageView(
            key: key,
            pageUrls: const ['a', 'b', 'c'],
            mode: mode,
            fit: fit,
            initialPage: reported,
            onPageChanged: (p) => reported = p,
            onOverscrollNext: () => overscrolls.add(reported),
            pageSource: (url) => _Ready(url, picture),
          );
        }),
      ),
    ));
    await settle(tester);
  }

  Size pageSize(WidgetTester tester) => tester.getSize(find.byType(Image).first);

  TransformationController zoomOf(WidgetTester tester) => tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer).first)
      .transformationController!;

  double pageNow(WidgetTester tester) =>
      tester.widget<PageView>(find.byType(PageView)).controller!.page!;

  group('page mode', () {
    testWidgets('starts on Fit page', (tester) async {
      await open(tester, m: ReadingMode.page);

      expect(pageSize(tester).height, closeTo(800, 0.5));
      expect(pageSize(tester).width, closeTo(800 / 1.5, 0.5));
    });

    testWidgets('Fit width fills the width and runs past the bottom', (tester) async {
      await open(tester, m: ReadingMode.page, f: ReaderFit.width);

      expect(pageSize(tester).width, closeTo(1280, 0.5));
      expect(pageSize(tester).height, closeTo(1920, 0.5));
    });

    testWidgets('Actual size is the picture at one pixel to one pixel, uncapped',
        (tester) async {
      await open(tester, m: ReadingMode.page, f: ReaderFit.actual);
      expect(pageSize(tester), const Size(1000, 1500));
      expect(tester.widget<Image>(find.byType(Image).first).image, isNot(isA<ResizeImage>()));

      await open(tester, m: ReadingMode.page, f: ReaderFit.actual, ratio: 2);
      expect(pageSize(tester), const Size(500, 750));
    });

    testWidgets('other fits keep the capped decode', (tester) async {
      await open(tester, m: ReadingMode.page, f: ReaderFit.width);

      expect(tester.widget<Image>(find.byType(Image).first).image, isA<ResizeImage>());
    });

    testWidgets('a page bigger than the window is dragged about, not turned',
        (tester) async {
      await open(tester, m: ReadingMode.page, f: ReaderFit.width, at: 1);
      expect(pageNow(tester), 1.0);

      // Sideways: nothing to see sideways, and the page doesn't turn.
      await tester.drag(find.byType(PageView), const Offset(-500, 0));
      await settle(tester);
      expect(pageNow(tester), 1.0);

      // Up: more of the page comes into view, as far as its foot.
      await tester.drag(find.byType(PageView), const Offset(0, -600));
      await settle(tester);
      expect(zoomOf(tester).value.getTranslation().y, closeTo(-600, 1));
      await tester.drag(find.byType(PageView), const Offset(0, -900));
      await settle(tester);
      expect(zoomOf(tester).value.getTranslation().y, closeTo(800 - 1920, 0.5));
      expect(pageNow(tester), 1.0);
    });

    testWidgets('a wider page is dragged sideways too', (tester) async {
      await open(tester,
          m: ReadingMode.page, f: ReaderFit.actual, at: 1, screen: const Size(800, 600));

      await tester.drag(find.byType(PageView), const Offset(-150, -100));
      await settle(tester);

      // A drag starts moving the page a touch-slop in; the whole page is reachable.
      expect(zoomOf(tester).value.getTranslation().x, lessThan(-100));
      expect(zoomOf(tester).value.getTranslation().x, greaterThanOrEqualTo(-200));
      expect(zoomOf(tester).value.getTranslation().y, lessThan(-60));
      expect(pageNow(tester), 1.0);
    });

    testWidgets('a page that fits is still turned by a swipe', (tester) async {
      await open(tester, m: ReadingMode.page, at: 1);

      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1500);
      await settle(tester);
      await settle(tester);

      expect(pageNow(tester), 2.0);
    });

    testWidgets('a page bigger than the window can still be turned by the page buttons',
        (tester) async {
      await open(tester, m: ReadingMode.page, f: ReaderFit.width, at: 1);

      key.currentState!.nextPage();
      await settle(tester);

      expect(pageNow(tester), 2.0);
      expect(reported, 2);
    });

    testWidgets('a change of fit keeps the page and starts it at the top left',
        (tester) async {
      await open(tester, m: ReadingMode.page, f: ReaderFit.width, at: 1);
      await tester.drag(find.byType(PageView), const Offset(0, -600));
      await settle(tester);
      expect(zoomOf(tester).value.getTranslation().y, closeTo(-600, 1));

      change(() => fit = ReaderFit.page);
      await settle(tester);

      expect(pageNow(tester), 1.0);
      expect(zoomOf(tester).value.getTranslation().y, 0);
      expect(pageSize(tester).height, closeTo(800, 0.5));
    });

    testWidgets('zoom is relative to the fit and reaches the whole drawn page',
        (tester) async {
      await open(tester, m: ReadingMode.page, f: ReaderFit.width, at: 1);
      // Pinch low on the screen (a point 700 down the page), spreading to twice
      // as far apart while the hand slides up to 100 down the screen.
      final low = tester.getCenter(find.byType(PageView)) + const Offset(0, 300);
      final a = await tester.startGesture(low - const Offset(60, 0), pointer: 1);
      final b = await tester.startGesture(low + const Offset(60, 0), pointer: 2);
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await a.moveBy(const Offset(-10, -100));
        await b.moveBy(const Offset(10, -100));
        await tester.pump();
      }
      await a.up();
      await b.up();
      await settle(tester);

      final matrix = zoomOf(tester).value;
      expect(matrix.getMaxScaleOnAxis(), closeTo(2, 0.05));
      // The point under the fingers went with them, past what a window-sized
      // page could be moved (800 * (2 - 1)), to where the 1920-high page allows.
      expect(matrix.getTranslation().y, closeTo(100 - 700 * 2, 5));
      expect(matrix.getTranslation().y, lessThan(-800));
    });
  });

  group('scroll mode', () {
    testWidgets('starts on Fit width', (tester) async {
      await open(tester, m: ReadingMode.scroll);

      expect(pageSize(tester).width, closeTo(1280, 0.5));
      expect(pageSize(tester).height, closeTo(1920, 0.5));
    });

    testWidgets('Fit height makes each page one window tall', (tester) async {
      await open(tester, m: ReadingMode.scroll, f: ReaderFit.height);

      expect(pageSize(tester).height, closeTo(800, 0.5));
      expect(pageSize(tester).width, closeTo(800 / 1.5, 0.5));
    });

    testWidgets('a narrow page is centred in the window', (tester) async {
      await open(tester, m: ReadingMode.scroll, f: ReaderFit.height);

      final rect = tester.getRect(find.byType(Image).first);
      expect(rect.center.dx, closeTo(640, 0.5));
    });

    testWidgets('a page wider than the window scrolls sideways, not onto the next issue',
        (tester) async {
      await open(tester,
          m: ReadingMode.scroll, f: ReaderFit.actual, screen: const Size(800, 600), at: 2);
      final column = find.byType(SingleChildScrollView);
      final controller = tester.widget<SingleChildScrollView>(column).controller!;
      expect(controller.position.maxScrollExtent, closeTo(200, 0.5));
      expect(controller.offset, 0);

      await tester.drag(column, const Offset(-120, 0));
      await settle(tester);
      // A drag starts moving the column a touch-slop in.
      expect(controller.offset, inInclusiveRange(80, 125));

      // Right to the end and on: an overscroll sideways is not a try at the next issue.
      await tester.fling(column, const Offset(-600, 0), 3000);
      await settle(tester);
      expect(controller.offset, closeTo(200, 0.5));
      expect(overscrolls, isEmpty);
    });

    testWidgets('a column that fits the window does not scroll sideways', (tester) async {
      await open(tester, m: ReadingMode.scroll);

      final controller =
          tester.widget<SingleChildScrollView>(find.byType(SingleChildScrollView)).controller!;
      expect(controller.position.maxScrollExtent, 0);
    });

    testWidgets('a change of fit keeps the page at the top of the window',
        (tester) async {
      await open(tester, m: ReadingMode.scroll, at: 1);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
      await settle(tester);
      expect(reported, 1);

      change(() => fit = ReaderFit.height);
      await settle(tester);

      final tops = [
        for (final e in find.byType(Image).evaluate())
          (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy
      ];
      expect(tops.where((t) => t.abs() < 1.5), hasLength(1));
      expect(reported, 1);
    });

    testWidgets('each mode keeps its own fit when the mode is switched', (tester) async {
      await open(tester, m: ReadingMode.scroll, f: ReaderFit.height);
      expect(pageSize(tester).height, closeTo(800, 0.5));

      change(() {
        mode = ReadingMode.page;
        fit = ReaderFit.width;
      });
      await settle(tester);
      expect(pageSize(tester).width, closeTo(1280, 0.5));

      change(() {
        mode = ReadingMode.scroll;
        fit = ReaderFit.height;
      });
      await settle(tester);
      expect(pageSize(tester).height, closeTo(800, 0.5));
    });
  });

  group('the downloaded viewer fits pages too', () {
    Future<void> openLocal(WidgetTester tester, ReadingMode m, ReaderFit f) async {
      useScreen(tester, tablet);
      final pages = _Pages(png);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: LocalComicPageView(
            filePath: '/x.cbz',
            localCbz: pages,
            pageCount: 3,
            mode: m,
            fit: f,
            initialPage: 1,
            onPageChanged: (_) {},
          ),
        ),
      ));
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump();
      }
    }

    testWidgets('page mode, Fit width', (tester) async {
      await openLocal(tester, ReadingMode.page, ReaderFit.width);

      expect(pageSize(tester).width, closeTo(1280, 0.5));
    });

    testWidgets('page mode, Actual size is not capped to the screen width', (tester) async {
      await openLocal(tester, ReadingMode.page, ReaderFit.actual);

      expect(pageSize(tester), const Size(1000, 1500));
      expect(tester.widget<Image>(find.byType(Image).first).image, isNot(isA<ResizeImage>()));
    });

    testWidgets('scroll mode, Fit height', (tester) async {
      await openLocal(tester, ReadingMode.scroll, ReaderFit.height);

      expect(pageSize(tester).height, closeTo(800, 0.5));
    });
  });

  group('the Fit pill', () {
    Future<void> openReader(WidgetTester tester, String mode) async {
      useScreen(tester, tablet);
      final settings = await loadSettings({'reading_mode': mode});
      await tester.pumpWidget(MaterialApp(
        home: LocalReaderScreen(
            filePath: '/x.cbz',
            settings: settings,
            localCbz: _Pages(png),
            library: MemoryDeviceLibrary()),
      ));
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    // The menu's own animation; the page behind may still be decoding.
    Future<void> settleMenu(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    ReaderFit? viewFit(WidgetTester tester) =>
        tester.widget<LocalComicPageView>(find.byType(LocalComicPageView)).fit;

    testWidgets('names the fit each mode starts on', (tester) async {
      await openReader(tester, 'scroll');
      expect(find.text('Fit width'), findsOneWidget);
      expect(viewFit(tester), ReaderFit.width);

      await tester.tap(find.text('Page'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Fit page'), findsOneWidget);
      expect(viewFit(tester), ReaderFit.page);
    });

    testWidgets('opens the four choices with the one in use ticked, and a choice applies',
        (tester) async {
      await openReader(tester, 'page');

      await tester.tap(find.text('Fit page'));
      await settleMenu(tester);

      for (final name in ['Fit page', 'Fit width', 'Fit height', 'Actual size']) {
        expect(find.text(name), findsWidgets);
      }
      // Fit page is on the pill and in the menu; the tick is beside the one in use.
      expect(find.text('Fit page'), findsNWidgets(2));
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.byIcon(Icons.keyboard_arrow_up), findsOneWidget);

      await tester.tap(find.text('Actual size'));
      await settleMenu(tester);

      expect(find.byIcon(Icons.check), findsNothing);
      expect(find.text('Actual size'), findsOneWidget);
      expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
      expect(viewFit(tester), ReaderFit.actual);
    });

    testWidgets('a tap outside the menu closes it and changes nothing', (tester) async {
      await openReader(tester, 'scroll');
      await tester.tap(find.text('Fit width'));
      await settleMenu(tester);
      expect(find.text('Fit height'), findsOneWidget);

      await tester.tapAt(const Offset(40, 300));
      await settleMenu(tester);

      expect(find.text('Fit height'), findsNothing);
      expect(find.text('Fit width'), findsOneWidget);
      expect(viewFit(tester), ReaderFit.width);
    });

    testWidgets('each mode remembers the fit it was left on', (tester) async {
      await openReader(tester, 'scroll');
      await tester.tap(find.text('Fit width'));
      await settleMenu(tester);
      await tester.tap(find.text('Fit height'));
      await settleMenu(tester);
      expect(viewFit(tester), ReaderFit.height);

      await tester.tap(find.text('Page'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(viewFit(tester), ReaderFit.page);
      await tester.tap(find.text('Scroll'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(viewFit(tester), ReaderFit.height);
      expect(find.text('Fit height'), findsOneWidget);
    });
  });
}
