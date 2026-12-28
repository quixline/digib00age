// Pinch, pan and double-tap zoom in both readers (BUG-062). Finger movements are
// simulated; the viewers are wired to the tap zones as the reader screens do it.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:digib00age/models/issue.dart';
import 'package:digib00age/screens/reader_screen.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:digib00age/widgets/comic_page_view.dart';
import 'package:digib00age/widgets/toolbar_overlay.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

/// A finger: where it lands (from the screen centre), how far it moves each
/// frame, and how many frames after the first it lands.
typedef Finger = ({Offset start, Offset step, int lateBy});

const frames = 16;
const centre = Offset(300, 500);

final pinches = <String, List<Finger>>{
  'even spread, sideways': [
    (start: const Offset(-40, 0), step: const Offset(-6, 0), lateBy: 0),
    (start: const Offset(40, 0), step: const Offset(6, 0), lateBy: 0),
  ],
  'even spread, up and down': [
    (start: const Offset(0, -40), step: const Offset(0, -6), lateBy: 0),
    (start: const Offset(0, 40), step: const Offset(0, 6), lateBy: 0),
  ],
  'even spread, diagonal': [
    (start: const Offset(-30, 30), step: const Offset(-5, 5), lateBy: 0),
    (start: const Offset(30, -30), step: const Offset(5, -5), lateBy: 0),
  ],
  'second finger late, first already sliding sideways': [
    (start: const Offset(-40, 0), step: const Offset(-6, 0), lateBy: 0),
    (start: const Offset(40, 0), step: const Offset(6, 0), lateBy: 4),
  ],
  'second finger late, first already sliding upwards': [
    (start: const Offset(0, 40), step: const Offset(0, -6), lateBy: 0),
    (start: const Offset(0, -40), step: const Offset(0, -16), lateBy: 4),
  ],
  'hand sliding sideways while spreading': [
    (start: const Offset(-40, 0), step: const Offset(2, 0), lateBy: 0),
    (start: const Offset(40, 0), step: const Offset(10, 0), lateBy: 0),
  ],
  'hand sliding upwards while spreading': [
    (start: const Offset(0, 40), step: const Offset(0, -2), lateBy: 0),
    (start: const Offset(0, -40), step: const Offset(0, -10), lateBy: 0),
  ],
  'one thumb still, other moving sideways': [
    (start: const Offset(-40, 0), step: Offset.zero, lateBy: 0),
    (start: const Offset(40, 0), step: const Offset(10, 0), lateBy: 0),
  ],
};

