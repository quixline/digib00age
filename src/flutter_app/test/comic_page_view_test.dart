// The streamed (server) reader: page decode size, loading ahead, full size on
// zoom, and no fade (BUG-059). Page downloads are replaced by a provider that
// records each request and finishes only when the test says so.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:digib00age/widgets/comic_page_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every load the reader has asked for, newest last.
final requests = <PageRequest>[];

class PageRequest {
  PageRequest(this.url);
  final String url;
  final done = Completer<ImageInfo>();
}

@immutable
class FakePage extends ImageProvider<FakePage> {
  const FakePage(this.url);
  final String url;

  @override
  Future<FakePage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<FakePage>(this);

  @override
  ImageStreamCompleter loadImage(FakePage key, ImageDecoderCallback decode) {
    final request = PageRequest(url);
    requests.add(request);
    return OneFrameImageStreamCompleter(request.done.future);
  }

  @override
  bool operator ==(Object other) => other is FakePage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

void main() {
  const urls = ['p0', 'p1', 'p2', 'p3'];
  const portrait = Size(1200, 2000);
  const landscape = Size(2000, 1200);
  late ui.Image picture;
  late int defaultCacheBytes;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    picture = await createTestImage(width: 20, height: 30);
  });

  setUp(() {
    requests.clear();
    final cache = PaintingBinding.instance.imageCache;
    cache.clear();
    cache.clearLiveImages();
    defaultCacheBytes = cache.maximumSizeBytes;
    addTearDown(() => cache.maximumSizeBytes = defaultCacheBytes);
  });

  Future<GlobalKey<ComicPageViewState>> open(
    WidgetTester tester, {
    Size screen = portrait,
    ReadingMode mode = ReadingMode.page,
    int initialPage = 0,
    bool reverse = false,
  }) async {
    tester.view.display.size = screen;
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.view.display.reset);
    final key = GlobalKey<ComicPageViewState>();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ComicPageView(
          key: key,
          pageUrls: urls,
          mode: mode,
          reversePages: reverse,
          initialPage: initialPage,
          onPageChanged: (_) {},
          pageSource: FakePage.new,
        ),
      ),
    ));
    await tester.pump();
    return key;
  }

  List<String> requested() => [for (final r in requests) r.url];

  /// Finishes every outstanding load, including any that finishing starts.
  Future<void> finishLoads(WidgetTester tester) async {
    while (requests.any((r) => !r.done.isCompleted)) {
      for (final r in requests.where((r) => !r.done.isCompleted).toList()) {
        r.done.complete(ImageInfo(image: picture.clone()));
      }
      await tester.pump();
      await tester.pump();
    }
  }

  /// The provider each on-screen page is displaying, by url.
  Map<String, ImageProvider> shown(WidgetTester tester) => {
        for (final image in tester.widgetList<Image>(find.byType(Image)))
          switch (image.image) {
            ResizeImage(imageProvider: final FakePage page) => page.url,
            final FakePage page => page.url,
            _ => 'unknown',
          }: image.image,
      };

  Future<void> turnPage(WidgetTester tester, GlobalKey<ComicPageViewState> key) async {
    key.currentState!.nextPage();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  group('decode size follows the device screen', () {
    for (final (screen, width) in [
      (portrait, 2000),
      (landscape, 2000),
      (const Size(1600, 2560), 2560),
      (const Size(800, 1280), 1280),
    ]) {
      testWidgets('${screen.width.toInt()}x${screen.height.toInt()} decodes $width wide',
          (tester) async {
        await open(tester, screen: screen);

        final provider = shown(tester)['p0'] as ResizeImage;
        expect(provider.width, width);
        expect(provider.height, isNull);
        expect(provider.allowUpscaling, isFalse);
      });
    }

    testWidgets('scroll mode uses the same size', (tester) async {
      await open(tester, mode: ReadingMode.scroll);

      expect((shown(tester)['p0'] as ResizeImage).width, 2000);
    });

    testWidgets('a large screen gets image memory for three pages', (tester) async {
      await open(tester, screen: const Size(2000, 3200));

      expect(PaintingBinding.instance.imageCache.maximumSizeBytes,
          3 * 3200 * 5120 * 4);
    });

    testWidgets('image memory is never reduced', (tester) async {
      await open(tester, screen: const Size(800, 1280));

      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, defaultCacheBytes);
    });
  });

  group('loading ahead in page mode', () {
    testWidgets('the next page waits for the current one, then loads', (tester) async {
      await open(tester);
      expect(requested(), ['p0']);

      requests.single.done.complete(ImageInfo(image: picture.clone()));
      await tester.pump();
      await tester.pump();

      expect(requested(), ['p0', 'p1']);
    });

    testWidgets('only one page ahead', (tester) async {
      await open(tester);
      await finishLoads(tester);

      expect(requested(), ['p0', 'p1']);
    });

    testWidgets('a turn shows the ready page at once and fetches the one after',
        (tester) async {
      final key = await open(tester);
      await finishLoads(tester);

      await turnPage(tester, key);

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(requested(), ['p0', 'p1', 'p2']);
    });

    testWidgets('manga order loads the next page number too', (tester) async {
      await open(tester, reverse: true, initialPage: 1);
      await finishLoads(tester);

      expect(requested(), ['p1', 'p2']);
    });

    testWidgets('nothing is requested past the last page', (tester) async {
      await open(tester, initialPage: 3);
      await finishLoads(tester);

      expect(requested(), ['p3']);
    });

    testWidgets('jumping with the slider loads ahead from the new page',
        (tester) async {
      final key = await open(tester);
      await finishLoads(tester);

      key.currentState!.jumpToPage(2);
      await tester.pump();
      await finishLoads(tester);

      expect(requested(), ['p0', 'p1', 'p2', 'p3']);
    });

    testWidgets('scroll mode does not preload beyond what the list builds',
        (tester) async {
      await open(tester, mode: ReadingMode.scroll, screen: landscape);
      final built = shown(tester).keys.toSet();

      expect(requested().toSet(), built);
    });
  });

  group('showing a page', () {
    testWidgets('spinner while loading, then the page with no fade', (tester) async {
      await open(tester);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await finishLoads(tester);

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        find.ancestor(of: find.byType(RawImage), matching: find.byType(FadeTransition))
            .evaluate()
            .where((e) => (e.widget as FadeTransition).opacity.value < 1),
        isEmpty,
      );
    });

    testWidgets('a failed page shows the broken icon and is retried on return',
        (tester) async {
      final key = await open(tester);
      requests.single.done.completeError(Exception('offline'));
      await tester.pump();
      await tester.pump();
      expect(find.byIcon(Icons.broken_image), findsOneWidget);

      await finishLoads(tester);
      key.currentState!.jumpToPage(3);
      await tester.pump();
      await finishLoads(tester);
      key.currentState!.jumpToPage(0);
      await tester.pump();
      await finishLoads(tester);

      expect(requested().where((u) => u == 'p0'), hasLength(2));
      expect(find.byIcon(Icons.broken_image), findsNothing);
    });
  });

  group('full size on zoom', () {
    testWidgets('zooming swaps the current page to full size, keeping it visible',
        (tester) async {
      final key = await open(tester, screen: landscape);
      await finishLoads(tester);

      key.currentState!.toggleZoom();
      await tester.pump();

      expect(shown(tester)['p0'], const FakePage('p0'));
      expect(requests.last.url, 'p0');
      expect(requests.last.done.isCompleted, isFalse);
      // The screen-sized copy stays up until the full one arrives.
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('it is the page on screen that is sharpened', (tester) async {
      final key = await open(tester, screen: landscape, initialPage: 2);
      await finishLoads(tester);

      key.currentState!.toggleZoom();
      await tester.pump();

      expect(shown(tester)['p2'], const FakePage('p2'));
      expect(requests.last.url, 'p2');
    });

    testWidgets('sharpening waits until the fingers lift', (tester) async {
      await open(tester, screen: landscape);
      await finishLoads(tester);
      final asked = requests.length;
      final centre = tester.getCenter(find.byType(ComicPageView));

      final a = await tester.startGesture(centre - const Offset(60, 0), pointer: 1);
      final b = await tester.startGesture(centre + const Offset(60, 0), pointer: 2);
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await a.moveBy(const Offset(-40, 0));
        await b.moveBy(const Offset(40, 0));
        await tester.pump();
      }
      expect(requests, hasLength(asked));
      await a.up();
      await tester.pump();
      expect(requests, hasLength(asked));

      await b.up();
      await tester.pump(const Duration(seconds: 1));

      expect(requests.skip(asked).map((r) => r.url), ['p0']);
      expect(shown(tester)['p0'], const FakePage('p0'));
    });

    testWidgets('leaving zoom returns to screen size and frees the full copy',
        (tester) async {
      final key = await open(tester, screen: landscape);
      await finishLoads(tester);
      key.currentState!.toggleZoom();
      await tester.pump();
      await finishLoads(tester);

      key.currentState!.toggleZoom();
      await tester.pump();

      expect(shown(tester)['p0'], isA<ResizeImage>());
      expect(PaintingBinding.instance.imageCache.containsKey(const FakePage('p0')),
          isFalse);
    });

    testWidgets('turning the page ends the zoom', (tester) async {
      final key = await open(tester, screen: landscape);
      await finishLoads(tester);
      key.currentState!.toggleZoom();
      await tester.pump();
      await finishLoads(tester);

      await turnPage(tester, key);
      await finishLoads(tester);

      expect(shown(tester).values, everyElement(isA<ResizeImage>()));
    });

    testWidgets('scroll mode sharpens only the page in the middle of the view',
        (tester) async {
      await open(tester, mode: ReadingMode.scroll, screen: landscape);
      await finishLoads(tester);
      // Scroll on until the second page is in the middle of the view.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
      await tester.pump(const Duration(seconds: 1));
      await finishLoads(tester);
      expect(shown(tester).values, everyElement(isA<ResizeImage>()));

      final centre = tester.getCenter(find.byType(ComicPageView));
      final a = await tester.startGesture(centre - const Offset(60, 0), pointer: 1);
      final b = await tester.startGesture(centre + const Offset(60, 0), pointer: 2);
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await a.moveBy(const Offset(-40, 0));
        await b.moveBy(const Offset(40, 0));
        await tester.pump();
      }
      await a.up();
      await b.up();
      await tester.pump(const Duration(seconds: 1));

      final full = shown(tester).entries.where((e) => e.value is FakePage);
      expect([for (final e in full) e.key], ['p1']);
    });
  });
}