/// How much wider apart the fingers end than they were once both were down.
double spread(List<Finger> fingers) {
  final landed = fingers.map((f) => f.lateBy).reduce(math.max);
  Offset at(Finger f, int frame) => f.start + f.step * (frame - f.lateBy).toDouble();
  final before = (at(fingers[1], landed) - at(fingers[0], landed)).distance;
  final after = (at(fingers[1], frames - 1) - at(fingers[0], frames - 1)).distance;
  return (after / before).clamp(1.0, 5.0);
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// Moves [fingers] and, unless [hold] is set, lifts them.
Future<List<TestGesture>> pinch(WidgetTester tester, List<Finger> fingers,
    {bool hold = false}) async {
  final live = <int, TestGesture>{};
  for (var frame = 0; frame < frames; frame++) {
    for (var i = 0; i < fingers.length; i++) {
      final f = fingers[i];
      if (frame == f.lateBy) {
        live[i] = await tester.startGesture(centre + f.start, pointer: i + 1);
      } else if (frame > f.lateBy) {
        await live[i]!.moveBy(f.step);
      }
    }
    await tester.pump(const Duration(milliseconds: 16));
  }
  if (!hold) {
    for (final g in live.values) {
      await g.up();
    }
    await settle(tester);
  }
  return live.values.toList();
}

Future<void> drag(WidgetTester tester, Offset step) async {
  final g = await tester.startGesture(centre, pointer: 9);
  for (var i = 0; i < 20; i++) {
    await g.moveBy(step);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await g.up();
  await settle(tester);
}

Future<void> tapAt(WidgetTester tester, Offset point) async {
  await tester.tapAt(point);
}

Future<void> doubleTapAt(WidgetTester tester, Offset point) async {
  await tester.tapAt(point);
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tapAt(point);
  await settle(tester);
}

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

class _ReaderApi extends FakeApi {
  @override
  Future<Issue> getIssue(int id) async =>
      Issue.fromJson({'id': id, 'series': 'A', 'current_page': 0});

  @override
  Future<Map<String, dynamic>> getPages(int issueId) async => {'page_count': 3};

  @override
  Future<void> updateProgress(int issueId, {int? currentPage, String? status}) async {}
}

void main() {
  late ui.Image picture;
  late Uint8List png;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    picture = await createTestImage(width: 600, height: 900);
    final data = await picture.toByteData(format: ui.ImageByteFormat.png);
    png = data!.buffer.asUint8List();
  });

  void useScreen(WidgetTester tester) {
    tester.view.physicalSize = const Size(600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// Lets real image decoding finish (the downloaded viewer uses Image.memory).
  Future<void> decode(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump();
    }
  }

  late GlobalKey viewerKey;

  Future<void> open(WidgetTester tester, {required bool streamed, required ReadingMode mode}) async {
    useScreen(tester);
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    viewerKey = streamed
        ? GlobalKey<ComicPageViewState>()
        : GlobalKey<LocalComicPageViewState>();
    var zoomed = false;
    // One long-lived service, as in the app: new page bytes would be re-decoded.
    final pages = _Pages(png);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(builder: (context, setState) {
          void onZoom(bool z) => setState(() => zoomed = z);
          final Widget viewer = streamed
              ? ComicPageView(
                  key: viewerKey,
                  pageUrls: const ['a', 'b', 'c'],
                  mode: mode,
                  initialPage: 1,
                  onPageChanged: (_) {},
                  onZoomChanged: onZoom,
                  pageSource: (url) => _Ready(url, picture),
                )
              : LocalComicPageView(
                  key: viewerKey,
                  filePath: '/x.cbz',
                  localCbz: pages,
                  pageCount: 3,
                  mode: mode,
                  initialPage: 1,
                  onPageChanged: (_) {},
                  onZoomChanged: onZoom,
                );
          void call(void Function(dynamic) action) => action(viewerKey.currentState);
          return ToolbarOverlay(
            mode: mode,
            zoomed: zoomed,
            startVisible: false,
            onPrevPage: () => call((s) => s.prevPage()),
            onNextPage: () => call((s) => s.nextPage()),
            onDoubleTapMiddle: () => call((s) => s.toggleZoom()),
            topBar: Builder(builder: (_) => const SizedBox(key: Key('top'), height: 1)),
            bottomBar: const SizedBox(),
            child: viewer,
          );
        }),
      ),
    ));
    await decode(tester);
    await settle(tester);
  }

  TransformationController zoomOf(WidgetTester tester) => tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer).first)
      .transformationController!;
  double scaleOf(WidgetTester tester) => zoomOf(tester).value.getMaxScaleOnAxis();
  double pageOf(WidgetTester tester) =>
      tester.widget<PageView>(find.byType(PageView)).controller!.page!;
  double offsetOf(WidgetTester tester) =>
      tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!.offset;

  const spreadOut = 'even spread, sideways';

  for (final streamed in [true, false]) {
    final viewer = streamed ? 'streamed' : 'downloaded';

    group('$viewer, page mode', () {
      for (final MapEntry(key: name, value: fingers) in pinches.entries) {
        testWidgets('pinch follows the fingers: $name', (tester) async {
          await open(tester, streamed: streamed, mode: ReadingMode.page);

          await pinch(tester, fingers);

          expect(scaleOf(tester), closeTo(spread(fingers), 0.05));
          expect(pageOf(tester), 1.0);
        });
      }

      testWidgets('the point between the fingers travels with them', (tester) async {
        await open(tester, streamed: streamed, mode: ReadingMode.page);
        final under = zoomOf(tester).toScene(centre);

        await pinch(tester, pinches['hand sliding sideways while spreading']!);

        // The midpoint ends 90px to the right of where it started.
        final now = zoomOf(tester).toScene(centre + const Offset(90, 0));
        expect((now - under).distance, lessThan(1));
      });

      testWidgets('a swipe is undone as soon as the second finger lands', (tester) async {
        await open(tester, streamed: streamed, mode: ReadingMode.page);

        final fingers = await pinch(
            tester, pinches['second finger late, first already sliding sideways']!,
            hold: true);

        expect(pageOf(tester), 1.0);
        for (final f in fingers) {
          await f.up();
        }
        await settle(tester);
      });

      testWidgets('two fingers sliding together do not turn the page', (tester) async {
        await open(tester, streamed: streamed, mode: ReadingMode.page);

        final fingers = await pinch(tester, [
          (start: const Offset(-40, 0), step: const Offset(-15, 0), lateBy: 0),
          (start: const Offset(40, 0), step: const Offset(-15, 0), lateBy: 0),
        ], hold: true);

        expect(pageOf(tester), 1.0);
        for (final f in fingers) {
          await f.up();
        }
        await settle(tester);
        expect(pageOf(tester), 1.0);
        expect(scaleOf(tester), 1.0);
      });

      testWidgets('one finger moves a zoomed page and does not turn it', (tester) async {
        await open(tester, streamed: streamed, mode: ReadingMode.page);
        await pinch(tester, pinches[spreadOut]!);
        final x = zoomOf(tester).value.getTranslation().x;

        await drag(tester, const Offset(-20, 0));

        expect(zoomOf(tester).value.getTranslation().x, lessThan(x - 100));
        expect(pageOf(tester), 1.0);
      });

      testWidgets('carrying on with one finger after a pinch moves without a jump',
          (tester) async {
        await open(tester, streamed: streamed, mode: ReadingMode.page);
        final fingers = await pinch(tester, pinches[spreadOut]!, hold: true);
        await fingers[1].up();
        await tester.pump();
        final x = zoomOf(tester).value.getTranslation().x;

        for (var i = 0; i < 10; i++) {
          await fingers[0].moveBy(const Offset(10, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }

        final moved = zoomOf(tester).value.getTranslation().x - x;
        expect(moved, inInclusiveRange(40, 101));
        expect(pageOf(tester), 1.0);
        await fingers[0].up();
        await settle(tester);
      });

      testWidgets('swiping turns the page when not zoomed, and again after zooming out',
          (tester) async {
        await open(tester, streamed: streamed, mode: ReadingMode.page);
        await drag(tester, const Offset(-25, 0));
        expect(pageOf(tester), 2.0);

        await pinch(tester, pinches[spreadOut]!);
        // Fingers back together, to normal size.
        await pinch(tester, [
          (start: const Offset(-150, 0), step: const Offset(9, 0), lateBy: 0),
          (start: const Offset(150, 0), step: const Offset(-9, 0), lateBy: 0),
        ]);
        expect(scaleOf(tester), closeTo(1, 0.001));
        await drag(tester, const Offset(25, 0));

        expect(pageOf(tester), 1.0);
      });

      for (final (where, point) in [
        ('left edge', const Offset(40, 500)),
        ('middle', centre),
        ('right edge', const Offset(560, 500)),
      ]) {
        testWidgets('double tap on the $where zooms out without turning', (tester) async {
          await open(tester, streamed: streamed, mode: ReadingMode.page);
          await pinch(tester, pinches[spreadOut]!);

          await doubleTapAt(tester, point);

          expect(scaleOf(tester), 1.0);
          expect(pageOf(tester), 1.0);
        });
      }

      testWidgets('an edge tap turns the page at once when not zoomed', (tester) async {
        await open(tester, streamed: streamed, mode: ReadingMode.page);

        await tapAt(tester, const Offset(560, 500));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(pageOf(tester), greaterThan(1.0));
        await settle(tester);
      });

      testWidgets('an edge tap still turns a zoomed page, ending the zoom', (tester) async {
        await open(tester, streamed: streamed, mode: ReadingMode.page);
        await pinch(tester, pinches[spreadOut]!);

        await tapAt(tester, const Offset(560, 500));
        await settle(tester);

        expect(pageOf(tester), 2.0);
        expect(scaleOf(tester), 1.0);
      });
    });

    group('$viewer, scroll mode', () {
      for (final MapEntry(key: name, value: fingers) in pinches.entries) {
        testWidgets('pinch follows the fingers: $name', (tester) async {
          await open(tester, streamed: streamed, mode: ReadingMode.scroll);
          final before = offsetOf(tester);

          await pinch(tester, fingers);

          expect(scaleOf(tester), closeTo(spread(fingers), 0.05));
          // Only what the first finger did on its own can scroll the list.
          final alone = fingers[0].step.distance * fingers[1].lateBy;
          expect((offsetOf(tester) - before).abs(), lessThanOrEqualTo(alone));
        });
      }

      testWidgets('dragging still scrolls, zoomed or not', (tester) async {
        await open(tester, streamed: streamed, mode: ReadingMode.scroll);
        final start = offsetOf(tester);
        await drag(tester, const Offset(0, -10));
        final scrolled = offsetOf(tester);
        expect(scrolled, greaterThan(start));

        await pinch(tester, pinches[spreadOut]!);
        await drag(tester, const Offset(0, -10));

        expect(offsetOf(tester), greaterThan(scrolled));
      });

      testWidgets('double tap zooms out', (tester) async {
        await open(tester, streamed: streamed, mode: ReadingMode.scroll);
        await pinch(tester, pinches[spreadOut]!);

        await doubleTapAt(tester, centre);

        expect(scaleOf(tester), 1.0);
      });
    });
  }

  group('reader screens pass the zoom to the tap zones', () {
    Future<void> zoomThenDoubleTapEdge(WidgetTester tester) async {
      await pinch(tester, pinches[spreadOut]!);
      expect(scaleOf(tester), greaterThan(2));
      await doubleTapAt(tester, const Offset(560, 500));
      expect(scaleOf(tester), 1.0);
      expect(pageOf(tester), 0.0);
      await tester.pump(const Duration(seconds: 4)); // toolbar hide timer
    }

    testWidgets('downloaded reader', (tester) async {
      useScreen(tester);
      final settings = await loadSettings({'reading_mode': 'page'});
      await tester.pumpWidget(MaterialApp(
        home: LocalReaderScreen(
            filePath: '/x.cbz',
            settings: settings,
            localCbz: _Pages(png),
            library: MemoryDeviceLibrary()),
      ));
      await decode(tester);

      await zoomThenDoubleTapEdge(tester);
    });

    testWidgets('streamed reader', (tester) async {
      useScreen(tester);
      final settings = await loadSettings({'reading_mode': 'page'});
      final api = _ReaderApi();
      final sync = SyncService(api, SyncStore(settings.prefs), settings,
          DownloadService(api, settings, LocalCbzService()));
      await tester.pumpWidget(MaterialApp(
        home: ReaderScreen(issueId: 1, api: api, settings: settings, sync: sync),
      ));
      await tester.pump();
      await tester.pump();

      await zoomThenDoubleTapEdge(tester);
    });
  });
}
